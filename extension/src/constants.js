/** The vendor we register with VS Code; must match contributes.languageModelChatProviders. */
export const VENDOR = 'tensorfactory';

/** Where the extension keeps its state. The key lives only in SecretStorage. */
export const SECRET_API_KEY = 'tensorfactory.apiKey';
export const STATE_BASE_URL = 'tensorfactory.baseUrl';
/** The last model list that loaded, so a failed fetch does not empty the picker. */
export const STATE_MODELS = 'tensorfactory.models';

/** Command ids, and the ids releases before the rename used: kept working for one release. */
export const COMMANDS = { setup: 'tensorfactory.setup', signOut: 'tensorfactory.signOut' };
export const LEGACY_COMMANDS = { setup: 'deepvariance.setup', signOut: 'deepvariance.signOut' };
