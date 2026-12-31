# The journal records only file identities, hashes and owned locations. Original bytes
# (which can include credentials) live in separate private backups. Never run a tool
# or evaluate its settings to learn what to undo.
$utf8 = [Text.UTF8Encoding]::new($false, $true)
$edits = [ordered]@{}
$cleanupDirs = @{}
$records = @{}
$onWindows = [Environment]::OSVersion.Platform -eq 'Win32NT'

function Get-Digest([byte[]]$Bytes) {
    if ($null -eq $Bytes) { return 'absent' }
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

function ConvertTo-JsonText($Value) {
    ConvertTo-Json -InputObject (ConvertTo-Ordered $Value) -Depth 40 -Compress
}

# A hashtable's order changes from one process to the next. Sort its keys, so the same setup run twice writes
# the same bytes. Ordered dictionaries keep their order.
function ConvertTo-Ordered($Value) {
    if ($Value -is [Collections.IDictionary]) {
        $keys = @($Value.Keys)
        if ($Value -isnot [Collections.Specialized.OrderedDictionary]) { [Array]::Sort($keys, [StringComparer]::Ordinal) }
        $out = [Collections.Specialized.OrderedDictionary]::new([StringComparer]::Ordinal)
        foreach ($key in $keys) { $out[$key] = ConvertTo-Ordered $Value[$key] }
        return $out
    }
    if ($Value -is [array]) {
        $items = [Collections.Generic.List[object]]::new()
        foreach ($item in $Value) { $items.Add((ConvertTo-Ordered $item)) }
        return ,$items.ToArray()
    }
    return $Value
}

function Assert-PlainPath([string]$Path) {
    if (![IO.Path]::IsPathRooted($Path)) { Fail 'Use absolute configuration paths.' }
    for ($p = $Path; $p; $p = [IO.Path]::GetDirectoryName($p)) {
        if (![IO.File]::Exists($p) -and ![IO.Directory]::Exists($p)) { continue }
        if (([IO.File]::GetAttributes($p) -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            Fail "Refusing a linked configuration path: $p"
        }
        if (($p -eq $Path) -eq [IO.Directory]::Exists($p)) { Fail "Expected a regular file at $Path." }
    }
}

function Get-FileBytes([string]$Path) {
    Assert-PlainPath $Path
    if ([IO.File]::Exists($Path)) { return ,([IO.File]::ReadAllBytes($Path)) }
}

function Get-Text([byte[]]$Bytes) {
    if ($null -eq $Bytes) { return '' }
    return $utf8.GetString($Bytes).TrimStart([char]0xfeff)
}

# During repair the staged removal is the input to setup. Probing an
# alternative name or an untouched default must not register a write.
function Test-StagedFile([string]$Path) {
    $path = [IO.Path]::GetFullPath($Path)
    if ($edits.Contains($path)) { return $null -ne $edits[$path].After }
    return [IO.File]::Exists($path)
}

function Get-StagedText([string]$Path) {
    $path = [IO.Path]::GetFullPath($Path)
    if ($edits.Contains($path)) { return Get-Text $edits[$path].After }
    return Get-Text (Get-FileBytes $path)
}

# SDDL includes the owner, protection flag and inherited ACEs. Do not
# serialize an ACL object or try to rebuild it from the visible allow rules.
$accessSections = [Security.AccessControl.AccessControlSections]'Owner,Access'
function Get-FileAccess([string]$Path) {
    if (!$onWindows) { return [int][IO.File]::GetUnixFileMode($Path) }
    return (Get-Acl -LiteralPath $Path -ErrorAction Stop).GetSecurityDescriptorSddlForm($accessSections)
}

function Restore-FileAccess([string]$Path, $Access) {
    if (!$onWindows) {
        [IO.File]::SetUnixFileMode($Path, [IO.UnixFileMode]$Access)
        return
    }
    $acl = [Security.AccessControl.FileSecurity]::new()
    $acl.SetSecurityDescriptorSddlForm($Access, $accessSections)
    Set-Acl -LiteralPath $Path -AclObject $acl -ErrorAction Stop
}

# Keep the original snapshot through successive edits (notably doctor repair).
function Get-Edit([string]$Path) {
    $Path = [IO.Path]::GetFullPath($Path)
    if (!$edits.Contains($Path)) {
        $original = Get-FileBytes $Path
        $access = if ($null -ne $original) { Get-FileAccess $Path }
        $edits[$Path] = @{
            Path = $Path; Before = $original; After = $original; Private = $true
            BeforeAccess = $access; AfterAccess = $access; Harden = $false
        }
    }
    return $edits[$Path]
}

function Set-Text([string]$Path, [string]$Text) {
    (Get-Edit $Path).After = $utf8.GetBytes($Text)
}

function Protect-File([string]$Path) {
    if (!$onWindows) {
        # Portable pwsh smoke tests use a disposable POSIX profile.
        [IO.File]::SetUnixFileMode($Path, [IO.UnixFileMode]384)
        return
    }
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
    $acl = [Security.AccessControl.FileSecurity]::new()
    $acl.SetAccessRuleProtection($true, $false)
    $acl.SetOwner($sid)
    $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid, 'FullControl', 'Allow'))
    Set-Acl -LiteralPath $Path -AclObject $acl -ErrorAction Stop
}

