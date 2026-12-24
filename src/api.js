/** TensorFactory's OpenAI-compatible API. Override with --base-url or TENSORFACTORY_BASE_URL. */
export const DEFAULT_BASE_URL = 'https://api.tensorfactory.ai/v1';

/** Where users get a key: the API keys page of the TensorFactory console. */
export const KEYS_HINT = 'Get a key from the API keys page of the TensorFactory console.';

/** Strip trailing slashes so `${baseUrl}/models` never doubles up. */
export function normalizeBaseUrl(baseUrl) {
  return String(baseUrl).trim().replace(/\/+$/, '');
}

/** `text` with every copy of `apiKey` masked, so an error body that echoes the key never shows it. */
export function redactKey(text, apiKey) {
  const value = String(text ?? '');
  return apiKey ? value.split(apiKey).join('[key]') : value;
}

/** The key from TENSORFACTORY_API_KEY, or '' when it is unset or blank. */
export function keyFromEnv(env = process.env) {
  return String(env.TENSORFACTORY_API_KEY ?? '').trim();
}

/**
 * Is TensorFactory answering at all? There is no health route, so ask for the model list without a
 * key: any status below 500 (a 401 included) proves it is up, while a 5xx or a transport error means
 * it is not.
 */
export async function checkHealth({ baseUrl, fetchImpl = fetch, timeoutMs = 10_000 }) {
  const base = normalizeBaseUrl(baseUrl);
  const url = `${base}/models`;

  let response;
  try {
    response = await fetchImpl(url, { method: 'GET', signal: AbortSignal.timeout(timeoutMs) });
  } catch (error) {
    const reason = error.name === 'TimeoutError' ? `no response within ${timeoutMs / 1000}s` : error.message;
    return { ok: false, url, status: null, detail: `Cannot reach ${base} (${reason}).` };
  }

  if (response.status >= 500) {
    return { ok: false, url, status: response.status, detail: `${base} returned HTTP ${response.status}. TensorFactory is not serving requests right now.` };
  }

  return { ok: true, url, status: response.status, detail: `${base} is up (HTTP ${response.status}).` };
}

/**
 * GET /models with the user's key. Doubles as the key check: setup calls it before it installs or
 * writes anything. Error messages never include the key.
 * @returns {Promise<object>} the parsed list, `{items, data}`, popular models first
 */
export async function listModels({ baseUrl, apiKey, fetchImpl = fetch, timeoutMs = 15_000 }) {
  const url = `${normalizeBaseUrl(baseUrl)}/models`;

  let response;
  try {
    response = await fetchImpl(url, {
      method: 'GET',
      headers: { Authorization: `Bearer ${apiKey}` },
      signal: AbortSignal.timeout(timeoutMs),
    });
  } catch (cause) {
    const reason = cause?.name === 'TimeoutError' ? `no response within ${timeoutMs / 1000}s` : cause?.message;
    throw new Error(`Could not reach ${url} (${reason}). Check the base URL and your network.`, { cause });
  }

  const raw = redactKey(await response.text(), apiKey);

  if (response.status === 401 || response.status === 403) {
    throw new Error(`TensorFactory rejected the API key (HTTP ${response.status}). ${KEYS_HINT}`);
  }
  if (!response.ok) {
    throw new Error(`${url} returned HTTP ${response.status}. ${truncate(raw)}`);
  }

  let body;
  try {
    body = JSON.parse(raw);
  } catch {
    throw new Error(`${url} returned a non-JSON response: ${truncate(raw)}`);
  }
  // JSON.parse can return null or a primitive; reject those here rather than fail later.
  if (!body || typeof body !== 'object') throw new Error(`${url} returned no model list: ${truncate(raw)}`);
  return body;
}

function truncate(text, max = 300) {
  const clean = String(text).trim();
  if (!clean) return '';
  return clean.length > max ? `${clean.slice(0, max)}…` : clean;
}
