# Run the source suite in Windows PowerShell 5.1 or pwsh 7 (also on macOS and Linux).
# In a separate Windows PowerShell 5.1 step, -Packed tests the local tarball and wheel only, with the policy Restricted
# for the current user, and this script started with -ExecutionPolicy Bypass.
# The driver starts a loopback fixture server and launches each command with a clean environment.
param([switch]$Packed, [switch]$CheckPrivacy)
$ErrorActionPreference = 'Stop'

if ($CheckPrivacy) {
    if ($PSVersionTable.PSEdition -eq 'Desktop' -and $PSVersionTable.PSVersion.Major -eq 5 -and $PSVersionTable.PSVersion.Minor -eq 1) {
        $modules = "$PSHOME\Modules"
        Import-Module "$modules\Microsoft.PowerShell.Management\Microsoft.PowerShell.Management.psd1" -Scope Local -Cmdlet Join-Path,Get-ChildItem
        Import-Module "$modules\Microsoft.PowerShell.Security\Microsoft.PowerShell.Security.psd1" -Scope Local -Cmdlet Get-Acl
    }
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
$arguments = @('-u', '-B', '-E', '-s', (Join-Path $PSScriptRoot 'windows_smoke.py'), $shell)
if ($Packed) { $arguments += '--packed' }
& uv run --no-project --python 3.12 --with pyyaml==6.0.3 python @arguments
if ($LASTEXITCODE -ne 0) { throw "Windows setup checks failed ($LASTEXITCODE)" }
