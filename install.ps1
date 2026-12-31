# TensorFactory Windows installer. Keep this entry point and windows/*.ps1 together.
# No param block: powershell.exe and pwsh -File must forward the CLI's literal argv.
$argv = @($args)
$ErrorActionPreference = 'Stop'
$packageDir = $PSScriptRoot   # update compares it with npm's global folder
$cmd = $env:TF_CMD
if (!$cmd) { $cmd = '.\install.ps1' }
$yes = $false
$tty = $null
$lock = $null
$newLogin = $null
$committed = $false
$again = $false        # a setup from before is being set up again; nothing is written until the end
$restoreFailed = $false
$copyNotes = @()       # said once the copies are on the disk
$exitCode = 0

function Say([string]$Text) { [Console]::Out.WriteLine($Text) }
function Fail([string]$Message) { throw "tf:$Message" }
function Usage-Error([string]$Message) { $script:exitCode = 2; Fail $Message }

function Show-Help {
    Say @"
Set up TensorFactory in your coding tools, check the service, time a model, or take it all out again.

  $cmd                          open the menu (needs a terminal)
  $cmd setup                    pick the tools to set up
  $cmd setup <tool>...          set up these tools (--model <id>: the model to start with)
  $cmd setup --yes              set up every tool found here without asking
  $cmd uninstall <tool>...      undo setup for these tools
  $cmd uninstall                take TensorFactory out of every tool
  $cmd mcp <assistant>...       connect an assistant to our MCP server (claude, codex, cursor, vscode; --uninstall undoes it)
  $cmd remove                   remove setups, records and the saved key
  $cmd status                   show the saved key location and tool status
  $cmd models                   see service status, model prices and context sizes
  $cmd speedtest [--model <id>] time streamed replies and tokens per second
  $cmd doctor                   check the setup and offer to repair it
  $cmd login                    sign in with your browser and save a new key
  $cmd feedback                 prepare a feedback draft without sending it
  $cmd update                   look for a new version and install it

Tools: $($tools.Keys -join ' ')
Set TENSORFACTORY_API_KEY or sign in. The saved key is private to your account.
mcp always connects to $mcpUrl, whatever TENSORFACTORY_BASE_URL says.
Use --yes for unattended removal. Exit status: 0 success, 1 failure, 2 bad usage.
"@
}

function Can-Ask {
    if ($yes) { return $false }
    if ($env:TF_TTY_IN) { return [IO.File]::Exists($env:TF_TTY_IN) }
    return [Environment]::UserInteractive -and ![Console]::IsInputRedirected
}

function Ask([string]$Prompt) {
    if (!(Can-Ask)) { Fail 'This command needs a terminal.' }
    # In a paste with more lines after `login`, the next line is not the answer to its question
    if ($command -eq 'login' -and !$env:TF_TTY_IN) { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } }
    if ($env:TF_TTY_OUT) { [IO.File]::AppendAllText($env:TF_TTY_OUT, $Prompt, $utf8) }
    else { [Console]::Out.Write($Prompt) }
    if ($env:TF_TTY_IN) {
        if (!$script:tty) { $script:tty = [IO.StreamReader]::new($env:TF_TTY_IN, $utf8, $true) }
        $answer = $script:tty.ReadLine()
    } else { $answer = [Console]::ReadLine() }
    # Compare Esc ordinally: culture-aware PowerShell equality can treat it
    # as an empty string, which is a valid answer accepting the default.
    if ($null -eq $answer -or $answer.Equals([string][char]27)) { Fail 'Stopped.' }
    return $answer.Trim()
}

# Before anything is read that this run will change: a second run would read what the first has half written, so it
# waits, 10 s at most. Windows gives the lock on when a run ends, however it ends.
function Enter-Lock {
    $lock = [Threading.Mutex]::new($false, 'tensorfactory-' + (Get-Digest $utf8.GetBytes($tfDir.ToLowerInvariant())))
    try {
        if (!$lock.WaitOne(0)) {
            Say 'Another TensorFactory setup is running. Waiting for it.'
            if (!$lock.WaitOne(10000)) { $lock.Dispose(); Fail 'Another TensorFactory setup is running. Wait until it is done, then run this again.' }
        }
    } catch [Threading.AbandonedMutexException] { }   # the run that held it was killed: it is ours now
    $script:lock = $lock
}

function Choose([string]$Title, [string[]]$Choices) {
    Say $Title
    for ($i = 0; $i -lt $Choices.Count; $i++) { Say "  $($i+1)) $($Choices[$i])" }
    $answer = Ask 'Number (Enter for 1, q to stop): '
    if (!$answer) { return 1 }
    if ($answer -eq 'q') { Fail 'Stopped.' }
    if ($answer -notmatch '^\d+$' -or [int]$answer -lt 1 -or [int]$answer -gt $Choices.Count) { Usage-Error 'Pick a number from the menu.' }
    return [int]$answer
}