# A sibling temp file is private before its first byte is written. Never
# relax its permissions while it contains unpublished or rollback bytes.
function Write-PrivateFile([string]$Path, [byte[]]$Bytes) {
    Assert-PlainPath $Path
    if ($null -eq $Bytes) { [IO.File]::Delete($Path); return }
    $parent = [IO.Path]::GetDirectoryName($Path)
    for ($p = $parent; $p -and ![IO.Directory]::Exists($p); $p = [IO.Path]::GetDirectoryName($p)) {
        $cleanupDirs[$p] = $true
    }
    [void][IO.Directory]::CreateDirectory($parent)
    $temp = [IO.Path]::Combine($parent, [IO.Path]::GetRandomFileName())
    [IO.File]::Open($temp, 'CreateNew', 'Write', 'None').Dispose()
    try {
        Protect-File $temp
        $stream = [IO.File]::Open($temp, 'Truncate', 'Write', 'None')
        try { $stream.Write($Bytes, 0, $Bytes.Length); $stream.Flush($true) }
        finally { $stream.Dispose() }
        if ([IO.File]::Exists($Path)) {
            [IO.File]::Replace($temp, $Path, [System.Management.Automation.Language.NullString]::Value)
        } else { [IO.File]::Move($temp, $Path) }
    } finally { [IO.File]::Delete($temp) }
}

function Complete-Edits {
    $done = [Collections.Stack]::new()
    try {
        foreach ($edit in $edits.Values) {
            $before = Get-Digest $edit.Before
            $replace = $before -ne (Get-Digest $edit.After)
            $restoreAccess = !$edit.Private -and $null -ne $edit.AfterAccess -and $null -ne $edit.After
            if (!$replace -and !$edit.Harden -and !($restoreAccess -and $edit.BeforeAccess -cne $edit.AfterAccess)) { continue }
            if ((Get-Digest (Get-FileBytes $edit.Path)) -ne $before -or
                ($null -ne $edit.Before -and (Get-FileAccess $edit.Path) -cne $edit.BeforeAccess)) {
                Fail "Settings changed during setup: $($edit.Path). Try again."
            }
            # Windows ReplaceFile keeps the old destination DACL. Register
            # this edit *before* changing it, even if replacement later fails.
            $done.Push($edit)
            if (($edit.Private -or $edit.HadCredential) -and $null -ne $edit.Before -and
                $null -ne $edit.After -and ($onWindows -or !$replace)) {
                $edit.AccessTouched = $true
                Protect-File $edit.Path
            }
            if ($replace) {
                Write-PrivateFile $edit.Path $edit.After
                $edit.Replaced = $true
            }
            if ($restoreAccess) {
                $edit.AccessTouched = $true
                Restore-FileAccess $edit.Path $edit.AfterAccess
            }
        }
    } catch {
        $failed = $_
        $rollbackFailed = $false
        foreach ($edit in $done) {
            try {
                if ($edit.Replaced) {
                    # Undo may already have restored a broader original ACL.
                    # Re-protect the destination before putting a key back.
                    if ($onWindows -and $null -ne $edit.Before -and [IO.File]::Exists($edit.Path)) {
                        Protect-File $edit.Path
                    }
                    Write-PrivateFile $edit.Path $edit.Before
                }
                # Restore the old descriptor only after its own bytes are
                # back. A failed rollback must leave the file private.
                if (($edit.Replaced -or $edit.AccessTouched) -and $null -ne $edit.BeforeAccess) {
                    Restore-FileAccess $edit.Path $edit.BeforeAccess
                }
            } catch { $rollbackFailed = $true; [Console]::Error.WriteLine("Could not restore $($edit.Path). Keep the backups.") }
        }
        if ($rollbackFailed) { $script:restoreFailed = $true; Fail 'Rollback could not finish. Check the files above before retrying.' }
        throw $failed
    } finally {
        foreach ($dir in ($cleanupDirs.Keys | Sort-Object Length -Descending)) {
            if ([IO.Directory]::Exists($dir) -and [IO.Directory]::GetFileSystemEntries($dir).Length -eq 0) {
                try { [IO.Directory]::Delete($dir, $false) } catch [IO.IOException] { } # Another process can add a file here.
            }
        }
    }
}

