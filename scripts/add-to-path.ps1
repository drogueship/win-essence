<#
.SYNOPSIS
    Safely appends a directory to the Windows System (Machine) PATH in the 64-bit
    registry, preserving REG_EXPAND_SZ and avoiding duplicates.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Directory
)

$ErrorActionPreference = 'Stop'

$normalized = $Directory.Trim().TrimEnd('\')
if ([string]::IsNullOrWhiteSpace($normalized)) {
    Write-Error 'Directory cannot be empty.'
    exit 1
}

if (-not (Test-Path -LiteralPath $normalized)) {
    Write-Error "Directory does not exist: $normalized"
    exit 2
}

Write-Output "Updating System PATH with $normalized ..."
$envKeyPath = 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
$hklm = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
    [Microsoft.Win32.RegistryHive]::LocalMachine,
    [Microsoft.Win32.RegistryView]::Registry64
)
$envKey = $hklm.OpenSubKey($envKeyPath, $true)
try {
    $rawPath = [string]$envKey.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    $parts = @($rawPath -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })

    $alreadyPresent = $false
    foreach ($p in $parts) {
        if ($p.Trim().TrimEnd('\') -ieq $normalized) {
            $alreadyPresent = $true
            break
        }
    }

    if ($alreadyPresent) {
        Write-Output "$normalized is already in System PATH."
    } else {
        $newPath = ($parts + $normalized) -join ';'
        $envKey.SetValue('Path', $newPath, [Microsoft.Win32.RegistryValueKind]::ExpandString)
        Write-Output "Added $normalized to System PATH."
    }
} finally {
    $envKey.Dispose()
    $hklm.Dispose()
}

exit 0
