# Resolve user settings, not project files or the vendors' cache directories.
$tools = [ordered]@{
    opencode = 'OpenCode'; cline = 'Cline'; kilo = 'Kilo Code'; zed = 'Zed'; goose = 'Goose'
    aider = 'Aider'; pi = 'Pi'; interpreter = 'Open Interpreter'; codex = 'Codex CLI'; qwen = 'Qwen Code'
    crush = 'Crush'; omp = 'oh-my-pi'; hermes = 'Hermes Agent'; openclaw = 'OpenClaw'; droid = 'Factory Droid'
}

function Use-Path([string]$Override, [string]$Default) {
    if (!$Override) { return $Default }
    if ($Override -match '^~[\\/]') { return Join-Path $userDir $Override.Substring(2) }
    if (![IO.Path]::IsPathRooted($Override)) { Fail 'Set configuration directory overrides to absolute paths.' }
    return [IO.Path]::GetFullPath($Override)
}

function Get-ToolDir([string]$Tool) {
    switch ($Tool) {
        'opencode' { Use-Path $env:OPENCODE_CONFIG_DIR (Join-Path $configDir 'opencode') }
        'kilo' { Use-Path $env:KILO_CONFIG_DIR (Join-Path $configDir 'kilo') }
        'cline' {
            if ($env:CLINE_DATA_DIR) { return Use-Path $env:CLINE_DATA_DIR }
            $root = Use-Path $env:CLINE_DIR (Join-Path $userDir '.cline')
            if (!$env:CLINE_DIR -and $env:HOME -and $env:HOME -ne $userDir) {
                $cli = Join-Path $env:HOME '.cline'
                if ([IO.Directory]::Exists($cli) -and [IO.Directory]::Exists($root)) { Fail 'Cline has two homes. Set CLINE_DATA_DIR to the active data directory.' }
                if ([IO.Directory]::Exists($cli)) { $root = $cli }
            }
            Join-Path $root 'data'
        }
        'zed' { Join-Path $roaming 'Zed' }
        'goose' { Join-Path (Use-Path $env:GOOSE_PATH_ROOT (Join-Path $roaming 'Block/goose')) 'config' }
        'aider' { Join-Path $userDir '.aider' }
        'pi' { Use-Path $env:PI_CODING_AGENT_DIR (Join-Path $userDir '.pi/agent') }
        'interpreter' { Use-Path $env:INTERPRETER_HOME (Join-Path $userDir '.openinterpreter') }
        'codex' { Use-Path $env:CODEX_HOME (Join-Path $userDir '.codex') }
        'qwen' { Use-Path $env:QWEN_HOME (Join-Path $userDir '.qwen') }
        'crush' { Use-Path $env:CRUSH_GLOBAL_CONFIG (Join-Path $configDir 'crush') }
        'omp' {
            if ($env:TF_OMP_DIR) { return Use-Path $env:TF_OMP_DIR }
            $root = Join-Path $userDir '.omp'
            if ($env:PI_CONFIG_DIR) {
                if ($env:PI_CONFIG_DIR -notmatch '^[a-zA-Z0-9._-]+$' -or $env:PI_CONFIG_DIR -in '.', '..') { Fail 'Invalid PI_CONFIG_DIR.' }
                $root = Join-Path $userDir $env:PI_CONFIG_DIR
            }
            $profileName = $env:OMP_PROFILE
            if ($null -eq $profileName) { $profileName = $env:PI_PROFILE }
            if ($profileName -and $profileName -ne 'default') {
                if ($profileName -notmatch '^[a-z0-9][a-z0-9._-]{0,63}$') { Fail 'Invalid OMP profile.' }
                return Join-Path $root "profiles/$profileName/agent"
            }
            Use-Path $env:PI_CODING_AGENT_DIR (Join-Path $root 'agent')
        }
        'hermes' {
            if ($env:HERMES_DATA_DIR_SUFFIX -match '[\\/:]') { Fail 'Invalid HERMES_DATA_DIR_SUFFIX.' }
            Use-Path $env:HERMES_HOME (Join-Path $localData ('hermes' + $env:HERMES_DATA_DIR_SUFFIX))
        }
        'openclaw' {
            if ($env:OPENCLAW_CONFIG_PATH) { return [IO.Path]::GetDirectoryName((Use-Path $env:OPENCLAW_CONFIG_PATH)) }
            $root = Use-Path $env:OPENCLAW_HOME (Use-Path $env:HOME $userDir)
            $folder = '.openclaw'
            if ($env:OPENCLAW_PROFILE -and $env:OPENCLAW_PROFILE -ne 'default') {
                if ($env:OPENCLAW_PROFILE -notmatch '^[a-z0-9_-]+$') { Fail 'Invalid OpenClaw profile.' }
                $folder += '-' + $env:OPENCLAW_PROFILE
            }
            Use-Path $env:OPENCLAW_STATE_DIR (Join-Path $root $folder)
        }
        'droid' { Join-Path $userDir '.factory' }
    }
}