function Read-Records {
    foreach ($tool in @($tools.Keys) + @($assistants.Keys | ForEach-Object { "mcp-$_" })) {
        $dir = Join-Path $installDir $tool
        $path = Join-Path $dir 'manifest.json'
        if (![IO.Directory]::Exists($dir)) { continue }
        $broken = "$tool has a missing or incomplete setup manifest. Restore $path and its backups before retrying."
        $raw = Get-FileBytes $path
        $expected = Get-Text (Get-FileBytes (Join-Path $dir 'manifest.sha256'))
        if (!$raw -or (Get-Digest $raw) -ne $expected) { Fail $broken }
        try { $record = ConvertFrom-Json -InputObject (Get-Text $raw) }
        catch { Fail $broken }
        if ($record.version -ne 1 -or $record.tool -ne $tool -or (!$record.model -and $tools.Contains($tool)) -or !$record.files) { Fail $broken }
        $n = 0
        foreach ($file in $record.files) {
            $n++
            if (!$file.path -or !$file.before -or !$file.after -or !$file.kind) { Fail $broken }
            if ($file.before -ne 'absent') {
                $backup = Join-Path $dir "backup/$n"
                if ((Get-Digest (Get-FileBytes $backup)) -ne $file.before) { Fail "Missing or changed backup: $backup. Restore it before retrying." }
            }
        }
        $records[$tool] = $record
    }
}

function New-ToolFile([string]$Path, [string]$Kind) {
    $edit = Get-Edit $Path
    $bytes = $edit.After
    $edit.Private = ($Tool -in 'cline','hermes','aider') -and ([IO.Path]::GetFileName($Path) -in 'providers.json','secrets.json','.env','aider.env')
    $edit.Harden = $edit.Private
    $file = [ordered]@{ path = $edit.Path; kind = $Kind; private = $edit.Private; before = Get-Digest $bytes; after = ''; parts = @() }
    $record.files += $file
    if ($null -ne $bytes) {
        # On doctor repair this is the staged original descriptor, not the
        # hardened descriptor currently on disk.
        $file.access = $edit.AfterAccess
        $backup = Join-Path $stateDir "backup/$($record.files.Count)"
        (Get-Edit $backup).After = $bytes
    }
    for ($p = [IO.Path]::GetDirectoryName($edit.Path); $p -and ![IO.Directory]::Exists($p); $p = [IO.Path]::GetDirectoryName($p)) {
        if ($record.dirs -notcontains $p) { $record.dirs += $p }
    }
    return @{ file = $file; edit = $edit; text = Get-Text $bytes }
}

function Set-ToolFile($Doc, [string]$Text) {
    $Doc.edit.After = $utf8.GetBytes($Text)
    $Doc.file.after = Get-Digest $Doc.edit.After
}

