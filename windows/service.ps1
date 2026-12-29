# API traffic stays in-process. In particular the key must not appear on a
# subprocess command line, in a trace, in feedback, or in exception text.
function Get-ServiceUrl {
    $raw = $env:TENSORFACTORY_BASE_URL
    if (!$raw) { return 'https://api.tensorfactory.ai/v1' }
    $uri = $null
    if (![Uri]::TryCreate($raw, [UriKind]::Absolute, [ref]$uri) -or $uri.UserInfo -or $uri.Query -or $uri.Fragment -or $raw -match '[\x00-\x1f"`$\\]') {
        Fail 'TENSORFACTORY_BASE_URL must be a plain address without credentials, query or fragment.'
    }
    if ($uri.IsFile -and !$uri.IsUnc) { return $uri.AbsoluteUri.TrimEnd('/') }
    if ($uri.Scheme -ne 'https' -and !($uri.Scheme -eq 'http' -and $uri.IsLoopback)) {
        Fail 'Use HTTPS for TENSORFACTORY_BASE_URL (HTTP only for localhost).'
    }
    if ($uri.Authority -notin 'api.tensorfactory.ai','tensorfactory.ai') {
        [Console]::Error.WriteLine("tensorfactory: TENSORFACTORY_BASE_URL points to $($uri.Authority). Authenticated calls send your API key there.")
    }
    return $uri.AbsoluteUri.TrimEnd('/')
}

function Assert-Key([string]$Key) {
    if (!$Key -or $Key -cnotmatch '\A[A-Za-z0-9._~+/=-]+\z') { Fail 'Invalid API key. Check TENSORFACTORY_API_KEY or sign in again.' }
}

function Invoke-Service([string]$Path, [string]$Method = 'GET', $Body = $null, [string]$Key = '', [switch]$Stream) {
    $url = [Uri]"$baseUrl/$Path"
    $response = $null; $reader = $null; $source = $null
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $status = 200
    try {
        if ($url.IsFile) {
            # The same local fixtures used by install.sh. Never send a key or
            # perform a file mutation, including for a DELETE fixture.
            if ($Method -eq 'DELETE') { Fail 'A local fixture cannot revoke keys.' }
            $source = [IO.File]::OpenRead($url.LocalPath)
        } else {
            $request = [Net.HttpWebRequest]::Create($url)
            $request.Method = $Method
            $request.AllowAutoRedirect = $false
            $request.Timeout = 60000
            $request.ReadWriteTimeout = 60000
            $request.UserAgent = 'TensorFactory-installer/2'
            if ($Key) { Assert-Key $Key; $request.Headers['Authorization'] = 'Bearer ' + $Key }
            if ($null -ne $Body) {
                $bytes = $utf8.GetBytes((ConvertTo-JsonText $Body))
                $request.ContentType = 'application/json'
                $request.ContentLength = $bytes.Length
                $outgoing = $request.GetRequestStream()
                try { $timer.Restart(); $outgoing.Write($bytes, 0, $bytes.Length) }
                finally { $outgoing.Dispose() }
            }
            try { $response = $request.GetResponse() }
            catch [Net.WebException] {
                $response = $_.Exception.Response
                if (!$response) { Fail "Couldn't reach $baseUrl/$Path. Check the address and your connection." }
            }
            $status = [int]$response.StatusCode
            if ($status -eq 429 -and $Path -eq 'cli/token') { return @{ error = 'slow_down' } }
            if ($status -notin 200,201,204 -and !($Path -eq 'cli/token' -and $status -in 400,403)) {
                switch ($status) {
                    401 { Fail "The key was refused. Sign in again with: $cmd login" }
                    402 { Fail 'Your account is out of credit. Check Billing in the console.' }
                    429 { Fail 'Too many requests. Try again in a minute.' }
                    default { Fail "TensorFactory answered HTTP $status for $Path." }
                }
            }
            if ($Method -eq 'DELETE') { return }
            $source = $response.GetResponseStream()
        }
        $reader = [IO.StreamReader]::new($source, $utf8, $true)
        if ($Stream) { return Read-ReplyStream $reader $timer }
        $data = ConvertFrom-Json -InputObject $reader.ReadToEnd()
        if ($null -eq $data -or ($status -ge 400 -and !$data.error)) { Fail "Invalid response from $Path." }
        return $data
    } catch {
        if ($_.Exception.Message.StartsWith('tf:')) { throw }
        Fail "Couldn't read $baseUrl/$Path. Check your connection and try again."
    } finally {
        if ($reader) { $reader.Dispose() }
        if ($source) { $source.Dispose() }
        if ($response) { $response.Dispose() }
    }
}

