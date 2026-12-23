# Edit JSON(C) by location, not by round-tripping the user's object through
# ConvertFrom-Json (5.1 rejects comments, drops duplicate keys and changes some
# scalar types). The tokenizer retains source offsets, including around comments.
$jsonTokens = [regex]::new('\G(?:\s+|//[^\r\n]*|/\*[\s\S]*?\*/|(?<value>"(?:[^"\\\x00-\x1f]|\\(?:["\\/bfnrt]|u[0-9a-fA-F]{4}))*"|[{}\[\]:,]|true|false|null|-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[Ee][+-]?\d+)?))')

function Read-JsonNode($Cursor, [int]$Depth = 0) {
    if ($Depth -gt 80 -or $Cursor.i -ge $Cursor.tokens.Count) { Fail $Cursor.error }
    $token = $Cursor.tokens[$Cursor.i++]
    $node = @{ start = $token.Index; end = $token.Index + $token.Length; kind = $token.Value[0] }
    if ($node.kind -eq '{') { $close = '}' }
    elseif ($node.kind -eq '[') { $close = ']' }
    elseif ($node.kind -in @(':', ',', '}', ']')) { Fail $Cursor.error }
    else { return $node }
    $node.children = [Collections.Generic.List[object]]::new()
    $names = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    while ($Cursor.i -lt $Cursor.tokens.Count) {
        $next = $Cursor.tokens[$Cursor.i]
        if ($next.Value -eq $close) {
            $Cursor.i++
            $node.end = $next.Index + 1
            return $node
        }
        if ($node.kind -eq '{') {
            if ($next.Value[0] -ne '"' -or $Cursor.tokens[$Cursor.i+1].Value -ne ':') { Fail $Cursor.error }
            $name = $next.Value.Substring(1, $next.Length-2)
            if ($name.Contains('\')) { $name = ConvertFrom-Json -InputObject $next.Value }
            if (!$names.Add($name)) { Fail $Cursor.error }
            $Cursor.i += 2
        } else { $name = $node.children.Count }
        $child = Read-JsonNode $Cursor ($Depth+1)
        $child.name = $name
        $child.member = $next.Index
        $node.children.Add($child)
        $sep = $Cursor.tokens[$Cursor.i]
        if ($sep.Value -eq ',') { $child.comma = $sep.Index; $Cursor.i++ }
        elseif ($sep.Value -ne $close) { Fail $Cursor.error }
    }
    Fail $Cursor.error
}

function Get-JsonTree([string]$Text, [string]$Path, [switch]$Value) {
    $cursor = @{ i = 0; tokens = [Collections.Generic.List[object]]::new(); error = "Invalid or ambiguous JSON in $Path. Fix it before retrying." }
    $end = 0
    foreach ($m in $jsonTokens.Matches($Text)) {
        $end = $m.Index + $m.Length
        if ($m.Groups['value'].Success) { $cursor.tokens.Add($m) }
    }
    if ($end -ne $Text.Length) { Fail $cursor.error }
    $root = Read-JsonNode $cursor
    if ($cursor.i -ne $cursor.tokens.Count -or (!$Value -and $root.kind -ne '{')) { Fail $cursor.error }
    return $root
}

function Get-JsonChild($Node, [string]$Name) {
    foreach ($child in $Node.children) { if ($child.name -ceq $Name) { return $child } }
}

function Get-JsonSlice([string]$Text, $Node) {
    return $Text.Substring($Node.start, $Node.end - $Node.start)
}

# The string at a path of keys, or nothing when a part is missing or not a string.
function Get-JsonString([string]$Text, $Node, [string[]]$Path) {
    foreach ($name in $Path) {
        if (!$Node -or $Node.kind -ne '{') { return }
        $Node = Get-JsonChild $Node $name
    }
    if ($Node -and $Node.kind -eq '"') { return [string](ConvertFrom-Json -InputObject (Get-JsonSlice $Text $Node)) }
}

# Hash only our fields by value. A client can reorder object keys, indent or
# serialize a Unicode profile as \uXXXX without changing any settings.
function Get-CanonicalJson([string]$Text, $Node) {
    if ($Node.kind -eq '{') {
        $members = [Collections.Generic.List[string]]::new()
        foreach ($child in $Node.children) {
            $members.Add((ConvertTo-JsonText $child.name) + ':' + (Get-CanonicalJson $Text $child))
        }
        $members.Sort([StringComparer]::Ordinal)
        return '{' + ($members -join ',') + '}'
    }
    if ($Node.kind -eq '[') {
        $items = foreach ($child in $Node.children) { Get-CanonicalJson $Text $child }
        return '[' + ($items -join ',') + ']'
    }
    $raw = Get-JsonSlice $Text $Node
    if ($Node.kind -eq '"' -and $raw.Contains('\')) {
        return ConvertTo-JsonText (ConvertFrom-Json -InputObject $raw)
    }
    return $raw
}

function Get-JsonHash([string]$Text, $Node) {
    if (!$Node) { $Node = Get-JsonTree $Text 'installer values' -Value }
    Get-Digest ($utf8.GetBytes((Get-CanonicalJson $Text $Node)))
}

function Find-ArrayItem($Node, [string]$Text, [string]$Field, [string]$Id) {
    $found = $null
    foreach ($item in $Node.children) {
        $key = Get-JsonChild $item $Field
        if ($key -and $key.kind -eq '"' -and (ConvertFrom-Json -InputObject (Get-JsonSlice $Text $key)) -ceq $Id) {
            if ($found) { Fail 'Found duplicate model identifiers. Resolve the ambiguity before setup.' }
            $found = $item
        }
    }
    return $found
}

function Open-Json([string]$Path) {
    $doc = New-ToolFile $Path 'json'
    if (!$doc.text.Trim()) { $doc.text = "{}`r`n" }
    $doc.root = Get-JsonTree $doc.text $Path
    return $doc
}

function Set-JsonField($Doc, [string[]]$Path, $Value, [string]$Selector = '', [switch]$First, [switch]$Guard) {
    $text = $Doc.text
    $node = $Doc.root
    $json = ConvertTo-JsonText $Value
    $part = @{ path = $Path; hash = Get-JsonHash $json; selector = $Selector }
    if ($Selector) { $part.id = $Value[$Selector] }
    if ($Guard) { $part.guard = $true }
    for ($i = 0; $i -lt $Path.Count; $i++) {
        if ($node.kind -ne '{') { Fail "Expected an object at $($Path[$i-1]) in $($Doc.file.path)." }
        $child = Get-JsonChild $node $Path[$i]
        if (!$child) {
            # Build missing ancestors inside out, without claiming ownership of
            # any siblings added later by the user.
            if ($Selector) { $json = '[' + $json + ']' }
            for ($j = $Path.Count - 1; $j -gt $i; $j--) { $json = '{' + (ConvertTo-JsonText $Path[$j]) + ':' + $json + '}' }
            $insert = (ConvertTo-JsonText $Path[$i]) + ':' + $json
            if ($node.children.Count) { $insert += ',' }
            $text = $text.Insert($node.start+1, $insert)
            break
        }
        $node = $child
        if ($i -ne $Path.Count - 1) { continue }
        if ($Selector) {
            if ($node.kind -ne '[') { Fail "Expected an array in $($Doc.file.path)." }
            $item = Find-ArrayItem $node $text $Selector $part.id
            if ($item) { $node = $item }
            elseif ($First -or !$node.children.Count) {
                if ($node.children.Count) { $json += ',' }
                $text = $text.Insert($node.start+1, $json)
                break
            } else {
                $text = $text.Insert($node.children[-1].end, ',' + $json)
                break
            }
        }
        $text = $text.Remove($node.start, $node.end-$node.start).Insert($node.start, $json)
    }
    $Doc.file.parts += $part
    $Doc.text = $text
    $Doc.root = Get-JsonTree $text $Doc.file.path
    Set-ToolFile $Doc $text
}

function Remove-JsonMember([string]$Text, $Parent, $Node) {
    # Remove the adjacent separator, leaving surrounding comments untouched.
    $index = $Parent.children.IndexOf($Node)
    if ($null -ne $Node.comma) { $Text = $Text.Remove($Node.comma, 1) }
    $Text = $Text.Remove($Node.member, $Node.end - $Node.member)
    if ($null -eq $Node.comma -and $index -gt 0) { $Text = $Text.Remove($Parent.children[$index-1].comma, 1) }
    return $Text
}

function Undo-Json($File, [string]$Text, [string]$Old) {
    if (!$Old.Trim()) { $Old = '{}' }
    $original = Get-JsonTree $Old $File.path
    $initial = Get-JsonTree $Text $File.path
    # Related defaults must move together. If the user chose another provider,
    # leave its model alone even when that model id happens to be the same.
    $piProvider = Get-JsonChild $initial 'defaultProvider'
    $keepPiModel = !$piProvider -or (Get-JsonSlice $Text $piProvider) -cne '"tensorfactory"'
    # Qwen Code: the user may have picked another of our models. While that one is still our entry, their
    # old model and auth type go back.
    $qwenName = Get-JsonChild (Get-JsonChild $initial 'model') 'name'
    $ours = @($File.parts | Where-Object { $_.selector -eq 'id' } | ForEach-Object { $_.id })
    $keepQwenAuth = $true
    if ($record.tool -eq 'qwen' -and $qwenName -and $qwenName.kind -eq '"') {
        $name = ConvertFrom-Json -InputObject (Get-JsonSlice $Text $qwenName)
        $entry = $null
        if ($ours -ccontains $name) {
            $entry = Find-ArrayItem (Get-JsonChild (Get-JsonChild $initial 'modelProviders') 'openai') $Text 'id' $name
        }
        $envKey = Get-JsonChild $entry 'envKey'
        $keepQwenAuth = !$envKey -or (Get-JsonSlice $Text $envKey) -cne '"TENSORFACTORY_API_KEY"'
    }
    # Claude Code: /model writes another of our models into model. While apiKeyHelper is still ours, every
    # value we set goes back. A helper of the user's own means they took over, so their values stay.
    $claudeOurs = $false
    if ($record.tool -eq 'claude') {
        $helper = Get-JsonChild $initial 'apiKeyHelper'
        $set = @($File.parts | Where-Object { @($_.path) -join '/' -eq 'apiKeyHelper' })
        $claudeOurs = $helper -and $set.Count -and (Get-JsonHash $Text $helper) -eq $set[0].hash
    }
    # A start model the user picked inside the tool, when it is still one of ours, goes back too (as install.sh).
    $initialText = $Text
    $route = Get-JsonString $initialText $initial @('model')
    $primary = Get-JsonString $initialText $initial @('agents','defaults','model','primary')
    foreach ($part in $File.parts) {
        $path = @($part.path)
        $joined = $path -join '/'
        # Older Cline records owned the whole provider or the legacy fields.
        $guarded = $part.guard -or ($record.tool -eq 'cline' -and $path[-1] -in 'openai-compatible','openAiApiKey','openAiBaseUrl')
        if ($path[0] -eq 'defaultModel' -and $keepPiModel) { continue }
        if ($path[0] -eq 'security' -and $keepQwenAuth) { continue }
        if ($record.tool -eq 'claude' -and !$claudeOurs) { continue }
        $force = $claudeOurs -or ($record.tool -eq 'qwen' -and $joined -eq 'model/name' -and !$keepQwenAuth)
        if ($record.tool -ne 'claude') {
            if ($joined -eq 'model' -and $route -and $route.StartsWith('tensorfactory/')) { $force = $true }
            if ($joined -eq 'agents/defaults/model/primary' -and $primary -and $primary.StartsWith('tensorfactory/')) { $force = $true }
        }
        if ($record.tool -eq 'pi' -and $joined -eq 'defaultModel') { $force = $true }   # defaultProvider is still ours
        if ($record.tool -eq 'crush' -and $path[0] -eq 'models' -and
            (Get-JsonString $initialText $initial ($path + 'provider')) -ceq 'tensorfactory') { $force = $true }
        $root = Get-JsonTree $Text $File.path
        $now = $root
        $then = $original
        $ancestors = @()
        foreach ($key in $path) {
            # A missing object makes its children absent. A JSON null,
            # scalar or array in its place makes ownership ambiguous.
            if ($guarded -and (($null -ne $now -and $now.kind -ne '{') -or ($null -ne $then -and $then.kind -ne '{'))) {
                Fail "Cline's settings changed shape in $($File.path). Restore the original or setup structure before retrying."
            }
            $ancestors += @{ now = $now; then = $then }
            $now = Get-JsonChild $now $key
            $then = Get-JsonChild $then $key
        }
        if ($part.selector) {
            $ancestors += @{ now = $now; then = $then }
            $now = Find-ArrayItem $now $Text $part.selector $part.id
            $then = Find-ArrayItem $then $Old $part.selector $part.id
        }
        if (!$now -or (!$force -and (Get-JsonHash $Text $now) -ne $part.hash)) {
            # Accept only a genuine return to the original state. A JSON
            # null has its own node and is not equivalent to an absent key.
            if ($guarded) {
                if ($null -eq $now -and $null -eq $then) { continue }
                if ($now -and $then -and (Get-JsonHash $Text $now) -eq (Get-JsonHash $Old $then)) { continue }
                Fail "Cline's credentials or endpoint changed in $($File.path). Restore the original or setup values before retrying."
            }
            continue
        }
        if ($then) {
            $Text = $Text.Remove($now.start, $now.end-$now.start).Insert($now.start, (Get-JsonSlice $Old $then))
        } else {
            $i = $ancestors.Count - 1
            while ($i -gt 0 -and !$ancestors[$i].then -and $ancestors[$i].now.children.Count -eq 1) {
                $now = $ancestors[$i].now
                $i--
            }
            $Text = Remove-JsonMember $Text $ancestors[$i].now $now
        }
    }
    [void](Get-JsonTree $Text $File.path)
    return $Text
}