function Test-Tool([string]$Tool) {
    # Probe only literal names from $tools.Keys. Get-Command can fall back
    # to module discovery on a miss, even when asking only for executables.
    if ($null -eq $script:toolDirs) {
        $script:toolDirs = @(foreach ($entry in ([string]$env:PATH -split [IO.Path]::PathSeparator)) {
            $dir = $entry.Trim().Trim('"')
            if (![string]::IsNullOrWhiteSpace($dir)) { $dir }
        })
        $script:toolSuffixes = @('.ps1')
        if ($onWindows) {
            $extensions = $env:PATHEXT
            if ([string]::IsNullOrWhiteSpace($extensions)) { $extensions = '.COM;.EXE;.BAT;.CMD' }
            foreach ($ext in $extensions.Split(';')) {
                $suffix = $ext.Trim()
                if ($suffix -match '^\.[a-z0-9_-]+$' -and $suffix -notin $script:toolSuffixes) {
                    $script:toolSuffixes += $suffix
                }
            }
        } else { $script:toolSuffixes += '' }
    }
    foreach ($dir in $script:toolDirs) {
        foreach ($suffix in $script:toolSuffixes) {
            if ([IO.File]::Exists("$dir/$Tool$suffix")) { return $true }
        }
    }
    if ($Tool -eq 'aider' -and [IO.File]::Exists((Join-Path $userDir '.aider.conf.yml'))) { return $true }
    if ($Tool -in 'cline','kilo') {
        $extension = if ($Tool -eq 'cline') { 'saoudrizwan.claude-dev-*' } else { 'kilocode.kilo-code-*' }
        foreach ($editor in '.vscode','.vscode-insiders','.cursor','.windsurf','.vscode-oss') {
            $dir = Join-Path $userDir "$editor/extensions"
            if ([IO.Directory]::Exists($dir) -and [IO.Directory]::GetDirectories($dir, $extension).Length) { return $true }
        }
    }
    $dir = Get-ToolDir $Tool
    return [IO.Directory]::Exists($dir) -and [IO.Directory]::GetFileSystemEntries($dir).Length -gt 0
}

function Select-File([string]$Stem, [string]$Preferred, [string]$Alternate) {
    if ((Test-StagedFile "$Stem.$Alternate") -and !(Test-StagedFile "$Stem.$Preferred")) { return "$Stem.$Alternate" }
    return "$Stem.$Preferred"
}

function Open-Yaml([string]$Path) {
    $doc = New-ToolFile $Path 'block'
    # We splice into a block mapping, never after a flow map, list or scalar.
    $mapping = $false
    foreach ($line in ($doc.text -split '\r?\n')) {
        if ($line -match '^\s*(?:#.*)?$' -or ($mapping -and $line.StartsWith(' '))) { continue }
        if ($line -notmatch '^[A-Za-z0-9_][A-Za-z0-9_.-]*:(?:[ \t]|$)' -or $line -match '^[^:]+:[ \t]*[&*!]') {
            Fail "Unsupported YAML in $Path. Add TensorFactory manually."
        }
        $mapping = $true
    }
    return $doc
}