# The newest version of the package the CLI came from. Its registry gets no key. TF_UPDATE_URL stands in for
# the registry in tests, and only as plain HTTP on this computer.
function Get-NewestVersion([string]$Wrapper) {
    $url = 'https://registry.npmjs.org/tensorfactory/latest'
    if ($Wrapper -eq 'pypi') { $url = 'https://pypi.org/pypi/tensorfactory/json' }
    if ($env:TF_UPDATE_URL -match '\Ahttp://(127\.0\.0\.1|localhost)(:\d+)?/[A-Za-z0-9._/-]*\z') { $url = $env:TF_UPDATE_URL }
    $version = $null; $response = $null; $reader = $null
    try {
        if ($PSVersionTable.PSEdition -eq 'Desktop') {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        }
        $request = [Net.HttpWebRequest]::Create($url)
        $request.Timeout = 15000
        $request.ReadWriteTimeout = 15000
        $request.UserAgent = 'TensorFactory-installer/2'
        $response = $request.GetResponse()
        $reader = [IO.StreamReader]::new($response.GetResponseStream(), $utf8, $true)
        $data = ConvertFrom-Json -InputObject $reader.ReadToEnd()
        $version = $data.version
        if ($Wrapper -eq 'pypi') { $version = $data.info.version }
    } catch { $version = $null }
    finally {
        if ($reader) { $reader.Dispose() }
        if ($response) { $response.Dispose() }
    }
    if ($version -isnot [string] -or $version -cnotmatch '\A\d{1,9}(\.\d{1,9}){0,5}\z') { Fail "Couldn't look for updates. Check your connection." }
    return $version
}

function Test-NewerVersion([string]$New, [string]$Have) {
    $a = @($New.Split('.') | ForEach-Object { [long]$_ })
    $b = @()
    $m = [regex]::Match($Have, '\A\d{1,9}(\.\d{1,9}){0,5}')
    if ($m.Success) { $b = @($m.Value.Split('.') | ForEach-Object { [long]$_ }) }
    for ($i = 0; $i -lt [Math]::Max($a.Count, $b.Count); $i++) {
        $x = 0; $y = 0
        if ($i -lt $a.Count) { $x = $a[$i] }
        if ($i -lt $b.Count) { $y = $b[$i] }
        if ($x -ne $y) { return $x -gt $y }
    }
    return $false
}

# npm's global folder, from the first npm on PATH. Nothing when there is no npm or it doesn't answer.
function Get-NpmRoot {
    $name = 'npm'
    if ($onWindows) { $name = 'npm.cmd' }
    foreach ($entry in ([string]$env:PATH -split [IO.Path]::PathSeparator)) {
        $dir = $entry.Trim().Trim('"')
        if (!$dir -or ![IO.File]::Exists("$dir/$name")) { continue }
        $script:npm = [IO.Path]::GetFullPath("$dir/$name")
        try { $root = @(& $script:npm root -g) | Where-Object { "$_".Trim() } | Select-Object -Last 1 } catch { return }
        if ($root) { return "$root".Trim() }
        return
    }
}

