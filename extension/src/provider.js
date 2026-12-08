import * as vscode from 'vscode';

import { DEFAULT_BASE_URL, KEYS_HINT, listModels, normalizeBaseUrl, redactKey } from '../../src/api.js';
import { MAX_IMAGES_PER_PROMPT, toChatInformation } from '../../src/models.js';
import { SECRET_API_KEY, STATE_BASE_URL, STATE_MODELS } from './constants.js';

const ROLE_USER = vscode.LanguageModelChatMessageRole.User;

const isImage = (part) => part instanceof vscode.LanguageModelDataPart && part.mimeType?.startsWith('image/');

const DROPPED_IMAGE_NOTE = `[An earlier image was left out: this model accepts at most ${MAX_IMAGES_PER_PROMPT} images per request, and the whole conversation counts toward that.]`;

/**
 * An image limit is per *request*, and a request carries the entire conversation. So a chat
 * accumulates images until it trips the cap, and every later turn would fail identically: the
 * conversation would be permanently dead.
 *
 * Keep the most recent N and replace the older ones with a note. Losing the oldest image degrades
 * the answer; failing the request ends the conversation.
 */
function keepRecentImages(messages, max = MAX_IMAGES_PER_PROMPT) {
  const keys = [];
  messages.forEach((message, m) => (message.content ?? []).forEach((part, p) => isImage(part) && keys.push(`${m}:${p}`)));
  return new Set(keys.slice(-max));
}

/** VS Code hands us its own part classes; map them onto the OpenAI chat-completions wire format. */
export function toOpenAIMessages(messages) {
  const out = [];
  const keptImages = keepRecentImages(messages);

  messages.forEach((message, m) => {
    const parts = message.content ?? [];
    const text = [];
    const content = [];
    const toolCalls = [];

    parts.forEach((part, p) => {
      if (part instanceof vscode.LanguageModelTextPart) {
        text.push(part.value);
        content.push({ type: 'text', text: part.value });
      } else if (part instanceof vscode.LanguageModelToolCallPart) {
        toolCalls.push({
          id: part.callId,
          type: 'function',
          function: { name: part.name, arguments: JSON.stringify(part.input ?? {}) },
        });
      } else if (part instanceof vscode.LanguageModelToolResultPart) {
        // A tool result is its own message on the wire, and must precede the next user turn.
        out.push({ role: 'tool', tool_call_id: part.callId, content: flattenToolResult(part.content) });
      } else if (isImage(part)) {
        if (keptImages.has(`${m}:${p}`)) {
          const base64 = Buffer.from(part.data).toString('base64');
          content.push({ type: 'image_url', image_url: { url: `data:${part.mimeType};base64,${base64}` } });
        } else {
          // Say so out loud: a silently missing image produces a confidently wrong answer.
          text.push(DROPPED_IMAGE_NOTE);
          content.push({ type: 'text', text: DROPPED_IMAGE_NOTE });
        }
      }
    });

    if (message.role === ROLE_USER) {
      // Send the array form only when there is an image; plain text keeps the payload simple.
      const hasImage = content.some((c) => c.type === 'image_url');
      if (hasImage) out.push({ role: 'user', content });
      else if (text.length) out.push({ role: 'user', content: text.join('') });
    } else if (toolCalls.length || text.length) {
      const assistant = { role: 'assistant' };
      if (text.length) assistant.content = text.join('');
      if (toolCalls.length) assistant.tool_calls = toolCalls;
      out.push(assistant);
    }
  });

  return out;
}

function flattenToolResult(parts) {
  return (parts ?? [])
    .map((part) => {
      if (part instanceof vscode.LanguageModelTextPart) return part.value;
      if (typeof part === 'string') return part;
      // A tool that returned an image would otherwise be JSON.stringified into a giant byte map.
      if (isImage(part)) return '[tool returned an image]';
      return JSON.stringify(part);
    })
    .join('\n');
}

export function toOpenAITools(tools) {
  if (!tools?.length) return undefined;
  return tools.map((tool) => ({
    type: 'function',
    function: {
      name: tool.name,
      description: tool.description,
      parameters: tool.inputSchema ?? { type: 'object', properties: {} },
    },
  }));
}

/** Yields each `data:` payload from an OpenAI SSE stream. */
async function* streamEvents(body) {
  const reader = body.getReader();
  const decoder = new TextDecoder();
  let buffer = '';

  while (true) {
    const { done, value } = await reader.read();
    if (done) break;

    buffer += decoder.decode(value, { stream: true });
    const lines = buffer.split('\n');
    buffer = lines.pop() ?? ''; // keep the partial line for the next chunk

    for (const line of lines) {
      const trimmed = line.trim();
      if (!trimmed.startsWith('data:')) continue;

      const payload = trimmed.slice(5).trim();
      if (payload === '[DONE]') return;

      try {
        yield JSON.parse(payload);
      } catch {
        // A malformed chunk is not worth killing the whole response over.
      }
    }
  }
}

