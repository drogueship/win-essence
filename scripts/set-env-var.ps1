<#
.SYNOPSIS
    Safely sets or removes a Windows System (Machine) environment variable
    in the 64-bit registry. Supports -Remove and -DryRun.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Name,

    [string]$Value = '',

    [switch]$Remove,

    [string]$OnlyIfEquals = '',

    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

$Name = $Name.Trim()
if ([string]::IsNullOrWhiteSpace($Name)) {
    Write-Error 'Environment variable Name cannot be empty.'
    exit 1
}

$envKeyPath = 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
$hklm = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
    [Microsoft.Win32.RegistryHive]::LocalMachine,
    [Microsoft.Win32.RegistryView]::Registry64
)
$envKey = $hklm.OpenSubKey($envKeyPath, (-not $DryRun))
try {
    $current = $envKey.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)

    if ($Remove) {
        if ($null -eq $current) {
            Write-Output "System env var $Name is not set."
        } else {
            $curNorm = ([string]$current).Trim().TrimEnd('\')
            if (-not [string]::IsNullOrWhiteSpace($OnlyIfEquals)) {
                $matchNorm = $OnlyIfEquals.Trim().TrimEnd('\')
                if ($curNorm -ine $matchNorm) {
                    Write-Output "Leaving System env var $Name unchanged (points to '$current', not '$OnlyIfEquals')."
                    exit 0
                }
            }
            if ($DryRun) {
                Write-Output "[DRY-RUN] Would remove System env var $Name (was '$current')."
            } else {
                $envKey.DeleteValue($Name, $false)
                Write-Output "Removed System env var $Name (was '$current')."
            }
        }
    } else {
        $valTrim = $Value.Trim().TrimEnd('\')
        if ([string]::IsNullOrWhiteSpace($valTrim)) {
            Write-Error "Value cannot be empty when setting $Name."
            exit 2
        }
        if ($DryRun) {
            Write-Output "[DRY-RUN] Would set System env var $Name = $valTrim"
        } else {
            $envKey.SetValue($Name, $valTrim, [Microsoft.Win32.RegistryValueKind]::String)
            Write-Output "Set System env var $Name = $valTrim"
        }
    }
} finally {
    if ($envKey) { $envKey.Dispose() }
    if ($hklm) { $hklm.Dispose() }
}

exit 0