function Set-OwnedFile([string]$Path, [string]$Text) {
    $doc = New-ToolFile $Path 'own'
    # Only spaces or line breaks count as empty.
    if ($doc.text.Trim().Length) { Fail "A file already exists at $Path. Back it up and move it before setup." }
    Set-ToolFile $doc $Text
}

# Insert only complete lines; on removal insist that *each* marked block is
# unchanged. A conflicting edit stops the full transaction before any writes.
function Add-Block($Doc, [string]$Body, [int]$Offset = -1, [string]$Prefix = '#') {
    $text = $Doc.text
    if ($Offset -lt 0) { $Offset = $text.Length }
    $nl = "`r`n"
    if ($text.Contains("`n") -and !$text.Contains("`r`n")) { $nl = "`n" }
    $id = $Doc.file.parts.Count + 1
    # Codex's config can hold a setup's blocks and the MCP server's.
    $whose = if ($Tool -like 'mcp-*') { 'mcp: tensorfactory' } else { 'tensorfactory' }
    $begin = "$Prefix >>> $whose $id"
    $end = "$Prefix <<< $whose $id"
    if ($text.Contains($begin) -or $text.Contains($end)) { Fail "An existing TensorFactory block is in $($Doc.file.path)." }
    $block = $begin + $nl + ($Body.TrimEnd() -replace '\r?\n', $nl) + $nl + $end + $nl
    $hash = Get-Digest ($utf8.GetBytes($block))
    $Doc.file.parts += @{ begin = $begin; end = $end; hash = $hash }
    if ($Offset -gt 0 -and $text[$Offset-1] -ne "`n") { $block = $nl + $block }
    $Doc.text = $text.Insert($Offset, $block)
    Set-ToolFile $Doc $Doc.text
}

