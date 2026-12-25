"""Windows paths and consumer-facing settings, independent of the installer's manifests."""

import json
import re
import tomllib
from pathlib import Path

import yaml

FIXTURES = Path(__file__).parent / 'fixtures'
KEY = 'tf_test_windows_not_a_real_key'
KEY_NAME = 'TENSORFACTORY_API_KEY'
KEY_REF = '${TENSORFACTORY_API_KEY}'
MODEL = 'qwen/qwen4-35b-a3b'
ROUTE = 'tensorfactory/' + MODEL
# Added to the fixture list: a security model run more than MODEL (never the default), a 1M-token model whose
# name loses its quotes, a model too small for Droid and Claude Code, and one that isn't available yet.
SECURITY = 'sec/open-weights-uncensored'
LONG = 'chat/long'
SMALL = 'chat/small'
EXTRA = [
    {'id': SECURITY, 'name': 'Open Weights Uncensored', 'kind': 'language', 'context_length': 524288,
     'capabilities': {'tools': True}, 'security_restricted': True},
    {'id': LONG, 'name': 'Long "Chat" 1M', 'kind': 'language', 'context_length': 1048576, 'capabilities': {'tools': True}},
    {'id': SMALL, 'name': 'Small Chat', 'kind': 'language', 'context_length': 16000, 'capabilities': {'tools': True}},
    {'id': 'chat/soon', 'kind': 'language', 'status': 'coming_soon', 'context_length': 131072, 'capabilities': {'tools': True}},
]
# The start model first, then the rest in list order (popular first). deepseek calls no tools.
MODELS = [MODEL, SECURITY, LONG, SMALL]
CONTEXTS = {MODEL: 131072, SECURITY: 524288, LONG: 1048576, SMALL: 16000}
NAMES = {MODEL: MODEL, SECURITY: 'Open Weights Uncensored', LONG: 'Long Chat 1M', SMALL: 'Small Chat'}
ROOMY = [MODEL, SECURITY, LONG]  # Droid (over 16,384 tokens) and Claude Code (at least 64,000)
TARGETS = {
    'opencode': 'custom config/opencode/opencode.json',
    'kilo': 'custom config/kilo/kilo.json',
    'cline': '.cline/data/settings/providers.json',
    'zed': 'Roaming/Zed/settings.json',
    'goose': 'Roaming/Block/goose/config/config.yaml',
    'aider': '.aider.conf.yml',
    'pi': '.pi/agent/models.json',
    'codex': '.codex/config.toml',
    'interpreter': '.openinterpreter/config.toml',
    'qwen': '.qwen/settings.json',
    'crush': 'custom config/crush/crushrc',
    'omp': '.omp/agent/models.yml',
    'hermes': 'Local/hermes/config.yaml',
    'openclaw': '.openclaw/openclaw.json',
    'droid': '.factory/settings.json',
    'claude': '.claude/settings.json',
}


def catalog():
    data = json.loads((FIXTURES / 'api/models-final.json').read_bytes())
    qwen = next(item for item in data['items'] if item['id'] == MODEL)
    qwen['context_length'] = 131072
    qwen['stats'] = {'p95_s': 6.5, 'success_pct': 98.9}
    # The security model is the most popular chat model here: right after the image model.
    data['items'][1:1] = EXTRA[:1]
    data['items'] += EXTRA[1:]
    data['items'][-3]['stats'] = {'p95_s': 2.25, 'success_pct': 100}
    return data


def seed_configs(profile):
    files = {path: tool + '/' + Path(path).name.lstrip('.') for tool, path in TARGETS.items()}
    files.update({
        '.cline/data/globalState.json': 'cline/globalState.json',
        '.cline/data/secrets.json': 'cline/secrets.json',
        '.aider.model.metadata.json': 'aider/model.metadata.json',
        '.pi/agent/settings.json': 'pi/settings.json',
        '.omp/agent/config.yml': 'omp/config.yml',
        'Local/hermes/.env': 'hermes/.env',
    })
    for path, fixture in files.items():
        file = profile.home / path
        file.parent.mkdir(exist_ok=True, parents=True)
        file.write_bytes((FIXTURES / fixture).read_bytes())


def read_json(file):
    return json.loads(file.read_bytes())


def read_yaml(file):
    return yaml.safe_load(file.read_bytes())


