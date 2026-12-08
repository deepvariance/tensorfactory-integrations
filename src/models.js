/**
 * Reading TensorFactory's model list (GET /v1/models). Both the CLI and the extension use this file:
 * the extension bundles it via esbuild, so there is no second copy to drift. Nothing here is pinned
 * to a model id; the list decides. The rules match install.sh's, so every installer picks the same
 * default.
 */

/** Context size when an entry gives none. */
export const DEFAULT_CONTEXT = 32768;
export const MAX_OUTPUT_TOKENS = 8192;

/**
 * A request carries the whole conversation, so images pile up across turns. The provider keeps the
 * most recent few rather than sending an ever-growing set.
 */
export const MAX_IMAGES_PER_PROMPT = 4;

/** `items`, or `data` for plain OpenAI-shaped lists. */
function entries(body) {
  const list = body?.items ?? body?.data;
  return Array.isArray(list) ? list.filter((entry) => entry && typeof entry.id === 'string' && entry.id) : [];
}

/**
 * Chat models only: the list also carries other kinds of model. `items` entries say their `kind`;
 * plain `data` entries don't, and there a context size marks a chat model.
 */
export function isChatModel(entry) {
  if (entry.kind !== undefined) return entry.kind === 'language' || entry.kind === 'chat';
  return entry.context_length != null || entry.capabilities?.context != null;
}

/** Listed but not callable yet: `status` other than "available" (a coming-soon model). */
export function isAvailable(entry) {
  return (entry.status ?? 'available') === 'available';
}

export function chatModels(body) {
  return entries(body).filter((entry) => isChatModel(entry) && isAvailable(entry));
}

/** Context a coding agent needs from its default model (Hermes asks for 64,000; agents fill small ones fast). */
export const AGENT_CONTEXT = 64000;

/** @returns {boolean | undefined} the entry's tools flag, `capabilities.tools` first; undefined when it has none */
export function toolsFlag(entry) {
  const flag = entry?.capabilities?.tools ?? entry?.tools;
  return typeof flag === 'boolean' ? flag : undefined;
}

/**
 * Can this model call tools? An explicit flag wins. When no entry in the list carries a flag, the
 * list says nothing either way, so assume yes (agent mode needs it); once any entry does, a missing
 * flag means no.
 * @param {object} entry one model entry
 * @param {object[]} all every chat entry in the same list
 */
export function supportsTools(entry, all) {
  const flag = toolsFlag(entry);
  if (flag !== undefined) return flag;
  return !all.some((other) => toolsFlag(other) !== undefined);
}

/** @returns {number} `context_length`, else `capabilities.context`, else DEFAULT_CONTEXT */
export function contextLength(entry) {
  for (const value of [entry?.context_length, entry?.capabilities?.context]) {
    const n = Number(value);
    if (value != null && Number.isFinite(n) && n > 0) return Math.floor(n);
  }
  return DEFAULT_CONTEXT;
}

/** Only when the list says the model takes images: a false claim fails in the user's face. */
export function supportsImages(entry) {
  const inputs = entry?.capabilities?.inputs;
  return Array.isArray(inputs) && inputs.includes('image');
}

/**
 * The model a new chat starts on: among available chat models (tool-capable once the list flags
 * tools), the first `most_run` one listing at least AGENT_CONTEXT tokens, else the first such model;
 * when none lists that much, the first `most_run` one, else the first; else the first chat model.
 * @returns {string | null} a model id, or null when the list has no chat model
 */
export function pickDefaultModel(body) {
  const chat = chatModels(body);
  if (chat.length === 0) return null;

  const withTools = chat.filter((entry) => supportsTools(entry, chat));
  const pool = withTools.length ? withTools : chat;
  const mostRun = Array.isArray(body?.most_run) ? body.most_run : [];
  const firstOf = (models) => {
    const ids = new Set(models.map((entry) => entry.id));
    return mostRun.find((id) => ids.has(id)) ?? models[0]?.id;
  };
  // Only a listed size counts: contextLength's fallback for an entry without one is not a claim.
  const roomy = pool.filter((entry) => {
    const listed = entry.context_length ?? entry.capabilities?.context;
    return listed != null && contextLength(entry) >= AGENT_CONTEXT;
  });

  return firstOf(roomy) ?? firstOf(pool);
}

/**
 * VS Code's LanguageModelChatInformation for every chat model in the list. Output is capped at half
 * the context, so a small model still has room for input.
 */
export function toChatInformation(body) {
  const chat = chatModels(body);
  return chat.map((entry) => {
    const context = contextLength(entry);
    const maxOutputTokens = Math.min(MAX_OUTPUT_TOKENS, Math.floor(context / 2));
    return {
      id: entry.id,
      name: typeof entry.name === 'string' && entry.name ? entry.name : entry.id,
      family: entry.id,
      version: '1.0.0',
      maxInputTokens: context - maxOutputTokens,
      maxOutputTokens,
      capabilities: { toolCalling: supportsTools(entry, chat), imageInput: supportsImages(entry) },
    };
  });
}
