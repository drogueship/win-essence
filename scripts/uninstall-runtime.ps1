<#
.SYNOPSIS
    Uninstalls a selected development runtime (PHP, Node, Python, MariaDB, or NSIS)
    and cleans up associated Windows System PATH entries safely.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('PHP', 'Node', 'Python', 'MariaDB', 'NSIS')]
    [string]$Runtime,

    [string]$IniFile = '',
    [int]$Index = -1,
    [string]$TargetDir = '',
    [string]$ProductCode = '',
    [string]$QuietUninstallString = '',
    [string]$UninstallString = '',
    [string]$InstallLocation = '',
    [string]$BinDir = '',
    [switch]$RemoveData,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$removePathScript = Join-Path $PSScriptRoot 'remove-from-path.ps1'

function Read-IniSection {
    param([string]$Path, [string]$Section)
    $map = @{}
    if ([string]::IsNullOrWhiteSpace($Path) -or (-not (Test-Path -LiteralPath $Path))) { return $map }
    $inSection = $false
    foreach ($line in [System.IO.File]::ReadAllLines($Path)) {
        $t = $line.Trim()
        if ($t -match '^\[(.+)\]$') {
            $inSection = ($Matches[1] -ieq $Section)
            continue
        }
        if ($inSection -and $t -match '^([^=]+)=(.*)$') {
            $map[$Matches[1].Trim()] = $Matches[2].Trim()
        }
    }
    return $map
}

if (-not [string]::IsNullOrWhiteSpace($IniFile) -and $Index -ge 0) {
    $sec = Read-IniSection -Path $IniFile -Section $Runtime
    if ([string]::IsNullOrWhiteSpace($TargetDir) -and $sec.ContainsKey("Dir_$Index")) { $TargetDir = $sec["Dir_$Index"] }
    if ([string]::IsNullOrWhiteSpace($ProductCode) -and $sec.ContainsKey("ProductCode_$Index")) { $ProductCode = $sec["ProductCode_$Index"] }
    if ([string]::IsNullOrWhiteSpace($QuietUninstallString) -and $sec.ContainsKey("QuietUninstallString_$Index")) { $QuietUninstallString = $sec["QuietUninstallString_$Index"] }
    if ([string]::IsNullOrWhiteSpace($UninstallString) -and $sec.ContainsKey("UninstallString_$Index")) { $UninstallString = $sec["UninstallString_$Index"] }
    if ([string]::IsNullOrWhiteSpace($InstallLocation) -and $sec.ContainsKey("InstallLocation_$Index")) { $InstallLocation = $sec["InstallLocation_$Index"] }
    if ([string]::IsNullOrWhiteSpace($BinDir) -and $sec.ContainsKey("BinDir_$Index")) { $BinDir = $sec["BinDir_$Index"] }
}

