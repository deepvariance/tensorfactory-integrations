# Resolve user settings, not project files or the vendors' cache directories.
$tools = [ordered]@{
    opencode = 'OpenCode'; cline = 'Cline'; kilo = 'Kilo Code'; zed = 'Zed'; goose = 'Goose'
    aider = 'Aider'; pi = 'Pi'; interpreter = 'Open Interpreter'; codex = 'Codex CLI'; qwen = 'Qwen Code'
    crush = 'Crush'; omp = 'oh-my-pi'; hermes = 'Hermes Agent'; openclaw = 'OpenClaw'; droid = 'Factory Droid'
    claude = 'Claude Code'
}
# The assistants `mcp` connects to our MCP server. The record of each is named mcp-<name>, beside the tools' own.
$assistants = [ordered]@{ claude = 'Claude Code'; codex = 'Codex CLI'; cursor = 'Cursor'; vscode = 'VS Code' }
$mcpUrl = 'https://tensorfactory.ai/mcp'
$claudeHeaders = '{"Authorization":"Bearer ${TENSORFACTORY_API_KEY}"}'   # of our entry in Claude Code, which fills in the variable
function Get-Label([string]$Name) {
    if ($tools.Contains($Name)) { return $tools[$Name] }
    return "$($assistants[$Name -creplace '^mcp-', ''])'s MCP servers"
}
# These hold one model for a custom provider, so setup asks which. The others get every chat model that calls
# tools in their own model list (Hermes reads ours live), and the user picks there.
$oneModel = @('cline','aider','interpreter','codex')

# The models a tool's own list gets (Get-AllModels), less those too small for the tool. A tool that holds one
# model, and Hermes, get none.
function Get-ToolModels([string]$Tool, $All) {
    if ($Tool -in $oneModel -or $Tool -eq 'hermes' -or !$tools.Contains($Tool)) { return $null }
    $least = 0
    if ($Tool -eq 'droid') { $least = 16385 }
    if ($Tool -eq 'claude') { $least = 64000 }
    return ,@($All | Where-Object { $_.context -ge $least })
}

# The start model the tool's own settings name now, when it is one of ours: a pick with /model is saved there.
# Read from the setup record's files, before ours comes out. Nothing when the tool keeps no such setting.
function Get-PickedModel([string]$Tool, $Record) {
    $files = @($Record.files | Where-Object { $_.kind -eq 'json' })
    if ($Tool -in 'pi','crush') {
        $name = 'settings.json'
        if ($Tool -eq 'crush') { $name = 'crush.json' }
        $files = @($files | Where-Object { [IO.Path]::GetFileName($_.path) -eq $name })
    }
    if ($Tool -notin 'claude','opencode','kilo','openclaw','pi','qwen','crush' -or !$files.Count) { return }
    $id = $null
    try {
        $text = Get-StagedText $files[0].path
        $root = Get-JsonTree $text $files[0].path
        if ($Tool -eq 'claude') { $id = Get-JsonString $text $root @('model') }
        elseif ($Tool -in 'opencode','kilo','openclaw') {
            $path = @('model')
            if ($Tool -eq 'openclaw') { $path = @('agents','defaults','model','primary') }
            $route = Get-JsonString $text $root $path
            if ($route -and $route.StartsWith('tensorfactory/')) { $id = $route.Substring(14) }
        } elseif ($Tool -eq 'pi') {
            if ((Get-JsonString $text $root @('defaultProvider')) -ceq 'tensorfactory') { $id = Get-JsonString $text $root @('defaultModel') }
        } elseif ($Tool -eq 'qwen') {
            $name = Get-JsonString $text $root @('model','name')
            $entry = $null
            if ($name) { $entry = Find-ArrayItem (Get-JsonChild (Get-JsonChild $root 'modelProviders') 'openai') $text 'id' $name }
            if ($entry -and (Get-JsonString $text $entry @('envKey')) -ceq 'TENSORFACTORY_API_KEY') { $id = $name }
        } elseif ((Get-JsonString $text $root @('models','large','provider')) -ceq 'tensorfactory') {
            $id = Get-JsonString $text $root @('models','large','model')
        }
    } catch { return }
    if ($id) { return $id -creplace '\[1m\]$', '' }
}

