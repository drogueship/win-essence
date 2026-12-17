<#
.SYNOPSIS
    Safely removes one or more directories from the Windows System (Machine) PATH
    in the 64-bit registry, preserving REG_EXPAND_SZ and leaving all other entries intact.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string[]]$Directory,

    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

$targets = @()
foreach ($d in $Directory) {
    if (-not [string]::IsNullOrWhiteSpace($d)) {
        $norm = $d.Trim().TrimEnd('\')
        if (-not [string]::IsNullOrWhiteSpace($norm)) {
            $targets += $norm
        }
    }
}

if ($targets.Count -eq 0) {
    Write-Error 'At least one non-empty Directory is required.'
    exit 1
}

$envKeyPath = 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
$hklm = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
    [Microsoft.Win32.RegistryHive]::LocalMachine,
    [Microsoft.Win32.RegistryView]::Registry64
)
$envKey = $hklm.OpenSubKey($envKeyPath, (-not $DryRun))
try {
    $rawPath = [string]$envKey.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    $parts = @($rawPath -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })

    $kept = New-Object System.Collections.Generic.List[string]
    $removed = New-Object System.Collections.Generic.List[string]

    foreach ($p in $parts) {
        $pNorm = $p.Trim().TrimEnd('\')
        $isMatch = $false
        foreach ($t in $targets) {
            if ($pNorm -ieq $t) {
                $isMatch = $true
                break
            }
        }
        if ($isMatch) {
            $removed.Add($p)
        } else {
            $kept.Add($p)
        }
    }

    if ($removed.Count -eq 0) {
        Write-Output "No matching PATH entries found for: $($targets -join ', ')"
    } elseif ($DryRun) {
        Write-Output "[DRY-RUN] Would remove from System PATH: $($removed -join '; ')"
    } else {
        $newPath = $kept -join ';'
        $envKey.SetValue('Path', $newPath, [Microsoft.Win32.RegistryValueKind]::ExpandString)
        Write-Output "Removed from System PATH: $($removed -join '; ')"
    }
} finally {
    if ($envKey) { $envKey.Dispose() }
    if ($hklm) { $hklm.Dispose() }
}

exit 0