function Select-Tools([switch]$Removing) {
    $options = @(); $chosen = @{}
    if ($Removing) {
        Say 'Take TensorFactory out of which tools?'
        $options = @($tools.Keys | Where-Object { $records.ContainsKey($_) })
    } else {
        Say 'Which tools should use TensorFactory?'
        $others = @()
        foreach ($name in $tools.Keys) {
            if ($records.ContainsKey($name)) { continue }
            if (Test-Tool $name) { $options += $name; $chosen[$name] = $true } else { $others += $name }
        }
        $options += $others
    }
    Select-Names $options $chosen $tools
}

function Select-Names([string[]]$options, $chosen, $labels) {
    if (!$options.Count) { return }
    for ($i = 0; $i -lt $options.Count; $i++) {
        $tick = if ($chosen[$options[$i]]) { 'x' } else { ' ' }
        Say "  $($i+1)) [$tick] $($labels[$options[$i]])"
    }
    $answer = Ask 'Numbers to tick or untick (e.g. 1 3), all, or Enter to continue: '
    if ($answer -eq 'all') { return $options }
    if ($answer) {
        foreach ($number in ($answer -split '[,\s]+')) {
            if ($number -notmatch '^\d+$' -or [int]$number -lt 1 -or [int]$number -gt $options.Count) { Usage-Error 'Pick tool numbers from the list.' }
            $name = $options[[int]$number-1]
            $chosen[$name] = !$chosen[$name]
        }
    }
    foreach ($name in $options) { if ($chosen[$name]) { $name } }
}

function Read-HiddenKey {
    if ($env:TF_TTY_IN) { return Ask 'Paste your TensorFactory API key (hidden): ' }
    $secure = Read-Host 'Paste your TensorFactory API key (hidden)' -AsSecureString
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr).Trim() }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr); $secure.Dispose() }
}

function Save-Key([string]$Key) {
    Assert-Key $Key
    $file = Get-Edit $keyFile
    $same = $Key -ceq (Get-Text $file.Before).Trim()
    if ($same -and !$newLogin) { $file.Harden = $true; return }
    if (!$file.Before -or $newLogin) { Set-Text $ownerFile '1' }
    if ([IO.File]::Exists($keyInfo)) { Say 'Your old sign-in key may still be active. Check https://tensorfactory.ai/settings/keys.' }
    Set-Text $keyFile $Key
    if ($newLogin) {
        Set-Text $keyInfo (ConvertTo-JsonText @{ source = 'login'; digest = Get-Digest $file.After; endpoint = $baseUrl })
    } else { (Get-Edit $keyInfo).After = $null }
}

function Get-InstallerKey {
    $key = $env:TENSORFACTORY_API_KEY
    if (!$key) { $key = (Get-Text (Get-Edit $keyFile).Before).Trim() }
    if (!$key) {
        if (!(Can-Ask)) { Fail "No API key. Set TENSORFACTORY_API_KEY or run $cmd login." }
        if ((Choose 'How do you want to sign in?' @('Sign in with your browser','Paste an API key')) -eq 1) {
            $key = Request-Login
        } else { $key = Read-HiddenKey }
    }
    Save-Key $key
    return $key
}

# A key supplied by the user can predate all our records. Only return its
# original permissions when uninstalling the last tool with that exact key.
function Get-ReusedKeyAccess {
    $saved = Get-Edit $keyFile
    if ($null -eq $saved.Before -or (Test-StagedFile $ownerFile)) { return }
    $digest = Get-Digest $saved.Before
    foreach ($installed in $records.Values) {
        if ($installed.keyAccess.digest -ceq $digest) { return $installed.keyAccess }
    }
    if ($saved.Harden) { return @{ digest = $digest; access = $saved.BeforeAccess } }
}

function Finish-Changes {
    Complete-Edits
    $script:committed = $true
    foreach ($note in $copyNotes) { Say $note }
}

function Show-Status {
    Say "TensorFactory  $baseUrl"
    if ([IO.File]::Exists($keyFile)) {
        $source = if ([IO.File]::Exists($keyInfo)) { ' (from a browser sign-in)' } else { '' }
        Say "  Key: $keyFile$source"
    } else { Say '  Key: none saved' }
    Say '  Tools:'
    foreach ($name in $tools.Keys) {
        $installed = $records[$name]
        if ($installed -and $null -ne $installed.models) { $status = "set up with $($installed.models) models on $($installed.date), starts with $($installed.model)" }
        elseif ($installed) { $status = "set up with $($installed.model) on $($installed.date)" }
        elseif (Test-Tool $name) { $status = 'found, not set up' }
        else { $status = 'not found' }
        Say "    $($tools[$name]): $status"
    }
    foreach ($name in $records.Keys) { if (!$tools.Contains($name)) { Say "    $(Get-Label $name): connected on $($records[$name].date)" } }
    if (!$records.Count) { Say "Set it up with: $cmd setup" }
}

