# Models

The chat models the TensorFactory API lists, read from `GET https://api.tensorfactory.ai/v1/models` on 2026-12-08.
Guides take model ids and context sizes from this table. The list changes, so check it before you rely on a row:

```sh
curl -s https://api.tensorfactory.ai/v1/models
```

The list held 21 models on that date. The table shows its 11 chat models (the ones with a `context_length`); the rest
make images, video or text from speech. Models added later are only in the live list until this table is updated.

| Model id | Context (tokens) | Tools | Inputs |
|---|---|---|---|
| `google/gemma-4-26b-a4b-it` | 32,768 | yes | text |
| `z-ai/glm-5.3` | 1,048,576 | yes | text |
| `qwen/qwen4-35b-a3b` | 262,144 | yes | text |
| `moonshotai/kimi-k3` | 1,048,576 | yes | text, image |
| `deepseek/deepseek-v4-pro` | 1,048,576 | yes | text |
| `deepseek/deepseek-v4.1-flash` | 1,048,576 | yes | text, image |
| `thinkingmachines/inkling-2-mini` | 1,048,576 | yes | text, image |
| `tencent/hy4-flash` | 1,048,576 | yes | text, image |
| `nvidia/nemotron-3.5-super-vl` | 262,144 | yes | text, image |
| `mistralai/mistral-large-4` | 524,288 | yes | text, image |
| `meta/muse-glimmer-30b` | 131,072 | yes | text, image |

- **Context** is `context_length` from the list. Use it for `CONTEXT_TOKENS` where a tool asks for a context size.
- **Max output** is not in the list. Without `max_tokens` a chat call writes up to 4,096 tokens
  ([Limits](https://tensorfactory.ai/docs/reference/limits/)). Set `MAX_OUTPUT_TOKENS` to what your task needs.
- **Tools** is `capabilities.tools`. It is true for every chat model on the list.

## Codex model catalog

[`codex-model-catalog.json`](codex-model-catalog.json) is a `model_catalog_json` file for Codex CLI. It gives Codex the
id, context window and inputs of each model above, so Codex does not fall back to its default 272,000-token window.

```toml
# in a Codex profile file, for example ~/.codex/tensorfactory.config.toml
model_catalog_json = "/absolute/path/to/codex-model-catalog.json"
```

Start Codex with that profile: `codex --profile tensorfactory` (from Codex 0.134.0, `--profile` reads only these files, not `[profiles.<name>]` in `config.toml`).

- The catalog replaces Codex's built-in one while it is set, so only these models show in `/model`. Put it in a
  profile file you use with TensorFactory, not in your main `config.toml`.
- Each entry is listed (`visibility` is `list`) and `priority` follows the table's order. Every other field copies
  the values Codex uses for a model it does not know (`model_info_from_slug` in
  `codex-rs/models-manager/src/model_info.rs`, tag `rust-v0.174.0`). The `base_instructions` text is Codex's own
  fallback prompt, `codex-rs/models-manager/prompt.md` at that tag, from
  [openai/codex](https://github.com/openai/codex) under the Apache-2.0 license, with its six em dashes changed to a
  colon or semicolon (the repo's style rule). Codex refuses a catalog entry without it. The file's `_notice` field says it is modified (Codex ignores the field; 0.172.0 loaded every model in it). Its license is
  [`LICENSE-codex`](LICENSE-codex) and its attribution [`NOTICE`](NOTICE); keep both with the file if you copy it.
- Codex CLI 0.172.0 loaded the file on 2026-12-08 (`codex debug models`) and listed all 11 ids with their context.
  No chat has run through it yet.