# Lines Get-TomlRest can read wrong: a text or list of several lines, our model or table spelled another way.
$tomlUnsure = '(?m)"""|''''''|=[ \t]*\[(.*,)?[ \t]*(#.*)?\r?$|^[ \t]+model[ \t]*=|^[ \t]*["'']model["''][ \t]*=|' +
    ('^[ \t]*\[([ \t]+{0}|["'']{0}|{0}([ \t]|\.[ \t]|\.["'']tensorfactory["'']|\.tensorfactory[ \t]))' -f '(model_providers|mcp_servers)')
function Remove-Blocks($File, [string]$Text) {
    $rest = $Text
    $inside = ''
    $whole = $false
    $script:cutBlock = $false
    foreach ($part in $File.parts) {
        $pattern = '(?ms)^' + [regex]::Escape($part.begin) + '\r?\n.*?^' + [regex]::Escape($part.end) + '(?:\r?\n|$)'
        $blocks = [regex]::Matches($rest, $pattern)
        if ($blocks.Count -ne 1) { $whole = $true; break }
        $inside += $blocks[0].Value
        if ((Get-Digest ($utf8.GetBytes($blocks[0].Value))) -ne $part.hash) { $script:cutBlock = $true }
        $rest = $rest.Remove($blocks[0].Index, $blocks[0].Length)
    }
    # A table of ours outside our marks: Codex saves a tool the user always allows in one.
    $table = @{ codex = 'model_providers'; interpreter = 'model_providers'; 'mcp-codex' = 'mcp_servers' }[$Tool]
    if ($table -and $rest -cmatch ('(?m)^\s*\[\s*["'']?' + $table + '["'']?\s*\.\s*(tensorfactory|"tensorfactory"|''tensorfactory'')\s*[\].]')) { $whole = $true }
    if ($whole) { $script:cutBlock = $true; $inside = $Text }
    if (!$cutBlock) { return $rest }
    # When the rest still names our provider, we didn't find all of ours.
    if ($table -and $inside -cnotmatch $tomlUnsure) {
        $rest = Get-TomlRest $Text $File.parts $whole
        if ($Tool -eq 'mcp-codex' -or $rest -cnotmatch '(?m)^[^#\r\n]*model_provider["'']?[ \t]*=[ \t]*["'']tensorfactory["'']') { return $rest }
    }
    Fail "The TensorFactory block in $($File.path) isn't intact. Move edits outside the block and restore its original lines."
}

# Codex and its fork Open Interpreter write into our blocks (a folder the user trusts, a pick in /model, an MCP server) and
# take our marks out with a table beside them, as `codex mcp remove` does. This gives the text without our marks, keys and
# tables, and with all the rest, wherever it is; with $All it looks for ours in the whole text. The model is ours only
# while our provider is there: one the user switched to stays, with its model. The MCP server is ours only with our
# address and our key variable. The text is read twice, as the order of the lines is free. As toml_rest in install.sh.
function Get-TomlRest([string]$Text, $Parts, [bool]$All) {
    $mcp = $Tool -like 'mcp-*'
    $header = if ($mcp) { '^\s*\[mcp_servers\.tensorfactory[\].]' } else { '^\s*\[model_providers\.tensorfactory[\].]' }
    # The root key setup adds for this tool besides the provider and the model.
    $own = if ($Tool -eq 'interpreter') { '^harness\s*=\s*""' } else { '^model_context_window\s*=' }
    $begins = @($Parts | ForEach-Object { $_.begin })
    $ends = @($Parts | ForEach-Object { $_.end })
    $lines = [regex]::Split($Text, '(?<=\n)')   # each with its line end
    $nl = if ($Text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $table = $false; $named = $false; $used = $false; $address = $false; $keyed = $false
    foreach ($raw in $lines) {
        $line = $raw.TrimEnd()
        if ($line -match '^\s*\[') { $table = $true; $named = $line -cmatch $header }
        elseif (!$table) { if ($line -cmatch '^model_provider\s*=\s*["'']tensorfactory["'']') { $used = $true } }
        elseif ($named -and $line -cmatch ('^\s*url\s*=\s*["'']' + [regex]::Escape($mcpUrl) + '["'']')) { $address = $true }
        elseif ($named -and $line -cmatch '^\s*bearer_token_env_var\s*=\s*["'']TENSORFACTORY_API_KEY["'']') { $keyed = $true }
    }
    $mine = !$mcp -or ($address -and $keyed)
    $rest = [Text.StringBuilder]::new()   # New-Object makes Windows PowerShell 5.1 search every module for it
    $open = $false; $table = $false; $named = $false; $cut = $false; $loose = $true
    foreach ($raw in $lines) {
        if (!$raw) { continue }
        $line = $raw.TrimEnd()
        if ($begins -ccontains $line) { $open = $true; $cut = $true; continue }
        if ($ends -ccontains $line) { $open = $false; $cut = $true; continue }
        $head = $line -match '^\s*\['
        if ($head) { $table = $true; $named = $line -cmatch $header }
        if ($All -or $open) {
            $ours = if ($table) { $named -and $mine -and $line -notmatch '^\s*#' }
                elseif ($mcp) { $false }
                elseif ($line -cmatch '^(model_provider|model)\s*=') { $used }
                else { ($line -cmatch $own -and (!$All -or $used)) -or (!$line -and (!$All -or !$rest.Length)) }
            if ($ours) { $cut = $true; continue }
            if ($head -and $cut -and $rest.Length -and !$loose) { [void]$rest.Append($nl) }
        }
        [void]$rest.Append($raw)
        $cut = $false; $loose = $line -match '^\s*(#|$)'
    }
    return $rest.ToString()
}

# $All: the models a tool's own list can get (Get-AllModels). The record counts those the tool got.
function Install-Tool([string]$Tool, $Model, [string]$Key, $All) {
    $stateDir = Join-Path $installDir $Tool
    $record = [ordered]@{ version = 1; tool = $Tool; model = $Model.id; date = [DateTime]::UtcNow.ToString('yyyy-MM-dd'); files = @(); dirs = @() }
    if ($reusedKey) { $record.keyAccess = $reusedKey }
    # Set up again (or repaired): the folders the first setup made are still ours to remove when empty.
    if ($records[$Tool]) { $record.dirs = @($records[$Tool].dirs | Where-Object { $_ }) }
    $list = Get-ToolModels $Tool $All
    if ($null -ne $list -and $list.Count -ne 1) { $record.models = $list.Count }
    Set-ToolConfig $Tool $Model $Key $list
    if (!$record.files) { Fail "No settings written for $Tool." }
    $manifest = ConvertTo-JsonText $record
    Set-Text (Join-Path $stateDir 'manifest.json') $manifest
    Set-Text (Join-Path $stateDir 'manifest.sha256') (Get-Digest ($utf8.GetBytes($manifest)))
}

# Complete-Edits writes in the order of $edits. A copy goes first: when the process is killed, it is there already.
function Save-Copy([string]$Path, [byte[]]$Bytes) {
    $copy = Get-Edit $Path
    $copy.After = $Bytes
    $edits.Remove($copy.Path)
    $edits.Insert(0, $copy.Path, $copy)
}

# -Again: the tool is set up again right away (a second run or a repair). That setup backs up the file with the
# user's edits, so the older copy, which can hold a token, isn't kept in a tensorfactory-backup folder.
function Remove-Tool([string]$Tool, [switch]$Again) {
    $record = $records[$Tool]
    if (!$record) { return }
    $dir = Join-Path $installDir $Tool
    $archive = Join-Path $configDir ('tensorfactory-backup.' + [guid]::NewGuid().ToString('N'))
    $n = 0
    foreach ($file in $record.files) {
        $n++
        $old = $null
        if ($file.before -ne 'absent') {
            $backup = Get-Edit (Join-Path $dir "backup/$n")
            $old = $backup.Before
            if ((Get-Digest $old) -ne $file.before) { Fail "Changed backup for $Tool. Restore it and try again." }
            $backup.After = $null
        }
        $edit = Get-Edit $file.path
        $edit.HadCredential = $file.private
        $edit.Private = $file.private -and $null -eq $file.access
        if ($null -ne $file.access) { $edit.AfterAccess = $file.access }
        $current = Get-Digest $edit.After
        if ($current -eq 'absent' -or $current -eq $file.after -or $current -eq $file.before) {
            $edit.After = $old
            continue
        }
        if ($null -ne $old -and !$Again) {
            $copy = Join-Path $archive "$Tool/$n"
            Save-Copy $copy $old
            $script:copyNotes += "Settings changed since setup. Keeping the original $($file.path) at $copy."
        }
        $text = Get-Text $edit.After
        switch ($file.kind) {
            'json' { $text = Undo-Json $file $text (Get-Text $old) }
            'block' {
                $text = Remove-Blocks $file $text
                if ($cutBlock) {
                    # Somebody wrote into our block: what goes with our lines can be theirs, so the file is kept as it is now.
                    $copy = Join-Path $archive ([IO.Path]::GetFileName($file.path))
                    Save-Copy $copy $edit.After
                    $script:copyNotes += "$($file.path) was changed after setup. Keeping a copy of the file as it was at $copy." +
                        $(if ($Again -and $Tool -eq 'mcp-codex') { ' Anything set for our server itself, such as a tool you always allow, is only in that copy.' })
                }
            }
            'own' {
                if ($file.private) { Fail "The key file at $($file.path) was edited. Restore it before retrying." }
                Say "Kept $($file.path) because you edited it after setup."
            }
            default { Fail "Invalid setup record for $Tool." }
        }
        $edit.After = $utf8.GetBytes($text)
        if ($file.kind -eq 'block' -and !$text -and $null -eq $old) { $edit.After = $null }   # nothing left of a file setup made
        if (Test-McpName $Tool $text $file.path) { Say "The server named tensorfactory in $($assistants[$Tool.Substring(4)]) isn't ours any more, so it stays." }
    }
    (Get-Edit (Join-Path $dir 'manifest.json')).After = $null
    (Get-Edit (Join-Path $dir 'manifest.sha256')).After = $null
    foreach ($p in $record.dirs) { $cleanupDirs[$p] = $true }
    $cleanupDirs[(Join-Path $dir 'backup')] = $true
    $cleanupDirs[$dir] = $true
    $cleanupDirs[$installDir] = $true
    $cleanupDirs[$tfDir] = $true
}