# update: say whether a newer version is out, and install it when npm put this script in its global folder.
# A running tf.exe can't always be replaced, so the other installs only get the command that updates them.
# Installing is the last thing done: afterwards only package.json is read from the package folder.
function Invoke-Update {
    $wrapper = $env:TF_WRAPPER
    if ($wrapper -notin 'npm','pypi') { Say "This script doesn't update itself. Get the newest from https://tensorfactory.ai/docs/guides/cli/"; return }
    $have = [string]$env:TF_VERSION
    $newest = Get-NewestVersion $wrapper
    if (!(Test-NewerVersion $newest $have)) { Say "You have the newest version, $have."; return }
    Say "Version $newest is out. You have $have."
    $here = [IO.Path]::GetFullPath($packageDir).TrimEnd('\', '/')
    $where = $here.Replace('\', '/') + '/'
    if ($wrapper -eq 'pypi') {
        if ($where -match '/uv/tools/') { Say 'Update with: uv tool install tensorfactory@latest' }
        elseif ($where -match '/pipx/venvs/') { Say 'Update with: pipx upgrade tensorfactory' }
        elseif ($where -match '/uv/cache/|/archive-v0/') { Say 'Get it with: uvx tensorfactory@latest' }
        else {
            $python = $env:TF_PYTHON
            if (!$python) { $python = 'python' }
            if ($python.Contains(' ')) { $python = "`"$python`"" }
            Say "Update with: $python -m pip install --upgrade tensorfactory"
        }
        return
    }
    if ($where -match '/_npx/') { Say 'Get it with: npx tensorfactory@latest'; return }
    $root = Get-NpmRoot
    $global = $false
    if ($root) {
        $mode = [StringComparison]::Ordinal
        if ($onWindows) { $mode = [StringComparison]::OrdinalIgnoreCase }
        $global = [string]::Equals([IO.Path]::GetFullPath((Join-Path $root 'tensorfactory')).TrimEnd('\', '/'), $here, $mode)
    }
    if (!$global) { Say 'Update it with the tool you installed it with.'; return }
    $by = 'npm install -g tensorfactory@latest'
    if (!$yes) {
        if (!(Can-Ask) -or (Ask 'Update now? [Y/n] ') -notin '','y','yes') { Say "Update with: $by"; return }
    }
    $manifest = Join-Path $here 'package.json'
    & $script:npm install -g tensorfactory@latest | ForEach-Object { Say "$_" }
    $now = $null
    try { $now = (ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($manifest))).version } catch { }
    if ($now -cne $newest) { Fail "Couldn't update. Run: $by" }
    Say "Updated to $newest."
}

function Invoke-Revoke([string]$Key) {
    try { Invoke-Service 'keys/self' 'DELETE' -Key $Key; Say 'Turned off the signed-in key on TensorFactory.' }
    catch { Say 'The key may still be active. Revoke it at https://tensorfactory.ai/settings/keys.' }
}

function Request-Login {
    $machine = $env:COMPUTERNAME
    if (!$machine) { $machine = 'my-computer' }
    if (Can-Ask) {
        $name = Ask "Name for this computer [$machine]: "
        if ($name) { $machine = $name }
    }
    $machine = ($machine -replace '[^A-Za-z0-9._ -]','') -replace '^(.{40}).+$','$1'
    $device = Invoke-Service 'cli/login' 'POST' @{ client = 'install.sh'; machine = $machine }
    $link = $device.verification_uri_complete
    if (!$link) { $link = $device.verification_uri }
    $verify = $null
    if (!$device.device_code -or !$device.verification_uri -or !$device.user_code -or $device.user_code -notmatch '^[A-Za-z0-9._-]+$' -or
        ![Uri]::TryCreate($link, [UriKind]::Absolute, [ref]$verify) -or $verify.Scheme -notin 'http','https' -or $verify.UserInfo -or
        $verify.GetLeftPart([UriPartial]::Authority) -notin 'https://tensorfactory.ai',([uri]$baseUrl).GetLeftPart([UriPartial]::Authority) -or
        $link -notmatch '\A[A-Za-z0-9._~:/?&=%+-]+\z') { Fail 'Invalid sign-in response. No browser was opened.' }
    Say "Your code: $($device.user_code)"
    Say "Visit $link and enter the code above."
    if ($env:TF_BROWSER -and $env:TF_BROWSER -notin 'none','0') {
        if ([IO.File]::Exists($env:TF_BROWSER)) { & $env:TF_BROWSER $link *> $null }
    } elseif (!$env:TF_BROWSER -and !$env:TF_TTY_IN -and ([Uri]$baseUrl).Host -in 'api.tensorfactory.ai','tensorfactory.ai') {
        try { Start-Process -FilePath $link -ErrorAction Stop } catch { Say 'Open the address above in your browser.' }
    }
    $interval = 5; $lifetime = 600
    if ($null -ne $device.interval) { $interval = [int]$device.interval }
    if ($env:TF_LOGIN_INTERVAL) { $interval = [int]$env:TF_LOGIN_INTERVAL }
    if ($null -ne $device.expires_in) { $lifetime = [int]$device.expires_in }
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ($clock.Elapsed.TotalSeconds -lt $lifetime) {
        if ($interval -gt 0) { Start-Sleep -Seconds ([Math]::Min($interval, $lifetime)) }
        if ($clock.Elapsed.TotalSeconds -ge $lifetime) { break }
        $token = Invoke-Service 'cli/token' 'POST' @{ device_code = $device.device_code }
        if ($token.api_key -and !$token.error) {
            Assert-Key $token.api_key
            $script:newLogin = $token.api_key
            return $token.api_key
        }
        switch ($token.error) {
            'authorization_pending' { }
            'slow_down' { $interval += 5 }
            'access_denied' { Fail 'Sign-in denied. No key was made.' }
            'expired_token' { Fail 'Sign-in code expired. Try again.' }
            default { Fail 'Browser sign-in is unavailable. Set TENSORFACTORY_API_KEY instead.' }
        }
    }
    Fail 'Sign-in code expired. Try again.'
}

function Get-ModelList([string]$Key = '') {
    $catalog = Invoke-Service 'models' -Key $Key
    $items = $catalog.items
    if ($null -eq $items) { $items = $catalog.data }
    if ($items -isnot [array]) { Fail 'The service returned an invalid model list.' }
    # The list comes with the popular models first: its own order is the rank.
    $rank = 0
    foreach ($item in $items) {
        if (!$item.id -or $item.id -cnotmatch '\A[A-Za-z0-9._:/@%+=~-]+\z') { Fail 'The service returned an invalid model id.' }
        $context = $item.context_length
        if (!$context) { $context = $item.capabilities.context }
        $chat = $item.kind -in 'chat','language' -or (!$item.kind -and $context -gt 0)
        $sized = $context -gt 0
        if (!$sized) { $context = 32768 }
        $supports = $item.capabilities.tools
        if ($supports -isnot [bool]) { $supports = $item.tools }
        $order = $rank
        $rank++
        [pscustomobject]@{ id = $item.id; name = $item.name; chat = $chat; available = !$item.status -or $item.status -eq 'available'
            context = [long]$context; sized = $sized; supports = $supports; rank = $order; price = $item.price_per_million_tokens_usd
            imagePrice = $item.price_per_image_usd; kind = $item.kind; stats = $item.stats; restricted = $item.security_restricted -eq $true }
    }
}

# The models a tool's own list gets, as list_all in install.sh: the start model first, then every chat model
# that is available and calls tools, in the list's order (popular first). A name loses any character that could end a string
# in a settings file.
function Get-AllModels($List, $Model) {
    $chat = @($List | Where-Object { $_.available -and $_.chat })
    if (@($chat | Where-Object { $null -ne $_.supports }).Count) { $chat = @($chat | Where-Object { $_.supports -eq $true }) }
    # The model isn't on the list, or there is no list (--model offline): that one alone still goes in first.
    $start = @($List | Where-Object { $_.id -ceq $Model.id }) + @($Model)
    foreach ($entry in @($start[0]) + @($chat | Where-Object { $_.id -cne $Model.id } | Sort-Object rank)) {
        $name = [string]$entry.name
        if (!$name) { $name = $entry.id }
        [pscustomobject]@{ id = $entry.id; name = ($name -creplace '[^A-Za-z0-9 ._:+()/-]', ''); context = [long]$entry.context; sized = [bool]$entry.sized }
    }
}

function Format-Model($Model) {
    if (!$Model.available) { return "$($Model.id)  coming soon" }
    $details = @($Model.id, $Model.kind)
    if ($null -ne $Model.price.input) { $details += "`$$($Model.price.input) in / `$$($Model.price.output) out per 1M tokens" }
    if ($null -ne $Model.imagePrice) { $details += "`$$($Model.imagePrice) per image" }
    if ($Model.chat) { $details += "$($Model.context) context" }
    if ($null -ne $Model.stats.p95_s) {
        $stat = "p95 $($Model.stats.p95_s) s"
        if ($null -ne $Model.stats.success_pct) { $stat += ", $($Model.stats.success_pct)% worked" }
        $details += $stat
    }
    return $details -join '  '
}

function Show-Models {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $list = @(Get-ModelList | Sort-Object @{Expression = 'available'; Descending = $true},rank)
    $count = @($list | Where-Object available).Count
    Say "TensorFactory's API is up: it answered in $($clock.ElapsedMilliseconds) ms. $count models you can call."
    if (Can-Ask) {
        $query = Ask 'Search models (Enter for all): '
        if ($query) { $list = @($list | Where-Object { $_.id.IndexOf($query, [StringComparison]::OrdinalIgnoreCase) -ge 0 }) }
    }
    foreach ($model in $list) { Say (Format-Model $model) }
}

function Select-ChatModel($List, [string]$Id, [switch]$Interactive, [string]$Prompt = 'Which model?') {
    $available = @($List | Where-Object { $_.available -and $_.chat } | Sort-Object rank)
    if ($Id) {
        foreach ($item in $available) { if ($item.id -ceq $Id) { return $item } }
        Fail "That model isn't a chat model you can call now. See: $cmd models"
    }
    $candidates = $available
    if (@($available | Where-Object { $null -ne $_.supports }).Count) {
        $candidates = @($available | Where-Object { $_.supports -eq $true })
    }
    # The default is never a security model: those answer what others refuse, so the user picks one on purpose.
    $safe = @($candidates | Where-Object { !$_.restricted })
    $first = $safe | Where-Object { $_.context -ge 64000 } | Select-Object -First 1
    if (!$first) { $first = $safe | Select-Object -First 1 }
    if (!$first) { Fail 'No available chat model supports this setup. Pass --model <id>.' }
    if (!$Interactive) { return $first }
    $choices = @($first) + @($available | Where-Object { $_.id -cne $first.id })
    do {
        $query = Ask "$Prompt Type to search, or Enter for all: "
        $matching = @($choices | Where-Object { $_.id.IndexOf($query, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
        if (!$matching.Count) { Say 'Nothing matches.' }
    } while (!$matching.Count)
    $n = Choose 'Pick a model' @($matching | ForEach-Object { Format-Model $_ })
    return $matching[$n-1]
}

function Invoke-Check([string]$Id, [string]$Key) {
    $reply = Invoke-Service 'chat/completions' 'POST' @{ model = $Id; max_tokens = 1; messages = @(@{role = 'user'; content = 'Say OK'}) } $Key
    if ($reply.error -or $reply.choices -isnot [array] -or !$reply.choices.Count) { Fail 'The 1-token test did not return a reply.' }
    Say "A 1-token test call to $Id answered with your key."
}

function Read-ReplyStream($Reader, $Timer) {
    $first = $null; $last = $null; $usage = $null; $done = $false
    while ($null -ne ($line = $Reader.ReadLine())) {
        if ($Timer.Elapsed.TotalSeconds -gt 300) { Fail 'Stream timed out.' }
        if ($line -notmatch '^\s*data:\s*(.+?)\s*$') { continue }
        $payload = $Matches[1]
        if ($done) { Fail 'Unexpected data after the end of the stream.' }
        if ($payload -eq '[DONE]') { $done = $true; continue }
        $at = $Timer.Elapsed.TotalSeconds
        $event = ConvertFrom-Json -InputObject $payload
        if ($null -ne $event.error) { Fail 'The model reported a stream error.' }
        foreach ($choice in $event.choices) {
            if ($choice.finish_reason -eq 'error') { Fail 'The model stopped with an error.' }
            if ($choice.delta.content -or $choice.delta.reasoning -or $choice.delta.reasoning_content) {
                if ($null -eq $first) { $first = $at }
                $last = $at
            }
        }
        if ($event.usage) { $usage = $event.usage }
    }
    foreach ($count in $usage.completion_tokens, $usage.prompt_tokens) {
        if ($count -isnot [int] -and $count -isnot [long] -or $count -le 0) { Fail 'Incomplete stream: missing token usage.' }
    }
    if (!$done -or $null -eq $first) { Fail 'Incomplete stream: expected text and [DONE].' }
    $rate = $null
    if ($last -gt $first -and $usage.completion_tokens -gt 1) { $rate = [Math]::Round(($usage.completion_tokens - 1) / ($last - $first)) }
    return @{ first = $first; rate = $rate; prompt = $usage.prompt_tokens; tokens = $usage.completion_tokens }
}

function Invoke-SpeedTest([string]$Id, [string]$Key) {
    if (!$Id -and !(Can-Ask)) { Fail "Name the model: $cmd speedtest --model <id>" }
    $model = Select-ChatModel @(Get-ModelList $Key) $Id -Interactive:(!$Id)
    $request = @{ model = $model.id; max_tokens = 128; stream = $true; stream_options = @{include_usage = $true}
        messages = @(@{role = 'user'; content = 'Count from 1 to 200, separated by spaces.'}) }
    Say "Timing $($model.id): 3 streamed replies of up to 128 tokens each."
    $times = @(); $rates = @(); $tokens = 0; $prompt = 0
    foreach ($n in 1..3) {
        try { $run = Invoke-Service 'chat/completions' 'POST' $request $Key -Stream }
        catch {
            Say "Run ${n}: no complete reply."
            if ($_.Exception.Message -match 'refused|credit|Too many requests|HTTP 4') { throw }
            continue
        }
        $times += $run.first
        $tokens += $run.tokens; $prompt += $run.prompt
        if ($null -ne $run.rate) { $rates += $run.rate }
        Say "Run ${n}: first token in $([Math]::Round($run.first, 3)) s ($($run.tokens) tokens)."
    }
    if (!$times.Count) { Fail 'No run finished. Incomplete streams are not counted.' }
    $middle = @($times | Sort-Object)[[Math]::Floor(($times.Count - 1) / 2)]
    $rate = '?'
    if ($rates.Count) { $rate = @($rates | Sort-Object)[[Math]::Floor(($rates.Count - 1) / 2)] }
    Say "$($model.id): first token in $([Math]::Round($middle, 3)) s, $rate tokens per second ($($times.Count) completed runs)."
    if ($null -ne $model.price.input -and $null -ne $model.price.output) {
        $cost = ($tokens * $model.price.output + $prompt * $model.price.input) / 1000000.0
        Say "It used $prompt input and $tokens output tokens: about `$$($cost.ToString('F6'))."
    }
}