function Test-SafeDeleteDirectory {
    param([string]$PathStr)
    if ([string]::IsNullOrWhiteSpace($PathStr)) { return $false }
    try {
        $full = [System.IO.Path]::GetFullPath($PathStr).TrimEnd('\')
    } catch {
        return $false
    }

    # Block drive roots (e.g. C:, D:) and core Windows/Program directories
    if ($full -match '^[A-Za-z]:$') { return $false }
    $blocked = @(
        'C:\Windows',
        'C:\Program Files',
        'C:\Program Files (x86)',
        'C:\ProgramData',
        'C:\Users'
    )
    foreach ($b in $blocked) {
        if ($full -ieq $b) { return $false }
    }
    if ($env:USERPROFILE -and ($full -ieq $env:USERPROFILE.TrimEnd('\'))) {
        return $false
    }
    return $true
}

function Split-CommandLine {
    param([string]$Cmd)
    $trimmed = $Cmd.Trim()
    if ($trimmed.StartsWith('"')) {
        $endQuote = $trimmed.IndexOf('"', 1)
        if ($endQuote -gt 1) {
            $exe = $trimmed.Substring(1, $endQuote - 1)
            $args = $trimmed.Substring($endQuote + 1).Trim()
            return @{ FilePath = $exe; Arguments = $args }
        }
    }
    # Match unquoted paths with spaces up to .exe (e.g. C:\ProgramData\Package Cache\...\python.exe /uninstall)
    $exeMatch = [regex]::Match($trimmed, '^(.+?\.exe)(?:\s+(.*))?$', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($exeMatch.Success) {
        return @{
            FilePath  = $exeMatch.Groups[1].Value.Trim('"')
            Arguments = $exeMatch.Groups[2].Value.Trim()
        }
    }
    $spaceIdx = $trimmed.IndexOf(' ')
    if ($spaceIdx -gt 0) {
        return @{
            FilePath  = $trimmed.Substring(0, $spaceIdx)
            Arguments = $trimmed.Substring($spaceIdx + 1).Trim()
        }
    }
    return @{ FilePath = $trimmed; Arguments = '' }
}

function Invoke-ProcessChecked {
    param(
        [string]$FilePath,
        [string]$Arguments
    )
    if ($DryRun) {
        [Console]::Out.WriteLine("[DRY-RUN] Would run: `"$FilePath`" $Arguments")
        return 0
    }
    [Console]::Out.WriteLine("Running: `"$FilePath`" $Arguments")
    $proc = Start-Process -FilePath $FilePath -ArgumentList $Arguments -Wait -PassThru -NoNewWindow
    return [int]$proc.ExitCode
}

function Invoke-RemoveFromPath {
    param([string[]]$Dirs)
    $valid = @($Dirs | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($valid.Count -eq 0) { return }
    if ($DryRun) {
        & $removePathScript -Directory $valid -DryRun
    } else {
        & $removePathScript -Directory $valid
    }
}

switch ($Runtime) {
    'PHP' {
        $dir = $TargetDir.Trim().TrimEnd('\')
        if (-not (Test-SafeDeleteDirectory -PathStr $dir)) {
            Write-Error "Refused to remove unsafe directory path: '$dir'"
            exit 2
        }
        if (-not (Test-Path -LiteralPath $dir)) {
            Write-Output "PHP folder '$dir' does not exist; cleaning up System PATH only..."
            Invoke-RemoveFromPath -Dirs @($dir)
            exit 0
        }
        $phpExe = Join-Path $dir 'php.exe'
        if (-not (Test-Path -LiteralPath $phpExe)) {
            Write-Error "Safety check failed: php.exe not found in '$dir'. Refusing to delete directory."
            exit 3
        }

        Invoke-RemoveFromPath -Dirs @($dir)
        if ($DryRun) {
            Write-Output "[DRY-RUN] Would delete PHP directory: $dir"
        } else {
            Write-Output "Removing PHP directory: $dir ..."
            Remove-Item -LiteralPath $dir -Recurse -Force
            Write-Output "Removed PHP directory: $dir"
        }
        exit 0
    }

    'Node' {
        $code = 0
        if (-not [string]::IsNullOrWhiteSpace($ProductCode)) {
            $code = Invoke-ProcessChecked -FilePath 'msiexec.exe' -Arguments "/x $ProductCode /qn /norestart"
        } elseif (-not [string]::IsNullOrWhiteSpace($UninstallString)) {
            $m = [regex]::Match($UninstallString, '(\{[0-9A-Fa-f-]{36}\})')
            if ($m.Success) {
                $code = Invoke-ProcessChecked -FilePath 'msiexec.exe' -Arguments "/x $($m.Groups[1].Value) /qn /norestart"
            } else {
                $parts = Split-CommandLine -Cmd $UninstallString
                $code = Invoke-ProcessChecked -FilePath $parts.FilePath -Arguments $parts.Arguments
            }
        } elseif (-not [string]::IsNullOrWhiteSpace($InstallLocation) -and (Test-SafeDeleteDirectory -PathStr $InstallLocation) -and (Test-Path -LiteralPath (Join-Path $InstallLocation 'node.exe'))) {
            Write-Output "No MSI entry found; removing Node.js folder directly: $InstallLocation"
            Invoke-RemoveFromPath -Dirs @($InstallLocation)
            if ($DryRun) {
                Write-Output "[DRY-RUN] Would delete Node.js directory: $InstallLocation"
            } else {
                Remove-Item -LiteralPath $InstallLocation -Recurse -Force
            }
            $code = 0
        } else {
            Write-Error 'No MSI ProductCode, UninstallString, or valid Node.js folder provided.'
            exit 2
        }

        if ($code -eq 1605) {
            Write-Output 'Node.js appears to be already uninstalled (msiexec 1605).'
            $code = 0
        }

        if ($code -eq 0 -or $code -eq 3010) {
            $nodeLoc = if ($InstallLocation) { $InstallLocation } else { 'C:\Program Files\nodejs' }
            if ($DryRun -or (-not (Test-Path -LiteralPath (Join-Path $nodeLoc 'node.exe')))) {
                Invoke-RemoveFromPath -Dirs @($nodeLoc)
            }
            Write-Output "Node.js uninstall completed (exit code $code)."
        } else {
            Write-Error "Node.js uninstall failed (exit code $code)."
        }
        exit $code
    }

    'Python' {
        $cmdLine = if (-not [string]::IsNullOrWhiteSpace($QuietUninstallString)) {
            $QuietUninstallString
        } elseif (-not [string]::IsNullOrWhiteSpace($UninstallString)) {
            $UninstallString
        } else {
            ''
        }

        if ([string]::IsNullOrWhiteSpace($cmdLine)) {
            if (-not [string]::IsNullOrWhiteSpace($InstallLocation) -and (Test-SafeDeleteDirectory -PathStr $InstallLocation) -and (Test-Path -LiteralPath (Join-Path $InstallLocation 'python.exe'))) {
                Write-Output "No registry uninstaller found; removing Python directory directly: $InstallLocation"
                $pyDir = $InstallLocation.TrimEnd('\')
                Invoke-RemoveFromPath -Dirs @($pyDir, (Join-Path $pyDir 'Scripts'))
                if ($DryRun) {
                    Write-Output "[DRY-RUN] Would delete Python directory: $pyDir"
                } else {
                    Remove-Item -LiteralPath $pyDir -Recurse -Force
                }
                exit 0
            }
            Write-Error 'No UninstallString or valid Python directory provided.'
            exit 2
        }

        $parts = Split-CommandLine -Cmd $cmdLine
        $args = $parts.Arguments
        if ($parts.FilePath -match 'msiexec(\.exe)?$') {
            if ($args -notmatch '(^|\s)/q') { $args = "$args /qn /norestart" }
        } else {
            if ($args -notmatch '/uninstall') { $args = "$args /uninstall" }
            if ($args -notmatch '/quiet') { $args = "$args /quiet" }
        }

        $code = Invoke-ProcessChecked -FilePath $parts.FilePath -Arguments $args.Trim()
        if ($code -eq 0 -or $code -eq 3010) {
            if (-not [string]::IsNullOrWhiteSpace($InstallLocation)) {
                $pyDir = $InstallLocation.TrimEnd('\')
                $pyScripts = Join-Path $pyDir 'Scripts'
                if ($DryRun -or (-not (Test-Path -LiteralPath (Join-Path $pyDir 'python.exe')))) {
                    Invoke-RemoveFromPath -Dirs @($pyDir, $pyScripts)
                }
            }
            Write-Output "Python uninstall completed (exit code $code)."
        } else {
            Write-Error "Python uninstall failed (exit code $code)."
        }
        exit $code
    }

    'MariaDB' {
        # Stop MariaDB service cleanly before MSI removal
        try {
            $svc = Get-Service -Name 'MariaDB' -ErrorAction SilentlyContinue
            if ($svc -and $svc.Status -ne 'Stopped') {
                if ($DryRun) {
                    Write-Output "[DRY-RUN] Would stop Windows service: MariaDB"
                } else {
                    Write-Output 'Stopping MariaDB Windows service...'
                    Stop-Service -Name 'MariaDB' -Force -ErrorAction SilentlyContinue
                }
            }
        } catch {}

        $code = 0
        if (-not [string]::IsNullOrWhiteSpace($ProductCode)) {
            $code = Invoke-ProcessChecked -FilePath 'msiexec.exe' -Arguments "/x $ProductCode /qn /norestart"
        } elseif (-not [string]::IsNullOrWhiteSpace($UninstallString)) {
            $m = [regex]::Match($UninstallString, '(\{[0-9A-Fa-f-]{36}\})')
            if ($m.Success) {
                $code = Invoke-ProcessChecked -FilePath 'msiexec.exe' -Arguments "/x $($m.Groups[1].Value) /qn /norestart"
            } else {
                $parts = Split-CommandLine -Cmd $UninstallString
                $code = Invoke-ProcessChecked -FilePath $parts.FilePath -Arguments $parts.Arguments
            }
        } else {
            Write-Error 'No MSI ProductCode or UninstallString provided for MariaDB.'
            exit 2
        }

        if ($code -eq 1605) {
            Write-Output 'MariaDB appears to be already uninstalled (msiexec 1605).'
            $code = 0
        }

        if ($code -eq 0 -or $code -eq 3010) {
            $pathTargets = @()
            if (-not [string]::IsNullOrWhiteSpace($BinDir)) { $pathTargets += $BinDir }
            if (-not [string]::IsNullOrWhiteSpace($InstallLocation)) { $pathTargets += (Join-Path $InstallLocation 'bin') }
            Invoke-RemoveFromPath -Dirs $pathTargets

            if ($RemoveData -and -not [string]::IsNullOrWhiteSpace($InstallLocation)) {
                $dataDir = Join-Path $InstallLocation 'data'
                if ((Test-SafeDeleteDirectory -PathStr $dataDir) -and (Test-Path -LiteralPath $dataDir)) {
                    if ($DryRun) {
                        Write-Output "[DRY-RUN] Would delete MariaDB data directory: $dataDir"
                    } else {
                        Write-Output "Removing MariaDB data directory: $dataDir ..."
                        Remove-Item -LiteralPath $dataDir -Recurse -Force -ErrorAction SilentlyContinue
                    }
                }
            }
            Write-Output "MariaDB uninstall completed (exit code $code)."
        } else {
            Write-Error "MariaDB uninstall failed (exit code $code)."
        }
        exit $code
    }

    'NSIS' {
        $loc = $InstallLocation.Trim().TrimEnd('\')
        $cmdLine = $UninstallString.Trim()
        if ([string]::IsNullOrWhiteSpace($cmdLine) -and -not [string]::IsNullOrWhiteSpace($loc)) {
            $candidateUninst = Join-Path $loc 'uninst-nsis.exe'
            if (Test-Path -LiteralPath $candidateUninst) {
                $cmdLine = "`"$candidateUninst`""
            }
        }

        $code = 0
        if (-not [string]::IsNullOrWhiteSpace($cmdLine)) {
            $parts = Split-CommandLine -Cmd $cmdLine
            $args = $parts.Arguments
            if ($args -notmatch '(^|\s)/S(\s|$)') {
                $args = "$args /S".Trim()
            }
            if (-not [string]::IsNullOrWhiteSpace($loc) -and ($args -notmatch '_\?=')) {
                $args = "$args _?=$loc".Trim()
            }
            $code = Invoke-ProcessChecked -FilePath $parts.FilePath -Arguments $args

            if ($code -eq 0 -and -not [string]::IsNullOrWhiteSpace($loc) -and (Test-SafeDeleteDirectory -PathStr $loc)) {
                # When using _?= with NSIS uninstaller, uninst-nsis.exe cannot delete itself; clean up leftover uninstaller if makensis.exe is gone
                $leftoverUninst = Join-Path $loc 'uninst-nsis.exe'
                if (-not $DryRun -and (Test-Path -LiteralPath $leftoverUninst) -and (-not (Test-Path -LiteralPath (Join-Path $loc 'makensis.exe')))) {
                    Remove-Item -LiteralPath $leftoverUninst -Force -ErrorAction SilentlyContinue
                    try {
                        if ((Get-ChildItem -LiteralPath $loc -Force -ErrorAction SilentlyContinue | Measure-Object).Count -eq 0) {
                            Remove-Item -LiteralPath $loc -Force -ErrorAction SilentlyContinue
                        }
                    } catch {}
                }
            }
        } elseif (-not [string]::IsNullOrWhiteSpace($loc) -and (Test-SafeDeleteDirectory -PathStr $loc) -and (Test-Path -LiteralPath (Join-Path $loc 'makensis.exe'))) {
            Write-Output "No uninst-nsis.exe found; removing NSIS folder directly: $loc"
            if ($DryRun) {
                Write-Output "[DRY-RUN] Would delete NSIS directory: $loc"
            } else {
                Remove-Item -LiteralPath $loc -Recurse -Force
            }
            $code = 0
        } else {
            Write-Error 'No NSIS UninstallString or valid NSIS directory (containing makensis.exe) provided.'
            exit 2
        }

        if ($code -eq 0 -or $code -eq 3010) {
            if (-not [string]::IsNullOrWhiteSpace($loc)) {
                if ($DryRun -or (-not (Test-Path -LiteralPath (Join-Path $loc 'makensis.exe')))) {
                    Invoke-RemoveFromPath -Dirs @($loc)
                }
            }
            Write-Output "NSIS uninstall completed (exit code $code)."
        } else {
            Write-Error "NSIS uninstall failed (exit code $code)."
        }
        exit $code
    }
}
