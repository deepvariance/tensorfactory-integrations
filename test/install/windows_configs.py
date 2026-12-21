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
}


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
        assert entry['npm'] == '@ai-sdk/openai-compatible' and MODEL in entry['models']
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
    assert provider['api_url'] == profile.base and provider['available_models'][0]['name'] == MODEL
    assert zed['ui_font_size'] == 16 and zed['agent']['default_model']['model'] == MODEL


def check_yaml_tools(profile, files):
    goose = read_json(files['goose'].parent / 'custom_providers/tensorfactory.json')
    assert goose['api_key_env'] == KEY_NAME and goose['base_url'] == profile.base + '/chat/completions'
    assert goose['models'][0]['name'] == MODEL and goose['models'][0]['context_limit'] == 131072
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
    assert providers['tensorfactory']['models'][0]['id'] == MODEL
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
    assert pi['tensorfactory']['apiKey'] == KEY_REF and pi['tensorfactory']['models'][0]['id'] == MODEL
    assert 'ollama' in pi and read_json(files['pi'].parent / 'settings.json')['defaultModel'] == MODEL
    qwen = read_json(files['qwen'])
    first, previous = qwen['modelProviders']['openai']
    assert first['envKey'] == KEY_NAME and first['id'] == MODEL and previous['id'] == 'gpt-5'
    assert qwen['security']['auth']['selectedType'] == 'openai' and qwen['model']['name'] == MODEL
    crush = files['crush'].read_text(encoding='utf-8')
    assert '--api-key "$TENSORFACTORY_API_KEY"' in crush and 'option set auto-update false' in crush
    assert crush.count('model large ' + ROUTE) == 1 and crush.count('model small ' + ROUTE) == 1
    claw = read_json(files['openclaw'])
    assert claw['models']['providers']['tensorfactory']['apiKey'] == KEY_REF
    assert claw['agents']['defaults']['model']['primary'] == ROUTE and claw['agents']['defaults']['workspace'] == '/w'
    droid = read_json(files['droid'])
    local, model = droid['customModels']
    assert local['model'] == 'llama3' and model['model'] == MODEL and model['apiKey'] == KEY_REF
    assert model['provider'] == 'generic-chat-completion-api' and model['baseUrl'] == profile.base


def check_configs(profile):
    files = {name: profile.home / path for name, path in TARGETS.items()}
    assert (profile.state / 'api_key').read_text().strip() == KEY
    for name, file in files.items():
        if name != 'cline':
            assert KEY.encode() not in file.read_bytes(), f'Unexpected inline key in {name}'
    check_editors(profile, files)
    check_yaml_tools(profile, files)
    check_agents(profile, files)