function Add-YamlChild($Doc, [string]$Parent, [string]$Name, [string]$Body) {
    $match = [regex]::Match($Doc.text, "(?m)^${Parent}:[^`n]*(?:`n|$)")
    if (!$match.Success) { Add-Block $Doc ("${Parent}:`n" + $Body); return }
    $offset = $match.Index + $match.Length
    $children = [regex]::Match($Doc.text.Substring($offset), '(?m)\A(?:[ \t#].*(?:\n|$)|\r?\n)*').Value
    if ($match.Value -notmatch "^${Parent}:\s*(?:#.*)?\s*$" -or $children -match "(?m)^\s+${Name}:" -or $children -match '(?m)^\t') {
        Fail "The $Parent section already defines $Name or uses inline YAML. Add it manually."
    }
    $indent = [regex]::Match($children, '(?m)^( +)[^ #\r\n]').Groups[1].Value
    if (!$indent) { $indent = '  ' }
    Add-Block $Doc ($Body -replace '(?m)^  ', $indent) $offset ($indent + '#')
}

function Set-ToolConfig([string]$Tool, $Model, [string]$Key) {
    $dir = Get-ToolDir $Tool
    $id = $Model.id
    $ctx = $Model.context
    $route = "tensorfactory/$id"
    $keyVar = 'TENSORFACTORY_API_KEY'
    $keyRef = '${TENSORFACTORY_API_KEY}'
    $fileRef = '{file:' + $keyFile.Replace('\','/') + '}'
    switch ($Tool) {
        { $_ -in 'opencode','kilo' } {
            $path = Select-File (Join-Path $dir $Tool) 'json' 'jsonc'
            if ($Tool -eq 'kilo') { $path = Use-Path $env:KILO_CONFIG $path }
            $doc = Open-Json $path
            $settings = @{ baseURL = $baseUrl; apiKey = $fileRef }
            $models = @{ $id = @{ name = $id } }
            if (Get-JsonChild $doc.root 'providers') {
                Set-JsonField $doc @('providers','tensorfactory') @{ name = 'TensorFactory'; package = '@opencode/ai/providers/openai-compatible'; settings = $settings; models = $models }
            } else {
                Set-JsonField $doc @('provider','tensorfactory') @{ name = 'TensorFactory'; npm = '@ai-sdk/openai-compatible'; options = $settings; models = $models }
            }
            Set-JsonField $doc 'model' $route
        }
        'cline' {
            $doc = Open-Json (Join-Path $dir 'settings/providers.json')
            if (!(Get-JsonChild $doc.root 'version')) { Set-JsonField $doc 'version' 1 }
            if (!(Get-JsonChild $doc.root 'modes')) { Set-JsonField $doc 'modes' @{} }
            # Cline updates its own timestamp and adds settings independently.
            # A change to either must not strand our credentials during undo.
            $provider = @('providers','openai-compatible')
            $settings = $provider + 'settings'
            Set-JsonField $doc ($settings + 'provider') 'openai-compatible'
            Set-JsonField $doc ($settings + 'apiKey') $Key -Guard
            Set-JsonField $doc ($settings + 'model') $id
            Set-JsonField $doc ($settings + 'baseUrl') $baseUrl -Guard
            Set-JsonField $doc ($provider + 'updatedAt') ([DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ'))
            Set-JsonField $doc ($provider + 'tokenSource') 'manual'
            Set-JsonField $doc 'lastUsedProvider' 'openai-compatible'
            $legacy = Join-Path $dir 'globalState.json'
            if (Test-StagedFile $legacy) {
                $doc = Open-Json $legacy
                foreach ($mode in 'act','plan') {
                    Set-JsonField $doc "${mode}ModeApiProvider" 'openai'
                    Set-JsonField $doc "${mode}ModeOpenAiModelId" $id
                }
                Set-JsonField $doc 'openAiBaseUrl' $baseUrl -Guard
            }
            $secrets = Join-Path $dir 'secrets.json'
            if (Test-StagedFile $secrets) { Set-JsonField (Open-Json $secrets) 'openAiApiKey' $Key -Guard }
        }
        'zed' {
            $doc = Open-Json (Join-Path $dir 'settings.json')
            $modelEntry = @{ name = $id; display_name = "$id (TensorFactory)"; max_tokens = $ctx
                capabilities = @{ tools = $true; images = $false; parallel_tool_calls = $false; prompt_cache_key = $false } }
            Set-JsonField $doc @('language_models','openai_compatible','tensorfactory') @{ api_url = $baseUrl; available_models = @($modelEntry) }
            if (!(Get-JsonChild (Get-JsonChild $doc.root 'agent') 'default_model')) {
                Set-JsonField $doc @('agent','default_model') @{ provider = 'tensorfactory'; model = $id }
            }
        }
        'goose' {
            $provider = @{ name = 'tensorfactory'; engine = 'openai'; display_name = 'TensorFactory'; api_key_env = $keyVar
                base_url = "$baseUrl/chat/completions"; models = @(@{ name = $id; context_limit = $ctx }); supports_streaming = $true; requires_auth = $true }
            Set-OwnedFile (Join-Path $dir 'custom_providers/tensorfactory.json') (ConvertTo-JsonText $provider)
            $path = Join-Path $dir 'config.yaml'
            if ((Get-StagedText $path) -notmatch '(?m)^(active_provider|GOOSE_PROVIDER|GOOSE_MODEL):') {
                Add-Block (Open-Yaml $path) "GOOSE_PROVIDER: tensorfactory`nGOOSE_MODEL: `"$id`""
            } else { Say 'Keeping your Goose default. Choose TensorFactory with goose configure.' }
        }
        'aider' {
            $doc = Open-Yaml (Join-Path $userDir '.aider.conf.yml')
            if ($doc.text -match '(?m)^(model|openai-api-base|openai-api-key|env-file|api-key):') { Fail 'Aider already sets a model, endpoint or key. Configure it manually.' }
            $path = Join-Path $tfDir 'aider.env'
            Set-OwnedFile $path "OPENAI_API_KEY=$Key`r`n"
            Add-Block $doc "model: openai/$id`nopenai-api-base: $baseUrl`nenv-file: $(ConvertTo-JsonText $path)"
            $metadata = @{ max_input_tokens = $ctx; max_tokens = 8192; max_output_tokens = 8192; litellm_provider = 'openai'; mode = 'chat' }
            if ($null -ne $Model.price.input) {
                $metadata.input_cost_per_token = $Model.price.input / 1000000.0
                $metadata.output_cost_per_token = $Model.price.output / 1000000.0
            }
            Set-JsonField (Open-Json (Join-Path $userDir '.aider.model.metadata.json')) "openai/$id" $metadata
        }
        'pi' {
            $doc = Open-Json (Join-Path $dir 'models.json')
            Set-JsonField $doc @('providers','tensorfactory') @{ baseUrl = $baseUrl; api = 'openai-completions'; apiKey = $keyRef; models = @(@{ id = $id; contextWindow = $ctx }) }
            $doc = Open-Json (Join-Path $dir 'settings.json')
            Set-JsonField $doc 'defaultProvider' 'tensorfactory'
            Set-JsonField $doc 'defaultModel' $id
        }
        { $_ -in 'codex','interpreter' } {
            $doc = New-ToolFile (Join-Path $dir 'config.toml') 'block'
            $root = ($doc.text -split '(?m)^\s*\[', 2)[0]
            if ($root -match '(?m)^\s*(model|model_provider|profile|harness|model_context_window)\s*=' -or $doc.text -match '(?m)^\s*\[model_providers\.tensorfactory') {
                Fail "$Tool already has model settings. Configure the provider manually."
            }
            $wire = 'responses'; $extra = "model_context_window = $ctx"
            if ($Tool -eq 'interpreter') { $wire = 'chat'; $extra = 'harness = ""' }
            Add-Block $doc "model_provider = `"tensorfactory`"`nmodel = `"$id`"`n$extra" 0
            Add-Block $doc "[model_providers.tensorfactory]`nname = `"TensorFactory`"`nbase_url = `"$baseUrl`"`nwire_api = `"$wire`"`nenv_key = `"$keyVar`""
        }
        'qwen' {
            $doc = Open-Json (Join-Path $dir 'settings.json')
            Set-JsonField $doc @('modelProviders','openai') @{
                id = $id; name = "$id (TensorFactory)"; envKey = $keyVar; baseUrl = $baseUrl; generationConfig = @{ contextWindowSize = $ctx }
            } 'id' -First
            Set-JsonField $doc @('security','auth','selectedType') 'openai'
            Set-JsonField $doc @('model','name') $id
        }
        'crush' {
            $rc = Join-Path $dir 'crushrc'; $json = Join-Path $dir 'crush.json'
            if ((Test-StagedFile $json) -and !(Test-StagedFile $rc)) {
                $doc = Open-Json $json
                Set-JsonField $doc @('providers','tensorfactory') @{
                    name = 'TensorFactory'; type = 'openai-compat'; base_url = $baseUrl; api_key = '$TENSORFACTORY_API_KEY'
                    models = @(@{ id = $id; name = $id; context_window = $ctx; default_max_tokens = 8192 })
                }
                foreach ($size in 'large','small') { Set-JsonField $doc @('models',$size) @{ provider = 'tensorfactory'; model = $id } }
            } else {
                $doc = New-ToolFile $rc 'block'
                if ($doc.text -match 'provider\s+add\s+tensorfactory') { Fail 'Crush already defines a TensorFactory provider.' }
                Add-Block $doc @"
provider add tensorfactory --type completions --base-url "$baseUrl" --api-key "`$TENSORFACTORY_API_KEY"
model add $route --name "$id" --context-window $ctx --default-max-tokens 8192
model large $route
model small $route
"@
            }
        }
        'omp' {
            $doc = Open-Yaml (Select-File (Join-Path $dir 'models') 'yml' 'yaml')
            Add-YamlChild $doc 'providers' 'tensorfactory' @"
  tensorfactory:
    baseUrl: $baseUrl
    api: openai-completions
    apiKey: $keyVar
    models:
      - id: "$id"
        contextWindow: $ctx
        maxTokens: 8192
        compat:
          maxTokensField: max_tokens
"@
            $path = Select-File (Join-Path $dir 'config') 'yml' 'yaml'
            $before = Get-StagedText $path
            if ($before -match '(?m)^modelRoles:[ \t]*[^\s#]|^\s+default:') { Say "Keeping the current OMP default. Start with: omp --model $route" }
            else { Add-YamlChild (Open-Yaml $path) 'modelRoles' 'default' "  default: $route" }
        }
        'hermes' {
            if ($ctx -lt 64000) { Fail 'Hermes needs at least 64,000 tokens of context. Pick another model with --model.' }
            $doc = Open-Yaml (Join-Path $dir 'config.yaml')
            if ($doc.text -match '(?m)^model:') { Fail 'Hermes already has a model. Choose TensorFactory with hermes model.' }
            Add-Block $doc "model:`n  default: `"$id`"`n  provider: custom`n  base_url: $baseUrl`n  key_env: $keyVar`n  context_length: $ctx"
            $dotEnv = Join-Path $dir '.env'
            if ((Get-StagedText $dotEnv) -match '(?m)^\s*(export\s+)?TENSORFACTORY_API_KEY\s*=') { Say 'Keeping the TensorFactory key already in the Hermes .env file.' }
            else { Add-Block (New-ToolFile $dotEnv 'block') "$keyVar=$Key" }
        }
        'openclaw' {
            if ($env:OPENCLAW_CONFIG_READONLY -eq '1' -or $env:OPENCLAW_NIX_MODE -eq '1') { Fail 'OpenClaw settings are read-only.' }
            $doc = Open-Json (Use-Path $env:OPENCLAW_CONFIG_PATH (Join-Path $dir 'openclaw.json'))
            Set-JsonField $doc @('models','providers','tensorfactory') @{
                baseUrl = $baseUrl; apiKey = $keyRef; api = 'openai-completions'; models = @(@{ id = $id; name = "$id (TensorFactory)"; contextWindow = $ctx; maxTokens = 8192 })
            }
            Set-JsonField $doc @('agents','defaults','model','primary') $route
        }
        'droid' {
            if ($ctx -le 16384) { Fail 'Droid needs more than 16,384 tokens of context. Pick another model with --model.' }
            $doc = Open-Json (Join-Path $dir 'settings.json')
            $limit = $ctx - 8192
            Set-JsonField $doc 'customModels' @{
                model = $id; displayName = "$id (TensorFactory)"; baseUrl = $baseUrl; apiKey = $keyRef
                provider = 'generic-chat-completion-api'; maxOutputTokens = 8192; maxContextLimit = $limit
            } 'model'
            if ($limit -lt 250000 -and !(Get-JsonChild $doc.root 'compactionTokenLimit')) {
                Set-JsonField $doc 'compactionTokenLimit' ([Math]::Floor($limit * 0.8))
            }
            Say 'Choose TensorFactory under Custom Models in Droid /model.'
        }
    }
}
