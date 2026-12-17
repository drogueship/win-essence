<#
.SYNOPSIS
    Compiles installer.nsi, uninstaller.nsi, and/or android-deps.nsi into dist\ using NSIS (makensis.exe).
#>
[CmdletBinding()]
param(
    [ValidateSet('All', 'Installer', 'Uninstaller', 'AndroidDeps')]
    [string]$Target = 'All',

    [string]$MakeNsisPath = ''
)

$ErrorActionPreference = 'Stop'

$projectRoot = $PSScriptRoot
$distDir = Join-Path $projectRoot 'dist'

if (-not (Test-Path -LiteralPath $distDir)) {
    New-Item -ItemType Directory -Path $distDir -Force | Out-Null
}

function Find-MakeNsis {
    param([string]$Hint)
    if ($Hint -and (Test-Path -LiteralPath $Hint)) {
        return $Hint
    }

    $cmd = Get-Command makensis.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }

    $candidates = @(
        (Join-Path $projectRoot 'tools\nsis\makensis.exe'),
        'C:\Program Files (x86)\NSIS\makensis.exe',
        'C:\Program Files\NSIS\makensis.exe',
        (Join-Path $env:LOCALAPPDATA 'Programs\NSIS\makensis.exe')
    )

    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c)) {
            return $c
        }
    }

    return $null
}

$makensis = Find-MakeNsis -Hint $MakeNsisPath
if (-not $makensis) {
    Write-Error 'makensis.exe was not found. Install NSIS (e.g. winget install NSIS.NSIS) or pass -MakeNsisPath.'
    exit 1
}

$jobs = @()
if ($Target -eq 'All' -or $Target -eq 'Installer') {
    $jobs += @{ Script = (Join-Path $projectRoot 'installer.nsi'); Output = (Join-Path $distDir 'DevRuntimeInstaller.exe') }
}
if ($Target -eq 'All' -or $Target -eq 'Uninstaller') {
    $jobs += @{ Script = (Join-Path $projectRoot 'uninstaller.nsi'); Output = (Join-Path $distDir 'DevRuntimeUninstaller.exe') }
}
if ($Target -eq 'All' -or $Target -eq 'AndroidDeps') {
    $jobs += @{ Script = (Join-Path $projectRoot 'android-deps.nsi'); Output = (Join-Path $distDir 'AndroidDepsInstaller.exe') }
}

Write-Host "Using makensis: $makensis"
Push-Location $projectRoot
try {
    foreach ($job in $jobs) {
        Write-Host "Compiling $(Split-Path -Leaf $job.Script) ..."
        & $makensis '/V3' $job.Script
        if ($LASTEXITCODE -ne 0) {
            Write-Error "makensis failed on $($job.Script) with exit code $LASTEXITCODE."
            exit $LASTEXITCODE
        }
        if (Test-Path -LiteralPath $job.Output) {
            $info = Get-Item -LiteralPath $job.Output
            Write-Host "Built: $($info.FullName) ($([math]::Round($info.Length / 1KB, 1)) KB)"
        }
    }
} finally {
    Pop-Location
}
