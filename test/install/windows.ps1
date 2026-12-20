# Run the source suite in pwsh 7, including on macOS and Linux. On Windows, run
# Windows PowerShell 5.1 with -Packed for the source suite plus the local tarball and wheel.
# The driver starts a loopback fixture server and launches each command with a clean environment.
param([switch]$Packed, [switch]$CheckPrivacy)
$ErrorActionPreference = 'Stop'

if ($CheckPrivacy) {
    # Inspect the real file DACLs, including backups of files containing a user's old credentials.
    $user = [Security.Principal.WindowsIdentity]::GetCurrent().User
    $state = Join-Path $env:XDG_CONFIG_HOME 'tensorfactory'
    $files = @(
        Join-Path $state 'api_key'
        Join-Path $state 'aider.env'
        Join-Path $env:USERPROFILE '.cline/data/settings/providers.json'
        Join-Path $env:USERPROFILE '.cline/data/secrets.json'
        Join-Path $env:LOCALAPPDATA 'hermes/.env'
        Get-ChildItem -LiteralPath (Join-Path $state 'installs') -Recurse -File | ForEach-Object FullName
    )
    foreach ($file in $files) {
        $acl = Get-Acl -LiteralPath $file
        $rules = $acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])
        $others = @($rules | Where-Object { $_.AccessControlType -eq 'Allow' -and $_.IdentityReference -ne $user })
        if (!$acl.AreAccessRulesProtected -or $others.Count -or $acl.GetOwner($user.GetType()) -ne $user) {
            throw "Expected an owner-only ACL: $file"
        }
    }
    exit 0
}

if ($Packed -and ([Environment]::OSVersion.Platform -ne 'Win32NT' -or $PSVersionTable.PSVersion.Major -ne 5 -or $PSVersionTable.PSVersion.Minor -ne 1)) {
    throw 'Run -Packed in Windows PowerShell 5.1.'
}
$shell = (Get-Process -Id $PID).Path
Write-Host "Testing $shell ($($PSVersionTable.PSVersion))"
$arguments = @('-B', '-E', '-s', (Join-Path $PSScriptRoot 'windows_smoke.py'), $shell)
if ($Packed) { $arguments += '--packed' }
& uv run --no-project --python 3.12 --with pyyaml==6.0.3 python @arguments
if ($LASTEXITCODE -ne 0) { throw "Windows setup checks failed ($LASTEXITCODE)" }