function Invoke-Doctor {
    Say 'Checking TensorFactory'
    $saved = Get-Edit $keyFile
    $key = (Get-Text $saved.Before).Trim()
    if (!$key) { Fail "No key saved. Fix: $cmd login" }
    Assert-Key $key
    $saved.Harden = $true
    $reusedKey = Get-ReusedKeyAccess
    $list = @(Get-ModelList $key)
    Say "$baseUrl answers."
    $probe = $null; $problems = 0
    foreach ($name in $tools.Keys) {
        $installed = $records[$name]
        if (!$installed) { continue }
        $missing = $false
        foreach ($file in $installed.files) {
            $digest = Get-Digest (Get-FileBytes $file.path)
            if ($digest -eq 'absent') { Say "$($file.path) is missing."; $missing = $true }
            elseif ($digest -ne $file.after) { Say "Edited since setup: $($file.path)" }
        }
        $id = $installed.model
        if (!@($list | Where-Object { $_.id -ceq $id -and $_.available -and $_.chat }).Count) {
            Say "$id is no longer listed."; $missing = $true
        }
        if ($missing) {
            if ($yes -or ((Can-Ask) -and (Ask "Repair $($tools[$name]) with the suggested model? [y/N] ") -in 'y','yes')) {
                $model = Select-ChatModel $list
                $script:again = $true
                Remove-Tool $name -Again
                Install-Tool $name $model $key @(Get-AllModels $list $model)
                $id = $model.id
            } else { $problems++; continue }
        }
        if (!$probe) { $probe = $id }
        Say "$($tools[$name]): $id"
    }
    if ($problems) { Fail "$problems setup(s) need attention. To repair them, run: $cmd doctor --yes" }
    if ($probe) { Invoke-Check $probe $key }
    Finish-Changes
    Say 'Key file: readable only by you.'
    Say 'All good.'
}

function Invoke-Setup([string[]]$Names, [string]$Id, [switch]$Guided) {
    if (!$Names.Count) {
        if ($yes) {
            $Names = @($tools.Keys | Where-Object { !$records.ContainsKey($_) -and (Test-Tool $_) })
            if (!$Names.Count) { Fail "No new tools found. Name one: $cmd setup <tool>" }
            Say "Found: $($Names -join ' ')"
        } else {
            if (!(Can-Ask)) { Fail "setup needs a terminal. Name the tools or add --yes." }
            $Names = @(Select-Tools)
        }
    }
    $pending = @($Names)
    if (!$pending.Count) { Say 'Nothing to change.'; return }
    # Nothing is written before the end, so a run that fails leaves a setup from before as it was.
    if (@($pending | Where-Object { $records.ContainsKey($_) }).Count) { $script:again = $true }
    $key = Get-InstallerKey
    $reusedKey = Get-ReusedKeyAccess
    # Only a tool that holds one model needs the question. The others get them all.
    $ones = @($pending | Where-Object { $_ -in $oneModel })
    $list = @()
    if ($Id) {
        # Explicit model ids also work against private catalogs and offline.
        $model = @{ id = $Id; context = 32768 }
        $catalogUri = [Uri]"$baseUrl/models"
        if (!$catalogUri.IsFile -or [IO.File]::Exists($catalogUri.LocalPath)) {
            # Never turn an authentication failure into a successful setup.
            $list = @(Get-ModelList $key)
            foreach ($entry in $list) {
                if ($entry.id -ceq $Id) { $model = $entry; break }
            }
            # A mistyped id would be written into the settings, and every call would then fail.
            if ($model -is [hashtable]) { Fail "I don't know the model '$Id'. See the models with: $cmd models" }
        }
    } else {
        $list = @(Get-ModelList $key)
        $prompt = (@($ones | ForEach-Object { $tools[$_] }) -join ', ') + ': which model?'
        $model = Select-ChatModel $list -Interactive:($Guided -and $ones.Count) -Prompt $prompt
    }
    $all = @(Get-AllModels $list $model)
    if ($Guided) {
        if ($ones.Count -eq $pending.Count -or $all.Count -eq 1) { $with = "with $($model.id)" }
        elseif ($ones.Count) { $with = "with $($model.id), and every model in the rest" }
        else { $with = "with all $($all.Count) models" }
        $names = @($pending | ForEach-Object { $tools[$_] }) -join ', '
        if ((Ask "Set up $names ${with}? [Y/n] ") -notin '','y','yes') { Say 'Stopped.'; return }
    }
    $starts = @{}; $lists = @{}
    foreach ($name in $pending) {
        $use = $model; $uses = $all
        $installed = $records[$name]
        if ($installed) {
            # Set up before: ours comes out and goes in again, so the same command brings models added since, or
            # another --model. Without one it keeps the model picked in the tool, else the one of the last setup,
            # while that is still listed.
            if (!$Id) {
                foreach ($was in @((Get-PickedModel $name $installed), $installed.model)) {
                    $had = @($list | Where-Object { $_.id -ceq $was -and $_.available -and $_.chat })
                    if (!$was -or !$had.Count) { continue }
                    if ($had[0].id -cne $model.id) { $use = $had[0]; $uses = @(Get-AllModels $list $use) }
                    break
                }
            }
            Remove-Tool $name -Again
        }
        Install-Tool $name $use $key $uses
        $starts[$name] = $use.id; $lists[$name] = Get-ToolModels $name $uses
    }
    Finish-Changes
    foreach ($name in $pending) {
        $got = $lists[$name]
        if ($null -eq $got -or $got.Count -eq 1) { Say "$($tools[$name]) set up with $($starts[$name]). Undo: $cmd uninstall $name" }
        else { Say "$($tools[$name]) set up with $($got.Count) models, starts with $($starts[$name]). Undo: $cmd uninstall $name" }
    }
    if ($pending -contains 'claude') {
        Say 'Claude Code now uses TensorFactory and your credit, not your Claude plan or Anthropic key. Pick a model with /model.'
        Say "Claude Code reads your key from $keyFile each time."
    }
    if ($pending -contains 'droid') { Say 'Pick one in Droid under Custom Models in /model.' }
    if ($pending -contains 'hermes') { Say "Switch Hermes to any other model with /model custom:<id>. $cmd models lists the ids." }
    if (@($pending | Where-Object { $_ -notin 'opencode','kilo','cline','aider','hermes','claude' }).Count) {
        Show-KeyLine
        if ($pending -contains 'omp') { Say 'Check the variable is nonempty before running omp. An unset key can be treated as literal text.' }
        if ($pending -contains 'openclaw') { Say 'A separate OpenClaw Gateway needs this variable in its own environment.' }
    }
    if ($Guided) {
        try { Invoke-Check $model.id $key } catch { Say "The test call failed. Run: $cmd doctor" }
    }
}