def check_editors(profile, files):
    for tool in ('opencode', 'kilo'):
        config = read_json(files[tool])
        assert config['model'] == ROUTE
        entry = config['provider']['tensorfactory']
        assert entry['npm'] == '@ai-sdk/openai-compatible' and list(entry['models']) == MODELS
        assert entry['models'][LONG] == {'name': NAMES[LONG], 'limit': {'context': 1048576, 'output': 32000}}
        assert entry['models'][SMALL]['limit'] == {'context': 16000, 'output': 8192}
        assert entry['options']['baseURL'] == profile.base
        assert entry['options']['apiKey'] == '{file:' + (profile.state / 'api_key').as_posix() + '}'
    assert read_json(files['kilo'])['autoupdate'] is True
    assert read_json(files['opencode'])['provider']['ollama']['options']['baseURL'] == 'http://localhost:11434/v1'
    cline = read_json(files['cline'])
    assert cline['lastUsedProvider'] == 'openai-compatible'
    settings = cline['providers']['openai-compatible']['settings']
    assert settings['baseUrl'] == profile.base and settings['model'] == MODEL and settings['apiKey'] == KEY
    assert cline['providers']['anthropic']['settings']['model'] == 'claude-sonnet'
    assert read_json(profile.home / '.cline/data/secrets.json')['openAiApiKey'] == KEY
    assert read_json(profile.home / '.cline/data/globalState.json')['planModeOpenAiModelId'] == MODEL
    # This fixture has whole-line comments and trailing commas. Preserve the user's comments, too.
    raw = files['zed'].read_text(encoding='utf-8')
    assert '// Zed settings' in raw
    zed = json.loads(re.sub(r',\s*([}\]])', r'\1', re.sub(r'(?m)^\s*//.*$', '', raw)))
    provider = zed['language_models']['openai_compatible']['tensorfactory']
    assert provider['api_url'] == profile.base and [m['name'] for m in provider['available_models']] == MODELS
    assert [m['max_tokens'] for m in provider['available_models']] == [CONTEXTS[m] for m in MODELS]
    assert provider['available_models'][2]['display_name'] == NAMES[LONG] + ' (TensorFactory)'
    assert zed['ui_font_size'] == 16 and zed['agent']['default_model']['model'] == MODEL


def check_yaml_tools(profile, files):
    goose = read_json(files['goose'].parent / 'custom_providers/tensorfactory.json')
    assert goose['api_key_env'] == KEY_NAME and goose['base_url'] == profile.base + '/chat/completions'
    assert [(m['name'], m['context_limit']) for m in goose['models']] == [(m, CONTEXTS[m]) for m in MODELS]
    defaults = read_yaml(files['goose'])
    assert defaults['GOOSE_MODEL'] == MODEL and defaults['extensions']['developer']['enabled']
    aider = read_yaml(files['aider'])
    assert aider['dark-mode'] and aider['model'] == 'openai/' + MODEL and aider['openai-api-base'] == profile.base
    assert Path(aider['env-file']) == profile.state / 'aider.env'
    assert (profile.state / 'aider.env').read_text().strip() == 'OPENAI_API_KEY=' + KEY
    metadata = read_json(profile.home / '.aider.model.metadata.json')
    assert metadata['openai/' + MODEL]['max_input_tokens'] == 131072 and 'openai/other' in metadata
    providers = read_yaml(files['omp'])['providers']
    assert providers['tensorfactory']['apiKey'] == KEY_NAME and 'ollama' in providers
    assert [(m['id'], m['name'], m['contextWindow']) for m in providers['tensorfactory']['models']] == [
        (m, NAMES[m], CONTEXTS[m]) for m in MODELS]
    assert read_yaml(files['omp'].parent / 'config.yml')['modelRoles']['default'] == ROUTE
    hermes = read_yaml(files['hermes'])
    assert hermes['model']['provider'] == 'custom' and hermes['model']['default'] == MODEL
    assert hermes['model']['key_env'] == KEY_NAME and hermes['agent']['max_turns'] == 60
    lines = (files['hermes'].parent / '.env').read_text().splitlines()
    assert lines.count(KEY_NAME + '=' + KEY) == 1 and 'OPENROUTER_API_KEY=or-test' in lines