export class TensorFactoryProvider {
  constructor(context) {
    this.context = context;
    this._onDidChange = new vscode.EventEmitter();
    this.onDidChangeLanguageModelChatInformation = this._onDidChange.event;
    this._models = null;
  }

  /** Call after the key changes so VS Code re-asks what models we have. */
  refresh() {
    this._models = null;
    this._onDidChange.fire();
  }

  async apiKey() {
    return this.context.secrets.get(SECRET_API_KEY);
  }

  baseUrl() {
    return normalizeBaseUrl(this.context.globalState.get(STATE_BASE_URL) ?? DEFAULT_BASE_URL);
  }

  /**
   * Every chat model GET /models lists, read once per refresh(). When the list cannot be read, the
   * last one that loaded keeps the picker filled rather than empty.
   */
  async provideLanguageModelChatInformation(_options, _token) {
    // No key yet means no model: the setup command (or the CLI handoff) supplies it.
    const apiKey = await this.apiKey();
    if (!apiKey) return [];
    if (this._models) return this._models;

    try {
      const models = toChatInformation(await listModels({ baseUrl: this.baseUrl(), apiKey }));
      this._models = models;
      await this.context.globalState.update(STATE_MODELS, models);
      return models;
    } catch {
      return this.context.globalState.get(STATE_MODELS) ?? [];
    }
  }

  async provideLanguageModelChatResponse(model, messages, options, progress, token) {
    const apiKey = await this.apiKey();
    if (!apiKey) throw new Error(`No API key. Run "TensorFactory: Set Up" or \`npx @tensorfactory/vscode\`. ${KEYS_HINT}`);

    const controller = new AbortController();
    const cancel = token.onCancellationRequested(() => controller.abort());

    try {
      const response = await fetch(`${this.baseUrl()}/chat/completions`, {
        method: 'POST',
        signal: controller.signal,
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${apiKey}`,
        },
        body: JSON.stringify({
          model: model.id,
          messages: toOpenAIMessages(messages),
          tools: toOpenAITools(options.tools),
          tool_choice: options.tools?.length
            ? options.toolMode === vscode.LanguageModelChatToolMode.Required
              ? 'required'
              : 'auto'
            : undefined,
          max_tokens: model.maxOutputTokens,
          stream: true,
        }),
      });

      if (!response.ok) {
        const detail = redactKey(await response.text(), apiKey);
        if (response.status === 401) {
          throw new Error(`TensorFactory rejected your API key (401). Run "TensorFactory: Set Up" with a new key. ${KEYS_HINT}`);
        }
        throw new Error(`TensorFactory returned HTTP ${response.status}. ${detail}`);
      }

      // Tool calls arrive as fragments spread across chunks, keyed by index.
      const toolCalls = new Map();

      for await (const event of streamEvents(response.body)) {
        const delta = event.choices?.[0]?.delta;
        if (!delta) continue;

        // Reasoning models stream their chain of thought in `reasoning`, separate from `content`.
        // LanguageModelThinkingPart is a proposed API: if it isn't enabled, drop the thinking
        // rather than dumping it into the answer as plain text.
        if (delta.reasoning && vscode.LanguageModelThinkingPart) {
          progress.report(new vscode.LanguageModelThinkingPart(delta.reasoning, event.id));
        }

        if (delta.content) progress.report(new vscode.LanguageModelTextPart(delta.content));

        for (const call of delta.tool_calls ?? []) {
          const existing = toolCalls.get(call.index) ?? { id: '', name: '', args: '' };
          toolCalls.set(call.index, {
            id: call.id ?? existing.id,
            name: call.function?.name ?? existing.name,
            args: existing.args + (call.function?.arguments ?? ''),
          });
        }
      }

      for (const call of toolCalls.values()) {
        if (!call.name) continue;
        progress.report(new vscode.LanguageModelToolCallPart(call.id, call.name, safeParse(call.args)));
      }
    } finally {
      cancel.dispose();
    }
  }

  // ponytail: ~4 chars per token is close enough for a context-window guard. Swap in a real
  // tokenizer only if truncation actually misbehaves.
  async provideTokenCount(_model, text) {
    const value = typeof text === 'string' ? text : (text.content ?? []).map((p) => p.value ?? '').join('');
    return Math.ceil(value.length / 4);
  }
}

function safeParse(args) {
  try {
    return JSON.parse(args || '{}');
  } catch {
    return {};
  }
}