function Show-KeyLine {
    Say 'Start these clients with TENSORFACTORY_API_KEY set. In PowerShell, load the saved key before opening them:'
    Say ('  $env:TENSORFACTORY_API_KEY = [IO.File]::ReadAllText(''' + $keyFile.Replace("'", "''") + ''').Trim()')
}

# mcp: give an assistant our tools through our MCP server. Its own model stays: changing that is what setup does.
# All in one go, like setup. Only Claude Code's entry is outside it, because Claude Code writes that itself.
function Invoke-Mcp([string[]]$Names, [switch]$Undo) {
    if ($Undo) {
        if (!$Names.Count) { $Names = @($assistants.Keys | Where-Object { $records.ContainsKey("mcp-$_") }) }
        if (!$Names.Count) { Say 'No assistant is connected by this script. Nothing to do.'; return }
        Invoke-Uninstall @($Names | ForEach-Object { "mcp-$_" })
        return
    }
    if (!$Names.Count) {
        if (!(Can-Ask)) { Fail "mcp needs a terminal. Name the assistant instead: $cmd mcp claude, codex, cursor or vscode." }
        $chosen = @{}
        foreach ($name in $assistants.Keys) {
            $found = switch ($name) {
                'claude' { [bool](Find-Claude) }
                'codex' { Test-Tool 'codex' }
                'cursor' { [IO.Directory]::Exists((Join-Path $userDir '.cursor')) }
                'vscode' { [IO.Directory]::Exists((Join-Path $roaming 'Code/User')) }
            }
            $chosen[$name] = $found -and !$records.ContainsKey("mcp-$name")
        }
        Say 'Which assistants should get the TensorFactory tools?'
        $Names = @(Select-Names @($assistants.Keys) $chosen $assistants)
        if (!$Names.Count) { Say 'Nothing picked.'; return }
    }
    $claude = $null
    if ($Names -contains 'claude') {
        $claude = Find-Claude
        if (!$claude) { Fail "Claude Code isn't on this computer (no claude command). Install it first." }
    }
    [void](Get-InstallerKey)
    $reusedKey = Get-ReusedKeyAccess
    $had = $records.ContainsKey('mcp-claude')
    foreach ($name in $Names) {
        if ($records.ContainsKey("mcp-$name")) { $script:again = $true; Remove-Tool "mcp-$name" -Again }
        Install-Tool "mcp-$name" @{ id = ''; context = 0 } '' @()
    }
    if ($claude) {
        if ($had) {
            $script:again = $false   # from here a failure can leave Claude Code without the entry it had
            Remove-ClaudeMcp
        }
        # Any other server of that name is the user's: Claude Code refuses to add a second one.
        $entry = '{"type":"http","url":"' + $mcpUrl + '","headers":' + $claudeHeaders + '}'
        if (!(Invoke-ClaudeMcp $claude @('add-json','-s','user','tensorfactory','-') $entry)) { Fail "claude mcp add-json failed: $claudeSaid" }
    }
    try { Finish-Changes } catch {
        $why = $_
        if ($claude) { try { Remove-ClaudeMcp } catch { Say "$_".Replace('tf:', '') } }
        throw $why
    }
    $next = @{ claude = 'To check it: claude mcp list'; codex = 'To check it, start codex and type /mcp'
        cursor = 'Restart Cursor to use it'; vscode = 'To check it, run "MCP: List Servers" in VS Code' }
    foreach ($name in $Names) {
        Say "$($assistants[$name]) is connected to TensorFactory. $($next[$name])"
        Say "Undo: $cmd mcp --uninstall $name"
    }
    Show-KeyLine
}

function Invoke-Uninstall([string[]]$Names, [switch]$All, [switch]$Pick) {
    if ($Pick) {
        if (!$records.Count) { Say 'Nothing to take out.'; return }
        $Names = @(Select-Tools -Removing)
        if (!$Names.Count) { Say 'Nothing picked.'; return }
    } elseif (!$Names.Count) { $Names = @($records.Keys | Where-Object { $All -or $tools.Contains($_) }) }
    $selected = @($Names | Where-Object { $records.ContainsKey($_) })
    $hasKey = [IO.File]::Exists($keyFile)
    if (!$selected.Count -and !($All -and ($hasKey -or [IO.File]::Exists($ownerFile) -or [IO.File]::Exists($keyInfo)))) {
        Say 'Nothing to remove.'; return
    }
    if ($All) { Say 'Remove TensorFactory completely. This includes the saved key and setup records.' }
    $labels = @($selected | ForEach-Object { if ($tools.Contains($_)) { $_ } else { Get-Label $_ } })
    if ($selected.Count) { Say "Restore settings for: $($labels -join ', ')" }
    if (!$yes) {
        if (!(Can-Ask) -or $env:TF_TTY_IN) { Fail 'Add --yes to confirm unattended removal.' }
        if ((Ask 'Continue? [y/N] ') -notin 'y','yes') { Say 'Kept everything.'; return }
    }
    foreach ($name in $selected) { Remove-Tool $name }
    $drop = $All -or ($selected.Count -eq $records.Count -and [IO.File]::Exists($ownerFile))
    $revoke = $null
    if ($drop) {
        $file = Get-Edit $keyFile
        $info = Get-Edit $keyInfo
        if ($info.Before) {
            $meta = ConvertFrom-Json -InputObject (Get-Text $info.Before)
            if ($meta.source -eq 'login' -and $meta.endpoint -ceq $baseUrl -and $meta.digest -ceq (Get-Digest $file.Before)) {
                $revoke = Get-Text $file.Before
            }
        }
        $file.After = $null; $info.After = $null
        (Get-Edit $ownerFile).After = $null
        $cleanupDirs[$tfDir] = $true
    } elseif ($selected.Count -eq $records.Count -and $hasKey) {
        $reusedKey = Get-ReusedKeyAccess
        if ($reusedKey) {
            $file = Get-Edit $keyFile
            $file.Private = $false
            $file.AfterAccess = $reusedKey.access
        }
    }
    if ($selected -contains 'mcp-claude') { Remove-ClaudeMcp }   # before the records go: when it fails, all stays for another try
    Finish-Changes
    if ($revoke) { Invoke-Revoke $revoke }
    elseif ($drop -and $hasKey) { Say 'Deleted the saved key. It may still be active. Revoke it at https://tensorfactory.ai/settings/keys.' }
    foreach ($name in $labels) { Say "Took TensorFactory out of $name." }
    if ($All) {
        Say 'Removed TensorFactory setup. Other files were left alone.'
        if ($copyNotes) { Say "The copies named above stay. Delete them when you don't need them." }
        if ($env:TF_WRAPPER -eq 'npm') { Say 'To remove the command too: npm uninstall -g tensorfactory' }
        if ($env:TF_WRAPPER -eq 'pypi') { Say 'To remove the command too: uv tool uninstall tensorfactory, pipx uninstall tensorfactory or pip uninstall tensorfactory' }
    }
}

function Show-Feedback {
    if (!(Can-Ask)) { Fail 'feedback needs a terminal. Write to support@tensorfactory.ai instead.' }
    $kinds = @('Problem','Idea','Feedback')
    $kind = $kinds[(Choose 'What would you like to tell us?' $kinds)-1]
    $message = Ask 'Your message, without keys or personal data: '
    if (!$message) { Say 'Nothing written.'; return }
    foreach ($secret in $env:TENSORFACTORY_API_KEY, (Get-Text (Get-FileBytes $keyFile)).Trim()) {
        if ($secret) { $message = $message.Replace($secret, '[redacted]') }
    }
    Say 'Draft only. Nothing was sent. Copy this to support@tensorfactory.ai or https://github.com/deepvariance/tensorfactory-integrations/issues/new:'
    Say "${kind}: $message"
    Say "TensorFactory $env:TF_VERSION on Windows. Tools: $($records.Keys -join ', ')."
}

# The menu's way to tf sandbox, for the npm and Python commands only: the same copy that opened the menu runs it.
function Invoke-Sandbox([string[]]$Words) {
    # By its path. python -m would look for the package in the user's current folder first.
    $runtime = if ($env:TF_WRAPPER -eq 'npm') { $env:TF_NODE } else { $env:TF_PYTHON }
    & $runtime $env:TF_BIN sandbox @Words
    $script:exitCode = $LASTEXITCODE
}

function Read-Sandbox([string]$Name) {
    $answer = @(Invoke-Sandbox $Name,'--json') -join "`n" | ConvertFrom-Json
    if ($exitCode) { Fail $answer.error.message }
    return $answer
}

# Starts the size whose price it said, also when the default is changed on the page meanwhile.
function Start-Sandbox {
    # The Python package can't open a terminal on Windows. Its command says what can, and starts nothing.
    if ($env:TF_WRAPPER -eq 'pypi' -and $onWindows) { Invoke-Sandbox 'run'; return }
    $mine = Read-Sandbox 'settings'
    $usd = $mine.price_per_hour_usd
    if (!$mine.size -or "$usd" -notmatch '^\d+(\.\d+)?$') { Fail "TensorFactory didn't say what a sandbox costs, so nothing was started." }
    Say "A new sandbox of size $($mine.size) costs `$$usd an hour while it runs, and nothing while it is stopped."
    Say 'Model calls are charged as usual. Choose its size and what it opens at'
    Say 'https://tensorfactory.ai/settings/sandbox-configuration'
    if ((Ask 'Start it? [Y/n] ') -notin '','y','yes') { Say 'Nothing started.'; return }
    Invoke-Sandbox 'run','--size',$mine.size
}

function Show-Sandboxes {
    $boxes = @((Read-Sandbox 'list').sandboxes)
    if (!$boxes.Count) { Say 'You have no sandboxes.'; return }
    $rows = @($boxes | ForEach-Object {
        $label = if ($_.name) { $_.name } else { $_.id }
        $cost = if ($_.price_per_hour_usd) { ", `$$($_.price_per_hour_usd) an hour" }
        if ($_.status -eq 'running') { "$label (running$cost)" }
        elseif ($_.status -eq 'stopped') { "$label (stopped, costs nothing)" }
        else { "$label ($($_.status))" }
    })
    $box = $boxes[(Choose 'Which sandbox?' $rows)-1]
    $label = if ($box.name) { $box.name } else { $box.id }
    $todo = [ordered]@{}
    if ($box.status -eq 'running') { $todo.open = 'Open it (OpenCode in your terminal)'; $todo.stop = 'Stop it (it costs nothing while stopped)' }
    $cost = if ($box.price_per_hour_usd) { ", `$$($box.price_per_hour_usd) an hour" }
    if ($box.status -eq 'stopped') { $todo.open = "Open it (starts it again$cost)" }
    $todo.delete = 'Delete it (its files are deleted too)'
    $pick = @($todo.Keys)[(Choose $label @($todo.Values))-1]
    # The commands get its id: a name can hold spaces.
    if ($pick -eq 'open') { Invoke-Sandbox 'run','--in',$box.id }
    elseif ($pick -eq 'stop') {
        Say "Stopping $label. This can take a minute."
        Invoke-Sandbox 'stop',$box.id
        if (!$exitCode) { Say 'Its files stay until it is deleted, which can be 7 days after it was made.' }
    }
    elseif ((Ask "Delete $label and its files? [y/N] ") -in 'y','yes') { Invoke-Sandbox 'rm',$box.id }
    else { Say 'Kept it.' }
}

# The command or tool spelled most like a word (one letter off, two in a longer word), or nothing.
function Get-Closest([string]$Word, [string[]]$Names) {
    $best = 99; $near = ''
    foreach ($name in $Names) {
        $row = @(0..$Word.Length)
        for ($i = 1; $i -le $name.Length; $i++) {
            $last = $row; $row = @($i)
            for ($j = 1; $j -le $Word.Length; $j++) {
                $swap = $last[$j-1] + [int]($name[$i-1] -ne $Word[$j-1])
                $row += [Math]::Min([Math]::Min($last[$j], $row[$j-1]) + 1, $swap)
            }
        }
        if ($row[$Word.Length] -lt $best) { $best = $row[$Word.Length]; $near = $name }
    }
    $most = if ($Word.Length -gt 4) { 2 } else { 1 }
    if ($best -le $most) { return $near }
}

function Stop-UnknownCommand([string]$Word) {
    $label = 'Did you mean'
    if ($Word -in 'auth','signin','sign-in') { $label = 'Sign in'; $near = 'login' }
    elseif ($Word -in 'install','add') { $near = 'setup' }
    elseif ($Word -eq 'upgrade') { $near = 'update' }
    else {
        $all = @($commands) + @($tools.Keys)
        if ($env:TF_WRAPPER) { $all += 'sandbox' }
        $near = Get-Closest $Word.ToLowerInvariant() $all
        if ($near -and $tools.Contains($near)) { $near = "setup $near" }
    }
    if (!$near) { $label = 'See them all'; $near = '--help' }
    Usage-Error "$Word is not a command.`n`n  $label   $cmd $near"
}

function Invoke-Installer {
    $command = ''; $names = @(); $id = ''; $undo = $false
    $commands = @('setup','status','models','doctor','speedtest','feedback','login','remove','uninstall','update','mcp')
    for ($i = 0; $i -lt $argv.Count; $i++) {
        $arg = $argv[$i]
        if ($arg -in '--help','-h') { Show-Help; return }
        elseif ($arg -in '-y','--yes') { $script:yes = $true }
        elseif ($arg -eq '--uninstall') { $undo = $true }
        elseif ($arg -eq '--model' -or $arg.StartsWith('--model=')) {
            if ($arg -eq '--model') { $i++; $id = $argv[$i] } else { $id = $arg.Substring(8) }
            if (!$id -or $id -cnotmatch '\A[A-Za-z0-9][A-Za-z0-9._:/@%+=~-]*\z') { Usage-Error '--model needs a valid model id.' }
        } elseif ($command -eq 'mcp' -and !$arg.StartsWith('-')) {
            $name = $arg.ToLowerInvariant()
            if ($name -eq 'claude-code') { $name = 'claude' }
            if (!$assistants.Contains($name)) { Usage-Error "I don't know the assistant '$arg'. Pick one of: $($assistants.Keys -join ' ')" }
            if ($name -notin $names) { $names += $name }
        } elseif ($arg -in $commands) {
            if ($command) { Usage-Error 'One command at a time, please.' }
            $command = $arg.ToLowerInvariant()
            if ($command -eq 'mcp' -and $names.Count) { Usage-Error "Name the assistant after mcp: $cmd mcp $($assistants.Keys -join ', ')" }
        } elseif ($tools.Contains($arg)) {
            if ($arg -notin $names) { $names += $arg.ToLowerInvariant() }
        } elseif ($arg.StartsWith('-')) {
            Usage-Error "Unknown option $arg (try --help)."
        } elseif (!$command -and !$names.Count) {
            Stop-UnknownCommand $arg
        } elseif ($command -in '','setup','uninstall') {
            Usage-Error "I don't know the tool '$arg'. Pick one of: $($tools.Keys -join ' ')"
        } else { Usage-Error "$command takes no other words (got '$arg')." }
    }
    if ($undo -and $command -ne 'mcp') {
        if ($command -and $command -ne 'uninstall') { Usage-Error 'Use --uninstall with tool names, not another command.' }
        $command = 'uninstall'
    }
    if ($names.Count -and $command -notin '','setup','uninstall','mcp') { Usage-Error "$command takes no tool names." }
    if ($id -and $command -notin '','setup','speedtest') { Usage-Error "$command takes no model id." }
    if (!$command -and !$names.Count -and !$yes -and !(Can-Ask)) { Show-Help; $script:exitCode = 2; return }
    # Avoid searching PSModulePath for built-ins on a cold Windows PowerShell
    # host. Help and argument errors above need none of these modules.
    if ($PSVersionTable.PSEdition -eq 'Desktop' -and $PSVersionTable.PSVersion.Major -eq 5 -and $PSVersionTable.PSVersion.Minor -eq 1) {
        $modules = "$PSHOME\Modules"
        Import-Module "$modules\Microsoft.PowerShell.Management\Microsoft.PowerShell.Management.psd1" -Scope Local -Cmdlet Join-Path,Start-Process
        Import-Module "$modules\Microsoft.PowerShell.Utility\Microsoft.PowerShell.Utility.psd1" -Scope Local -Cmdlet ConvertFrom-Json,ConvertTo-Json,Out-String,Read-Host,Select-Object,Sort-Object,Start-Sleep
        Import-Module "$modules\Microsoft.PowerShell.Security\Microsoft.PowerShell.Security.psd1" -Scope Local -Cmdlet Get-Acl,Set-Acl
    }
    if ($command -eq 'update') { Invoke-Update; return }   # needs no key and no records
    # Login cancellation may need to revoke the key after this function unwinds.
    $script:baseUrl = Get-ServiceUrl
    if ($command -eq 'models') { Show-Models; return }
    if (!$env:USERPROFILE) { Fail 'Set USERPROFILE to the current Windows profile.' }
    $userDir = [IO.Path]::GetFullPath($env:USERPROFILE)
    $configDir = Use-Path $env:XDG_CONFIG_HOME (Join-Path $userDir '.config')
    $roaming = Use-Path $env:APPDATA (Join-Path $userDir 'AppData/Roaming')
    $localData = Use-Path $env:LOCALAPPDATA (Join-Path $userDir 'AppData/Local')
    $tfDir = Join-Path $configDir 'tensorfactory'
    $installDir = Join-Path $tfDir 'installs'
    $keyFile = Join-Path $tfDir 'api_key'
    $keyInfo = Join-Path $tfDir 'key-info'
    $ownerFile = Join-Path $tfDir '.key-made-by-installer'
    $fromMenu = !$command -and !$names.Count -and !$yes
    if ($fromMenu) {
        $wrapped = $env:TF_WRAPPER -in 'npm','pypi'
        $rows = @('Set up TensorFactory in my tools'); $does = @('setup')
        if ($wrapped) {
            $rows += 'Start a sandbox (for a coding agent, billed while it runs)','My sandboxes (open, stop or delete one)'
            $does += 'sandbox','sandboxes'
        }
        $rows += 'Service and model status','Speed test a model','Check and repair my setup','Take TensorFactory out of some tools','Remove TensorFactory completely','Send feedback'
        $does += 'models','speedtest','doctor','uninstall','remove','feedback','update'
        if ($wrapped) { $rows += "Check for updates (you have $env:TF_VERSION)" }
        $command = $does[(Choose 'TensorFactory: What would you like to do?' $rows)-1]
        if ($command -eq 'sandbox') { Start-Sandbox; return }
        if ($command -eq 'sandboxes') { Show-Sandboxes; return }
        if ($command -eq 'models') { Show-Models; return }
        if ($command -eq 'update') { Invoke-Update; return }
    }
    if ($command -notin 'status','feedback') { Enter-Lock }
    Read-Records
    switch ($command) {
        'status' { Show-Status }
        'doctor' { Invoke-Doctor }
        'feedback' { Show-Feedback }
        'speedtest' { Invoke-SpeedTest $id (Get-InstallerKey); Finish-Changes }
        'login' {
            if (!(Can-Ask)) { Fail 'login needs a terminal. Set TENSORFACTORY_API_KEY instead.' }
            if ([IO.File]::Exists($keyFile) -and (Ask 'Replace your saved key? [y/N] ') -notin 'y','yes') { Say 'Kept your saved key.'; return }
            Save-Key (Request-Login)
            Finish-Changes
            Say "Signed in. Saved a private key to $keyFile."
        }
        'mcp' { Invoke-Mcp $names -Undo:$undo }
        'remove' { Invoke-Uninstall -All }
        'uninstall' { Invoke-Uninstall $names -Pick:$fromMenu }
        default { Invoke-Setup $names $id -Guided:(!$yes -and !$names.Count) }
    }
}

try {
    . "$PSScriptRoot/windows/state.ps1"
    . "$PSScriptRoot/windows/json.ps1"
    . "$PSScriptRoot/windows/tools.ps1"
    . "$PSScriptRoot/windows/service.ps1"
    Invoke-Installer
} catch {
    if (!$exitCode) { $exitCode = 1 }
    $message = $_.Exception.Message
    if ($message.StartsWith('tf:')) { $message = $message.Substring(3) }
    else {
        # Parsing and WebException text can include a complete config or key.
        $where = [IO.Path]::GetFileName($_.InvocationInfo.ScriptName)
        $message = "Could not finish the operation ($where line $($_.InvocationInfo.ScriptLineNumber), $($_.Exception.GetType().Name)). Check the settings and file permissions."
    }
    [Console]::Error.WriteLine("tensorfactory: $message")
    if ($again -and !$committed -and !$restoreFailed) { [Console]::Error.WriteLine('Your setup from before is unchanged.') }
} finally {
    if ($tty) { $tty.Dispose() }
    if ($newLogin -and !$committed) { Invoke-Revoke $newLogin }
    if ($lock) { $lock.ReleaseMutex(); $lock.Dispose() }
}
exit $exitCode