def check_agents(profile, files):
    for tool, wire in (('codex', 'responses'), ('interpreter', 'chat')):
        config = tomllib.loads(files[tool].read_text(encoding='utf-8'))
        assert config['model'] == MODEL and config['approval_policy'] == 'on-request'
        provider = config['model_providers']['tensorfactory']
        assert provider['wire_api'] == wire and provider['base_url'] == profile.base
        assert provider['env_key'] == KEY_NAME and 'auth' not in provider
    pi = read_json(files['pi'])['providers']
    assert pi['tensorfactory']['apiKey'] == KEY_REF and [m['id'] for m in pi['tensorfactory']['models']] == MODELS
    assert 'ollama' in pi and read_json(files['pi'].parent / 'settings.json')['defaultModel'] == MODEL
    qwen = read_json(files['qwen'])
    *ours, previous = qwen['modelProviders']['openai']
    assert [m['id'] for m in ours] == MODELS and {m['envKey'] for m in ours} == {KEY_NAME} and previous['id'] == 'gpt-5'
    assert ours[2]['name'] == NAMES[LONG] + ' (TensorFactory)' and ours[2]['generationConfig']['contextWindowSize'] == 1048576
    assert qwen['security']['auth']['selectedType'] == 'openai' and qwen['model']['name'] == MODEL
    crush = files['crush'].read_text(encoding='utf-8')
    assert '--api-key "$TENSORFACTORY_API_KEY"' in crush and 'option set auto-update false' in crush
    assert crush.count('model large ' + ROUTE) == 1 and crush.count('model small ' + ROUTE) == 1
    assert re.findall(r'(?m)^model add tensorfactory/(\S+) --name "([^"]*)"', crush) == [(m, NAMES[m]) for m in MODELS]
    claw = read_json(files['openclaw'])
    assert claw['models']['providers']['tensorfactory']['apiKey'] == KEY_REF
    assert [m['id'] for m in claw['models']['providers']['tensorfactory']['models']] == MODELS
    assert claw['agents']['defaults']['model']['primary'] == ROUTE and claw['agents']['defaults']['workspace'] == '/w'
    droid = read_json(files['droid'])
    local, model, *more = droid['customModels']
    assert local['model'] == 'llama3' and model['model'] == MODEL and model['apiKey'] == KEY_REF
    assert model['provider'] == 'generic-chat-completion-api' and model['baseUrl'] == profile.base
    assert [m['model'] for m in [model, *more]] == ROOMY and model['maxContextLimit'] == 131072 - 8192
    # Only a window under Droid's 250,000-token default gets a compaction limit of its own.
    assert droid['compactionTokenLimitPerModel'] == {MODEL: 98304} and 'compactionTokenLimit' not in droid


def check_claude(profile, file):
    claude = read_json(file)
    assert claude['apiKeyHelper'] == 'type "' + str(profile.state / 'api_key') + '"'
    assert claude['model'] == MODEL and claude['permissions'] == {'allow': ['Bash(ls:*)']}
    picker = claude['modelPicker']
    assert picker['replaceBuiltInOptions'] is True
    assert picker['options'] == [{'model': m + ('[1m]' if m == LONG else ''), 'label': NAMES[m], 'description': m} for m in ROOMY]
    env = claude['env']
    assert env.pop('FOO') == '1' and env.pop('ANTHROPIC_BASE_URL') == profile.base.removesuffix('/v1')
    assert env.pop('ANTHROPIC_API_KEY') == '' and env.pop('ANTHROPIC_AUTH_TOKEN') == ''
    clouds = ('BEDROCK', 'VERTEX', 'FOUNDRY', 'ANTHROPIC_AWS', 'ANTHROPIC_GOOGLE_CLOUD', 'MANTLE')
    assert [env.pop(f'CLAUDE_CODE_USE_{cloud}') for cloud in clouds] == [''] * len(clouds)
    assert env.pop('ANTHROPIC_CUSTOM_HEADERS') == '' and env.pop('ANTHROPIC_MODEL') == ''
    assert env.pop('CLAUDE_CODE_MAX_CONTEXT_TOKENS') == '131072'
    names = ('OPUS', 'SONNET', 'HAIKU', 'FABLE')
    assert env == {**{f'ANTHROPIC_DEFAULT_{n}_MODEL': MODEL for n in names}, 'CLAUDE_CODE_AUTO_MODE_MODEL': MODEL}


def check_configs(profile):
    files = {name: profile.home / path for name, path in TARGETS.items()}
    assert (profile.state / 'api_key').read_text().strip() == KEY
    for name, file in files.items():
        if name != 'cline':
            assert KEY.encode() not in file.read_bytes(), f'Unexpected inline key in {name}'
    check_editors(profile, files)
    check_yaml_tools(profile, files)
    check_agents(profile, files)
    check_claude(profile, files['claude'])