# Claude Code doesn't know these models' windows: [1m] after an id says 1M tokens.
function Get-ClaudeId($Entry) {
    if ($Entry.context -ge 1000000) { return "$($Entry.id)[1m]" }
    return $Entry.id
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
        'claude' { Use-Path $env:CLAUDE_CONFIG_DIR (Join-Path $userDir '.claude') }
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

# Claude Code's own command, from PATH, or nothing. Not its claude.ps1: that one needs a policy that allows scripts.
function Find-Claude {
    $names = @('claude')
    if ($onWindows) { $names = @('claude.exe','claude.cmd') }
    foreach ($entry in ([string]$env:PATH -split [IO.Path]::PathSeparator)) {
        $dir = $entry.Trim().Trim('"')
        foreach ($name in $names) { if ($dir -and [IO.File]::Exists("$dir/$name")) { return "$dir/$name" } }
    }
}

# Run `claude mcp <words>` and say whether it worked. The entry goes in through its input, because Windows PowerShell
# drops the quotes of JSON in an argument.
function Invoke-ClaudeMcp([string]$Claude, [string[]]$Words, [string]$Entry = '') {
    $ErrorActionPreference = 'Continue'   # a line on its error output is no error of ours
    $script:claudeSaid = @($Entry | & $Claude mcp @Words 2>&1) | Select-Object -Last 1
    return $LASTEXITCODE -eq 0
}

# Take our server out of Claude Code. One of that name with another address, or another way to sign in, is the user's,
# made after ours: it stays.
function Remove-ClaudeMcp {
    $path = Join-Path (Use-Path $env:CLAUDE_CONFIG_DIR $userDir) '.claude.json'
    $text = Get-Text (Get-FileBytes $path)
    if ($text) {
        try {
            $entry = Get-JsonChild (Get-JsonChild (Get-JsonTree $text $path) 'mcpServers') 'tensorfactory'
            $headers = Get-JsonChild $entry 'headers'
            $ours = !$entry -or ((Get-JsonString $text $entry @('url')) -ceq $mcpUrl -and !(Get-JsonChild $entry 'headersHelper') -and
                $headers -and (Get-JsonHash $text $headers) -eq (Get-JsonHash $claudeHeaders))
        } catch { $ours = $false }
        if (!$ours) { Say "The server named tensorfactory in Claude Code isn't ours any more, so it stays."; return }
    }
    $claude = Find-Claude
    if (!$claude) { Say "Claude Code isn't on this computer any more, so its settings still name our server."; return }
    if (Invoke-ClaudeMcp $claude @('remove','-s','user','tensorfactory')) { return }
    # It also refuses when there is no such server, and then nothing is left to do.
    if ($text -and $entry) { Fail "Claude Code didn't take our server out: $claudeSaid. Its record and the key stay, so you can try again." }
}

# The settings of the assistant (mcp-codex, mcp-cursor or mcp-vscode) have a server with our name.
function Test-McpName([string]$Tool, [string]$Text, [string]$Path) {
    if ($Tool -eq 'mcp-codex') { return Test-TomlName $Text 'mcp_servers' }
    $at = switch ($Tool) { 'mcp-cursor' { 'mcpServers','TensorFactory' } 'mcp-vscode' { 'servers','tensorfactory' } }
    return $at -and $Text.Trim() -and [bool](Get-JsonChild (Get-JsonChild (Get-JsonTree $Text $Path) $at[0]) $at[1])
}

# The text defines <table>.tensorfactory in one of TOML's ways, or the whole table on one line (mcp_servers = { ... }),
# which nothing can be added to. Codex doesn't start when we define it a second time.
function Test-TomlName([string]$Text, [string]$Table) {
    $at = ''
    foreach ($raw in $Text -split '\r?\n') {
        $line = $raw -replace '["'']tensorfactory\.[^"'']*["'']', 'other' -replace '[\s"'']', ''   # "tensorfactory.x" is another name
        if ($line -cmatch "^\[$Table\.tensorfactory[\].]") { return $true }
        if ($line -match '^\[') { $at = $line -replace '#.*', '' }
        elseif (!$at -and $line -cmatch "^$Table(=|\.tensorfactory[.=])") { return $true }
        elseif ($at -ceq "[$Table]" -and $line -cmatch '^tensorfactory[.=]') { return $true }
    }
    return $false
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

# $List: the models the tool's own list gets (Get-ToolModels), the start model first.
function Set-ToolConfig([string]$Tool, $Model, [string]$Key, $List) {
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
            $models = [Collections.Specialized.OrderedDictionary]::new([StringComparer]::Ordinal)
            # limit: the same rule as oc_filter in install.sh, left out when the list gives no size
            foreach ($entry in $List) {
                $models[$entry.id] = @{ name = $entry.name }
                if (!$entry.sized) { continue }
                $output = [int][Math]::Min(32000, [Math]::Max(8192, [Math]::Floor($entry.context * 0.15)))
                $models[$entry.id].limit = @{ context = $entry.context; output = $output }
            }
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
            $entries = @(foreach ($entry in $List) {
                [ordered]@{ name = $entry.id; display_name = "$($entry.name) (TensorFactory)"; max_tokens = $entry.context
                    capabilities = @{ tools = $true; images = $false; parallel_tool_calls = $false; prompt_cache_key = $false } }
            })
            Set-JsonField $doc @('language_models','openai_compatible','tensorfactory') @{ api_url = $baseUrl; available_models = $entries }
            if (!(Get-JsonChild (Get-JsonChild $doc.root 'agent') 'default_model')) {
                Set-JsonField $doc @('agent','default_model') @{ provider = 'tensorfactory'; model = $id }
            }
        }
        'goose' {
            $provider = @{ name = 'tensorfactory'; engine = 'openai'; display_name = 'TensorFactory'; api_key_env = $keyVar
                base_url = "$baseUrl/chat/completions"; models = @(foreach ($entry in $List) { [ordered]@{ name = $entry.id; context_limit = $entry.context } })
                supports_streaming = $true; requires_auth = $true }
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
            $entries = @(foreach ($entry in $List) { [ordered]@{ id = $entry.id; name = $entry.name; contextWindow = $entry.context } })
            Set-JsonField $doc @('providers','tensorfactory') @{ baseUrl = $baseUrl; api = 'openai-completions'; apiKey = $keyRef; models = $entries }
            $doc = Open-Json (Join-Path $dir 'settings.json')
            Set-JsonField $doc 'defaultProvider' 'tensorfactory'
            Set-JsonField $doc 'defaultModel' $id
        }
        { $_ -in 'codex','interpreter' } {
            $doc = New-ToolFile (Join-Path $dir 'config.toml') 'block'
            $root = ($doc.text -split '(?m)^\s*\[', 2)[0]
            if ($root -match '(?m)^\s*(model|model_provider|profile|harness|model_context_window)\s*=' -or (Test-TomlName $doc.text 'model_providers')) {
                Fail "$Tool already has model settings. Configure the provider manually."
            }
            $wire = 'responses'; $extra = "model_context_window = $ctx"
            if ($Tool -eq 'interpreter') { $wire = 'chat'; $extra = 'harness = ""' }
            Add-Block $doc "model_provider = `"tensorfactory`"`nmodel = `"$id`"`n$extra" 0
            Add-Block $doc "[model_providers.tensorfactory]`nname = `"TensorFactory`"`nbase_url = `"$baseUrl`"`nwire_api = `"$wire`"`nenv_key = `"$keyVar`""
        }
        'qwen' {
            $doc = Open-Json (Join-Path $dir 'settings.json')
            # Each goes in first, so the last one in goes first: the start model.
            for ($i = $List.Count - 1; $i -ge 0; $i--) {
                $entry = $List[$i]
                Set-JsonField $doc @('modelProviders','openai') @{
                    id = $entry.id; name = "$($entry.name) (TensorFactory)"; envKey = $keyVar; baseUrl = $baseUrl
                    generationConfig = @{ contextWindowSize = $entry.context }
                } 'id' -First
            }
            Set-JsonField $doc @('security','auth','selectedType') 'openai'
            Set-JsonField $doc @('model','name') $id
        }
        'crush' {
            $rc = Join-Path $dir 'crushrc'; $json = Join-Path $dir 'crush.json'
            if ((Test-StagedFile $json) -and !(Test-StagedFile $rc)) {
                $doc = Open-Json $json
                Set-JsonField $doc @('providers','tensorfactory') @{
                    name = 'TensorFactory'; type = 'openai-compat'; base_url = $baseUrl; api_key = '$TENSORFACTORY_API_KEY'
                    models = @(foreach ($entry in $List) { [ordered]@{ id = $entry.id; name = $entry.name; context_window = $entry.context; default_max_tokens = 8192 } })
                }
                foreach ($size in 'large','small') { Set-JsonField $doc @('models',$size) @{ provider = 'tensorfactory'; model = $id } }
            } else {
                $doc = New-ToolFile $rc 'block'
                if ($doc.text -match 'provider\s+add\s+tensorfactory') { Fail 'Crush already defines a TensorFactory provider.' }
                $lines = @("provider add tensorfactory --type completions --base-url `"$baseUrl`" --api-key `"`$TENSORFACTORY_API_KEY`"")
                foreach ($entry in $List) {
                    $lines += "model add tensorfactory/$($entry.id) --name `"$($entry.name)`" --context-window $($entry.context) --default-max-tokens 8192"
                }
                Add-Block $doc (($lines + "model large $route", "model small $route") -join "`n")
            }
        }
        'omp' {
            $doc = Open-Yaml (Select-File (Join-Path $dir 'models') 'yml' 'yaml')
            $body = "  tensorfactory:`n    baseUrl: $baseUrl`n    api: openai-completions`n    apiKey: $keyVar`n    models:"
            foreach ($entry in $List) {
                $body += "`n      - id: `"$($entry.id)`"`n        name: `"$($entry.name)`"`n        contextWindow: $($entry.context)"
                $body += "`n        maxTokens: 8192`n        compat:`n          maxTokensField: max_tokens"
            }
            Add-YamlChild $doc 'providers' 'tensorfactory' $body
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
                baseUrl = $baseUrl; apiKey = $keyRef; api = 'openai-completions'
                models = @(foreach ($entry in $List) { [ordered]@{ id = $entry.id; name = "$($entry.name) (TensorFactory)"; contextWindow = $entry.context; maxTokens = 8192 } })
            }
            Set-JsonField $doc @('agents','defaults','model','primary') $route
        }
        'droid' {
            # One entry a model with more than 16,384 tokens. A window leaves room for the answer, and a model whose
            # window is under Droid's 250,000-token compaction default gets a limit of its own at 80% of it, unless
            # the user set one.
            if ($ctx -le 16384) { Fail 'Droid needs more than 16,384 tokens of context. Pick another model with --model.' }
            $doc = Open-Json (Join-Path $dir 'settings.json')
            $ownLimit = Get-JsonChild $doc.root 'compactionTokenLimit'
            $perModel = Get-JsonChild $doc.root 'compactionTokenLimitPerModel'
            foreach ($entry in $List) {
                $limit = $entry.context - 8192
                Set-JsonField $doc 'customModels' @{
                    model = $entry.id; displayName = "$($entry.name) (TensorFactory)"; baseUrl = $baseUrl; apiKey = $keyRef
                    provider = 'generic-chat-completion-api'; maxOutputTokens = 8192; maxContextLimit = $limit
                } 'model'
                if ($limit -lt 250000 -and !$ownLimit -and !(Get-JsonChild $perModel $entry.id)) {
                    Set-JsonField $doc @('compactionTokenLimitPerModel', $entry.id) ([long][Math]::Floor($limit * 4 / 5))
                }
            }
        }
        'claude' {
            # The user's settings.json sends Claude Code to our Messages API. It reads the key through cmd
            # (apiKeyHelper), its /model list holds our models instead of Claude's, whose ids answer 404 here, and
            # each alias it calls by itself (opus, haiku for background work, the auto-mode check) is the start
            # model. The empty variables beat ones the environment sets or the file had: another key ranks above
            # the helper and must not be sent to us, nor may a header with a gateway's secret, a cloud provider's
            # switch would win over the URL, and ANTHROPIC_MODEL over the start model. A gateway
            # the user had before comes back on uninstall. One number tells it the window of every model without
            # [1m], so that is the smallest of them. Under 64,000 tokens its own instructions leave no room.
            if ($ctx -lt 64000) { Fail "Claude Code needs a model with at least 64,000 tokens of context; $id has $ctx. Pick another with --model <id>." }
            if ($keyFile -match '[%!"\x00-\x1f]') { Fail "Claude Code reads the key with cmd, which would change the path $keyFile. Use a profile path without % ! or quotes." }
            $doc = Open-Json (Join-Path $dir 'settings.json')
            $start = Get-ClaudeId $List[0]
            $window = 1000000
            foreach ($entry in $List) { if ($entry.context -lt $window) { $window = $entry.context } }
            # A new key goes in first in its object, so these are written last to first.
            Set-JsonField $doc 'model' $start
            Set-JsonField $doc 'modelPicker' ([ordered]@{ replaceBuiltInOptions = $true
                options = @(foreach ($entry in $List) { [ordered]@{ model = Get-ClaudeId $entry; label = $entry.name; description = $entry.id } }) })
            Set-JsonField $doc 'apiKeyHelper' ('type "' + $keyFile + '"')
            $values = [ordered]@{ ANTHROPIC_BASE_URL = ($baseUrl -creplace '/v1/?$', ''); ANTHROPIC_API_KEY = ''; ANTHROPIC_AUTH_TOKEN = ''
                ANTHROPIC_CUSTOM_HEADERS = ''; ANTHROPIC_MODEL = ''
                CLAUDE_CODE_USE_BEDROCK = ''; CLAUDE_CODE_USE_VERTEX = ''; CLAUDE_CODE_USE_FOUNDRY = ''
                CLAUDE_CODE_USE_ANTHROPIC_AWS = ''; CLAUDE_CODE_USE_ANTHROPIC_GOOGLE_CLOUD = ''; CLAUDE_CODE_USE_MANTLE = ''
                ANTHROPIC_DEFAULT_OPUS_MODEL = $start; ANTHROPIC_DEFAULT_SONNET_MODEL = $start; ANTHROPIC_DEFAULT_HAIKU_MODEL = $start
                ANTHROPIC_DEFAULT_FABLE_MODEL = $start; CLAUDE_CODE_AUTO_MODE_MODEL = $start; CLAUDE_CODE_MAX_CONTEXT_TOKENS = [string]$window }
            foreach ($name in @($values.Keys)[($values.Count - 1)..0]) { Set-JsonField $doc @('env', $name) $values[$name] }
        }
        # The assistants of `mcp`. Claude Code's entry goes in by its own command (Invoke-Mcp); this file marks that.
        'mcp-claude' { Set-OwnedFile (Join-Path $stateDir 'connected') 'claude' }
        'mcp-codex' {
            $doc = New-ToolFile (Join-Path (Get-ToolDir 'codex') 'config.toml') 'block'
            if (Test-McpName $Tool $doc.text) { Fail "$($doc.file.path) already has a server named tensorfactory, or all its servers on one line, so I won't touch it." }
            Add-Block $doc "[mcp_servers.tensorfactory]`nurl = `"$mcpUrl`"`nbearer_token_env_var = `"$keyVar`""
        }
        'mcp-cursor' {
            $doc = Open-Json (Join-Path $userDir '.cursor/mcp.json')
            if (Test-McpName $Tool $doc.text $doc.file.path) { Fail "$($doc.file.path) already has a server named tensorfactory, so I won't touch it." }
            Set-JsonField $doc @('mcpServers','TensorFactory') ([ordered]@{
                url = $mcpUrl; headers = @{ Authorization = 'Bearer ${env:TENSORFACTORY_API_KEY}' } })
        }
        'mcp-vscode' {
            $doc = Open-Json (Join-Path $roaming 'Code/User/mcp.json')
            if (Test-McpName $Tool $doc.text $doc.file.path) { Fail "$($doc.file.path) already has a server named tensorfactory, so I won't touch it." }
            Set-JsonField $doc @('servers','tensorfactory') ([ordered]@{
                type = 'http'; url = $mcpUrl; headers = @{ Authorization = 'Bearer ${env:TENSORFACTORY_API_KEY}' } })
        }
    }
}
