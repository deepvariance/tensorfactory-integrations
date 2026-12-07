/** The vendor we register with VS Code; must match contributes.languageModelChatProviders. */
export const VENDOR = 'deepvariance';

/** Where the extension keeps its state. The key lives only in SecretStorage. */
export const SECRET_API_KEY = 'tensorfactory.apiKey';
export const STATE_BASE_URL = 'tensorfactory.baseUrl';
/** The last model list that loaded, so a failed fetch does not empty the picker. */
export const STATE_MODELS = 'tensorfactory.models';

/**
 * Left behind by releases that used the old gateway. Its key does not work on TensorFactory, so it
 * is deleted rather than sent.
 */
export const LEGACY_SECRET_API_KEY = 'deepvariance.apiKey';
