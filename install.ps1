# TensorFactory Windows installer. Keep this entry point and windows/*.ps1 together.
# No param block: powershell.exe and pwsh -File must forward the CLI's literal argv.
$argv = @($args)
$ErrorActionPreference = 'Stop'
$packageDir = $PSScriptRoot   # update compares it with npm's global folder
$cmd = $env:TF_CMD
if (!$cmd) { $cmd = '.\install.ps1' }
$yes = $false
$tty = $null
$newLogin = $null
$committed = $false
$again = $false        # a setup from before is being set up again; nothing is written until the end
$restoreFailed = $false
$exitCode = 0

function Say([string]$Text) { [Console]::Out.WriteLine($Text) }
function Fail([string]$Message) { throw "tf:$Message" }
function Usage-Error([string]$Message) { $script:exitCode = 2; Fail $Message }

function Show-Help {
    Say @"
Set up TensorFactory in your coding tools, check the service, time a model, or take it all out again.

  $cmd                          open the menu (needs a terminal)
  $cmd setup                    pick the tools to set up
  $cmd <tool>... [--model <id>] set up these tools
  $cmd --yes                    set up every tool found here without asking
  $cmd <tool> --uninstall       undo setup for one tool
  $cmd uninstall                take TensorFactory out of every tool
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
    if (!$options.Count) { return }
    for ($i = 0; $i -lt $options.Count; $i++) {
        $tick = if ($chosen[$options[$i]]) { 'x' } else { ' ' }
        Say "  $($i+1)) [$tick] $($tools[$options[$i]])"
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
            if (!$Names.Count) { Fail "No new tools found. Name one: $cmd <tool>" }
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
        if ($null -eq $got -or $got.Count -eq 1) { Say "$($tools[$name]) set up with $($starts[$name]). Undo: $cmd $name --uninstall" }
        else { Say "$($tools[$name]) set up with $($got.Count) models, starts with $($starts[$name]). Undo: $cmd $name --uninstall" }
    }
    if ($pending -contains 'claude') {
        Say 'Claude Code now uses TensorFactory and your credit, not your Claude plan or Anthropic key. Pick a model with /model.'
        Say "Claude Code reads your key from $keyFile each time."
    }
    if ($pending -contains 'droid') { Say 'Pick one in Droid under Custom Models in /model.' }
    if ($pending -contains 'hermes') { Say "Switch Hermes to any other model with /model custom:<id>. $cmd models lists the ids." }
    if (@($pending | Where-Object { $_ -notin 'opencode','kilo','cline','aider','hermes','claude' }).Count) {
        Say 'Start these clients with TENSORFACTORY_API_KEY set. In PowerShell, load the saved key before opening them:'
        Say ('  $env:TENSORFACTORY_API_KEY = [IO.File]::ReadAllText(''' + $keyFile.Replace("'", "''") + ''').Trim()')
        if ($pending -contains 'omp') { Say 'Check the variable is nonempty before running omp. An unset key can be treated as literal text.' }
        if ($pending -contains 'openclaw') { Say 'A separate OpenClaw Gateway needs this variable in its own environment.' }
    }
    if ($Guided) {
        try { Invoke-Check $model.id $key } catch { Say "The test call failed. Run: $cmd doctor" }
    }
}

function Invoke-Uninstall([string[]]$Names, [switch]$All, [switch]$Pick) {
    if ($Pick) {
        if (!$records.Count) { Say 'Nothing to take out.'; return }
        $Names = @(Select-Tools -Removing)
        if (!$Names.Count) { Say 'Nothing picked.'; return }
    } elseif (!$Names.Count) { $Names = @($records.Keys) }
    $selected = @($Names | Where-Object { $records.ContainsKey($_) })
    $hasKey = [IO.File]::Exists($keyFile)
    if (!$selected.Count -and !($All -and ($hasKey -or [IO.File]::Exists($ownerFile) -or [IO.File]::Exists($keyInfo)))) {
        Say 'Nothing to remove.'; return
    }
    if ($All) { Say 'Remove TensorFactory completely. This includes the saved key and setup records.' }
    if ($selected.Count) { Say "Restore settings for: $($selected -join ', ')" }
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
    Finish-Changes
    if ($revoke) { Invoke-Revoke $revoke }
    elseif ($drop -and $hasKey) { Say 'Deleted the saved key. It may still be active. Revoke it at https://tensorfactory.ai/settings/keys.' }
    foreach ($name in $selected) { Say "Took TensorFactory out of $name." }
    if ($All) {
        Say 'Removed TensorFactory setup. Other files were left alone.'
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

function Invoke-Installer {
    $command = ''; $names = @(); $id = ''; $undo = $false
    $commands = @('setup','status','models','doctor','speedtest','feedback','login','remove','uninstall','update')
    for ($i = 0; $i -lt $argv.Count; $i++) {
        $arg = $argv[$i]
        if ($arg -in '--help','-h') { Show-Help; return }
        elseif ($arg -in '-y','--yes') { $script:yes = $true }
        elseif ($arg -eq '--uninstall') { $undo = $true }
        elseif ($arg -eq '--model' -or $arg.StartsWith('--model=')) {
            if ($arg -eq '--model') { $i++; $id = $argv[$i] } else { $id = $arg.Substring(8) }
            if (!$id -or $id -cnotmatch '\A[A-Za-z0-9][A-Za-z0-9._:/@%+=~-]*\z') { Usage-Error '--model needs a valid model id.' }
        } elseif ($arg -in $commands) {
            if ($command) { Usage-Error 'One command at a time, please.' }
            $command = $arg.ToLowerInvariant()
        } elseif ($tools.Contains($arg)) {
            if ($arg -notin $names) { $names += $arg.ToLowerInvariant() }
        } else { Usage-Error 'Unknown command, tool or option (try --help).' }
    }
    if ($undo) {
        if ($command -and $command -ne 'uninstall') { Usage-Error 'Use --uninstall with tool names, not another command.' }
        $command = 'uninstall'
    }
    if ($names.Count -and $command -notin '','setup','uninstall') { Usage-Error "$command takes no tool names." }
    if ($id -and $command -notin '','setup','speedtest') { Usage-Error "$command takes no model id." }
    if (!$command -and !$names.Count -and !$yes -and !(Can-Ask)) { Show-Help; $script:exitCode = 2; return }
    # Avoid searching PSModulePath for built-ins on a cold Windows PowerShell
    # host. Help and argument errors above need none of these modules.
    if ($PSVersionTable.PSEdition -eq 'Desktop' -and $PSVersionTable.PSVersion.Major -eq 5 -and $PSVersionTable.PSVersion.Minor -eq 1) {
        $modules = "$PSHOME\Modules"
        Import-Module "$modules\Microsoft.PowerShell.Management\Microsoft.PowerShell.Management.psd1" -Scope Local -Cmdlet Join-Path,Start-Process
        Import-Module "$modules\Microsoft.PowerShell.Utility\Microsoft.PowerShell.Utility.psd1" -Scope Local -Cmdlet ConvertFrom-Json,ConvertTo-Json,Read-Host,Select-Object,Sort-Object,Start-Sleep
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
        $rows = @('Set up TensorFactory in my tools','Service and model status','Speed test a model','Check and repair my setup','Take TensorFactory out of some tools','Remove TensorFactory completely','Send feedback')
        if ($env:TF_WRAPPER -in 'npm','pypi') { $rows += "Check for updates (you have $env:TF_VERSION)" }
        $pick = Choose 'TensorFactory: What would you like to do?' $rows
        $command = @('setup','models','speedtest','doctor','uninstall','remove','feedback','update')[$pick-1]
        if ($command -eq 'models') { Show-Models; return }
        if ($command -eq 'update') { Invoke-Update; return }
    }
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
}
exit $exitCode
