<#
.SYNOPSIS
    Detects installed PHP, Node.js, Python, MariaDB, and NSIS runtimes on Windows x64
    and writes an INI file for DevRuntimeUninstaller.exe (or JSON via -Json).
#>
[CmdletBinding()]
param(
    [string]$OutputIni = '',
    [switch]$Json
)

$ErrorActionPreference = 'Stop'

function Get-UninstallEntries {
    $results = New-Object System.Collections.Generic.List[object]
    $views = @(
        @{ Hive = [Microsoft.Win32.RegistryHive]::LocalMachine; View = [Microsoft.Win32.RegistryView]::Registry64; Scope = 'HKLM64' },
        @{ Hive = [Microsoft.Win32.RegistryHive]::LocalMachine; View = [Microsoft.Win32.RegistryView]::Registry32; Scope = 'HKLM32' },
        @{ Hive = [Microsoft.Win32.RegistryHive]::CurrentUser;  View = [Microsoft.Win32.RegistryView]::Registry64; Scope = 'HKCU64' },
        @{ Hive = [Microsoft.Win32.RegistryHive]::CurrentUser;  View = [Microsoft.Win32.RegistryView]::Registry32; Scope = 'HKCU32' }
    )
    $subPath = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'

    foreach ($v in $views) {
        $baseKey = $null
        $uninstKey = $null
        try {
            $baseKey = [Microsoft.Win32.RegistryKey]::OpenBaseKey($v.Hive, $v.View)
            $uninstKey = $baseKey.OpenSubKey($subPath, $false)
            if (-not $uninstKey) { continue }

            foreach ($name in $uninstKey.GetSubKeyNames()) {
                $itemKey = $null
                try {
                    $itemKey = $uninstKey.OpenSubKey($name, $false)
                    if (-not $itemKey) { continue }
                    $displayName = [string]$itemKey.GetValue('DisplayName', '')
                    if ([string]::IsNullOrWhiteSpace($displayName)) { continue }

                    $results.Add([pscustomobject]@{
                        KeyName              = $name
                        Scope                = $v.Scope
                        DisplayName          = $displayName.Trim()
                        DisplayVersion       = ([string]$itemKey.GetValue('DisplayVersion', '')).Trim()
                        Publisher            = ([string]$itemKey.GetValue('Publisher', '')).Trim()
                        InstallLocation      = ([string]$itemKey.GetValue('InstallLocation', '')).Trim().TrimEnd('\')
                        UninstallString      = ([string]$itemKey.GetValue('UninstallString', '')).Trim()
                        QuietUninstallString = ([string]$itemKey.GetValue('QuietUninstallString', '')).Trim()
                        BundleVersion        = ([string]$itemKey.GetValue('BundleVersion', '')).Trim()
                        WindowsInstaller     = [int]$itemKey.GetValue('WindowsInstaller', 0)
                        SystemComponent      = [int]$itemKey.GetValue('SystemComponent', 0)
                    })
                } finally {
                    if ($itemKey) { $itemKey.Dispose() }
                }
            }
        } catch {
            # Ignore inaccessible hives
        } finally {
            if ($uninstKey) { $uninstKey.Dispose() }
            if ($baseKey) { $baseKey.Dispose() }
        }
    }
    return $results
}

function Get-MachinePathEntries {
    $hklm = $null
    $envKey = $null
    try {
        $hklm = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
            [Microsoft.Win32.RegistryHive]::LocalMachine,
            [Microsoft.Win32.RegistryView]::Registry64
        )
        $envKey = $hklm.OpenSubKey('SYSTEM\CurrentControlSet\Control\Session Manager\Environment', $false)
        if (-not $envKey) { return @() }
        $raw = [string]$envKey.GetValue('Path', '')
        return @($raw -split ';' | ForEach-Object { $_.Trim().TrimEnd('\') } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    } catch {
        return @()
    } finally {
        if ($envKey) { $envKey.Dispose() }
        if ($hklm) { $hklm.Dispose() }
    }
}

function Get-PhpVersionFromDir {
    param([string]$Dir)
    $phpExe = Join-Path $Dir 'php.exe'
    if (-not (Test-Path -LiteralPath $phpExe)) { return '' }
    try {
        $verInfo = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($phpExe)
        if (-not [string]::IsNullOrWhiteSpace($verInfo.ProductVersion)) {
            $m = [regex]::Match($verInfo.ProductVersion, '(\d+\.\d+\.\d+)')
            if ($m.Success) { return $m.Groups[1].Value }
            return $verInfo.ProductVersion.Trim()
        }
        if (-not [string]::IsNullOrWhiteSpace($verInfo.FileVersion)) {
            return $verInfo.FileVersion.Trim()
        }
    } catch {}
    return 'unknown'
}

function Detect-Php {
    $candidates = New-Object System.Collections.Generic.List[string]
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    $addCandidate = {
        param([string]$PathStr)
        if ([string]::IsNullOrWhiteSpace($PathStr)) { return }
        $norm = $PathStr.Trim().TrimEnd('\')
        if ($seen.Add($norm)) {
            $candidates.Add($norm)
        }
    }

    # 1. Machine PATH entries containing php.exe
    foreach ($p in (Get-MachinePathEntries)) {
        if (Test-Path -LiteralPath (Join-Path $p 'php.exe')) {
            & $addCandidate $p
        }
    }

    # 2. Standard installer extraction folders: C:\php, C:\php-*, C:\Program Files\php*
    foreach ($root in @('C:\', 'C:\Program Files')) {
        if (Test-Path -LiteralPath $root) {
            try {
                Get-ChildItem -LiteralPath $root -Directory -Filter 'php*' -ErrorAction SilentlyContinue | ForEach-Object {
                    if (Test-Path -LiteralPath (Join-Path $_.FullName 'php.exe')) {
                        & $addCandidate $_.FullName
                    }
                }
            } catch {}
        }
    }

    $found = New-Object System.Collections.Generic.List[object]
    foreach ($dir in $candidates) {
        $ver = Get-PhpVersionFromDir -Dir $dir
        $branch = ''
        $bm = [regex]::Match($ver, '^(\d+\.\d+)')
        if ($bm.Success) { $branch = $bm.Groups[1].Value }
        $found.Add([pscustomobject]@{
            Version = $ver
            Branch  = $branch
            Dir     = $dir
            Label   = "PHP $ver ($dir)"
        })
    }
    return $found
}

function Detect-Node {
    param($Entries)
    $found = New-Object System.Collections.Generic.List[object]
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($e in $Entries) {
        if ($e.SystemComponent -eq 1) { continue }
        if ($e.DisplayName -match '^Node\.js(\s|$)') {
            $dedup = "$($e.KeyName)|$($e.DisplayVersion)"
            if (-not $seen.Add($dedup)) { continue }

            $productCode = ''
            if ($e.KeyName -match '^\{[0-9A-Fa-f-]{36}\}$') {
                $productCode = $e.KeyName
            } elseif ($e.UninstallString -match '(\{[0-9A-Fa-f-]{36}\})') {
                $productCode = $Matches[1]
            }

            $loc = $e.InstallLocation
            if ([string]::IsNullOrWhiteSpace($loc) -and (Test-Path -LiteralPath 'C:\Program Files\nodejs')) {
                $loc = 'C:\Program Files\nodejs'
            }

            $ver = if ($e.DisplayVersion) { $e.DisplayVersion } else { 'installed' }
            $found.Add([pscustomobject]@{
                DisplayName     = $e.DisplayName
                Version         = $ver
                ProductCode     = $productCode
                UninstallString = $e.UninstallString
                InstallLocation = $loc
                Label           = "$($e.DisplayName) $ver"
            })
        }
    }

    # Disk fallback if Node.js exists in standard folder without a visible Uninstall entry
    if ($found.Count -eq 0) {
        $defaultNodeDir = 'C:\Program Files\nodejs'
        $nodeExe = Join-Path $defaultNodeDir 'node.exe'
        if (Test-Path -LiteralPath $nodeExe) {
            $ver = 'installed'
            try {
                $vi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($nodeExe)
                if ($vi.ProductVersion) { $ver = $vi.ProductVersion.Trim() }
            } catch {}
            $found.Add([pscustomobject]@{
                DisplayName     = 'Node.js'
                Version         = $ver
                ProductCode     = ''
                UninstallString = ''
                InstallLocation = $defaultNodeDir
                Label           = "Node.js $ver ($defaultNodeDir)"
            })
        }
    }
    return $found
}

function Detect-Python {
    param($Entries)
    $found = New-Object System.Collections.Generic.List[object]
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    # Prefer Python Burn bundles (DisplayName like "Python 3.14.2 (64-bit)" with QuietUninstallString or BundleVersion)
    foreach ($e in $Entries) {
        if ($e.SystemComponent -eq 1) { continue }
        if ($e.DisplayName -notmatch '^Python\s+(\d+\.\d+(?:\.\d+)?)\b') { continue }
        if ($e.DisplayName -match 'Launcher|Core Interpreter|Development Libraries|Executables|Standard Library|Test Suite|Documentation|pip|Tcl/Tk|Utility Scripts|Add to Path') {
            continue
        }

        $ver = if ($e.DisplayVersion) { $e.DisplayVersion } else { $Matches[1] }
        $branch = ''
        $bm = [regex]::Match($ver, '^(\d+\.\d+)')
        if ($bm.Success) { $branch = $bm.Groups[1].Value }

        $dedup = "$($e.DisplayName)|$ver|$($e.Scope)"
        if (-not $seen.Add($dedup)) { continue }

        $quietCmd = $e.QuietUninstallString
        $uninstCmd = $e.UninstallString
        if ([string]::IsNullOrWhiteSpace($quietCmd) -and [string]::IsNullOrWhiteSpace($uninstCmd)) {
            continue
        }

        $found.Add([pscustomobject]@{
            DisplayName          = $e.DisplayName
            Version              = $ver
            Branch               = $branch
            Scope                = $e.Scope
            QuietUninstallString = $quietCmd
            UninstallString      = $uninstCmd
            InstallLocation      = $e.InstallLocation
            Label                = "$($e.DisplayName) [$($e.Scope)]"
        })
    }

    # Disk fallback for All-Users Python folders (C:\Program Files\Python3*) if registry entries weren't visible
    if ($found.Count -eq 0 -and (Test-Path -LiteralPath 'C:\Program Files')) {
        try {
            Get-ChildItem -LiteralPath 'C:\Program Files' -Directory -Filter 'Python3*' -ErrorAction SilentlyContinue | ForEach-Object {
                $pyExe = Join-Path $_.FullName 'python.exe'
                if (Test-Path -LiteralPath $pyExe) {
                    $ver = 'installed'
                    $branch = ''
                    try {
                        $vi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($pyExe)
                        if ($vi.ProductVersion) {
                            $m = [regex]::Match($vi.ProductVersion, '(\d+\.\d+\.\d+)')
                            $ver = if ($m.Success) { $m.Groups[1].Value } else { $vi.ProductVersion.Trim() }
                        }
                    } catch {}
                    $bm = [regex]::Match($ver, '^(\d+\.\d+)')
                    if ($bm.Success) { $branch = $bm.Groups[1].Value }
                    $found.Add([pscustomobject]@{
                        DisplayName          = "Python $ver (64-bit)"
                        Version              = $ver
                        Branch               = $branch
                        Scope                = 'Disk'
                        QuietUninstallString = ''
                        UninstallString      = ''
                        InstallLocation      = $_.FullName
                        Label                = "Python $ver ($($_.FullName))"
                    })
                }
            }
        } catch {}
    }
    return $found
}

function Detect-MariaDB {
    param($Entries)
    $found = New-Object System.Collections.Generic.List[object]
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($e in $Entries) {
        if ($e.SystemComponent -eq 1) { continue }
        if ($e.DisplayName -notmatch '^MariaDB\s+(\d+\.\d+)') { continue }

        $branch = $Matches[1]
        $ver = if ($e.DisplayVersion) { $e.DisplayVersion } else { $branch }
        $dedup = "$($e.KeyName)|$ver"
        if (-not $seen.Add($dedup)) { continue }

        $productCode = ''
        if ($e.KeyName -match '^\{[0-9A-Fa-f-]{36}\}$') {
            $productCode = $e.KeyName
        } elseif ($e.UninstallString -match '(\{[0-9A-Fa-f-]{36}\})') {
            $productCode = $Matches[1]
        }

        $loc = $e.InstallLocation
        if ([string]::IsNullOrWhiteSpace($loc)) {
            $candidateLoc = "C:\Program Files\MariaDB $branch"
            if (Test-Path -LiteralPath $candidateLoc) {
                $loc = $candidateLoc
            }
        }
        $binDir = if ($loc) { Join-Path $loc 'bin' } else { "C:\Program Files\MariaDB $branch\bin" }

        $found.Add([pscustomobject]@{
            DisplayName     = $e.DisplayName
            Version         = $ver
            Branch          = $branch
            ProductCode     = $productCode
            UninstallString = $e.UninstallString
            InstallLocation = $loc
            BinDir          = $binDir
            Label           = "$($e.DisplayName)"
        })
    }
    return $found
}

function Detect-Nsis {
    param($Entries)
    $found = New-Object System.Collections.Generic.List[object]
    $seenDirs = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    $resolveRegNsisDir = {
        foreach ($spec in @(
            @{ Hive = [Microsoft.Win32.RegistryHive]::LocalMachine; View = [Microsoft.Win32.RegistryView]::Registry32 },
            @{ Hive = [Microsoft.Win32.RegistryHive]::LocalMachine; View = [Microsoft.Win32.RegistryView]::Registry64 },
            @{ Hive = [Microsoft.Win32.RegistryHive]::CurrentUser;  View = [Microsoft.Win32.RegistryView]::Registry32 },
            @{ Hive = [Microsoft.Win32.RegistryHive]::CurrentUser;  View = [Microsoft.Win32.RegistryView]::Registry64 }
        )) {
            $b = $null; $k = $null
            try {
                $b = [Microsoft.Win32.RegistryKey]::OpenBaseKey($spec.Hive, $spec.View)
                $k = $b.OpenSubKey('SOFTWARE\NSIS', $false)
                if ($k) {
                    $val = ([string]$k.GetValue('', '')).Trim().TrimEnd('\')
                    if (-not [string]::IsNullOrWhiteSpace($val) -and (Test-Path -LiteralPath (Join-Path $val 'makensis.exe'))) {
                        return $val
                    }
                }
            } catch {} finally {
                if ($k) { $k.Dispose() }
                if ($b) { $b.Dispose() }
            }
        }
        return ''
    }

    $regDefaultDir = & $resolveRegNsisDir

    # 1. Registry Uninstall entries (NSIS / Nullsoft Install System)
    foreach ($e in $Entries) {
        if ($e.SystemComponent -eq 1) { continue }
        if ($e.DisplayName -notmatch '^(NSIS|Nullsoft Install System)(\s|$)' -and $e.KeyName -ine 'NSIS') { continue }

        $loc = $e.InstallLocation
        if ([string]::IsNullOrWhiteSpace($loc) -and -not [string]::IsNullOrWhiteSpace($e.UninstallString)) {
            $uClean = $e.UninstallString.Trim('"')
            if ($uClean -match '^(.+?\\uninst-nsis\.exe)') {
                $loc = Split-Path -Parent $Matches[1]
            }
        }
        if ([string]::IsNullOrWhiteSpace($loc) -and $regDefaultDir) {
            $loc = $regDefaultDir
        }
        if ([string]::IsNullOrWhiteSpace($loc) -and (Test-Path -LiteralPath 'C:\Program Files (x86)\NSIS\makensis.exe')) {
            $loc = 'C:\Program Files (x86)\NSIS'
        }

        $dedupKey = if ($loc) { $loc } else { "$($e.KeyName)|$($e.Scope)" }
        if (-not $seenDirs.Add($dedupKey)) { continue }

        $ver = if ($e.DisplayVersion) { $e.DisplayVersion } else { 'installed' }
        $label = if ($loc) { "$($e.DisplayName) $ver ($loc)" } else { "$($e.DisplayName) $ver" }
        $found.Add([pscustomobject]@{
            DisplayName     = $e.DisplayName
            Version         = $ver
            UninstallString = $e.UninstallString
            InstallLocation = $loc
            Label           = $label
        })
    }

    # 2. Disk / PATH / SOFTWARE\NSIS fallback
    $diskCandidates = New-Object System.Collections.Generic.List[string]
    if ($regDefaultDir) { $diskCandidates.Add($regDefaultDir) }
    foreach ($p in (Get-MachinePathEntries)) {
        if (Test-Path -LiteralPath (Join-Path $p 'makensis.exe')) {
            $diskCandidates.Add($p)
        }
    }
    foreach ($std in @(
        'C:\Program Files (x86)\NSIS',
        'C:\Program Files\NSIS',
        (Join-Path $env:LOCALAPPDATA 'Programs\NSIS')
    )) {
        if ($std -and (Test-Path -LiteralPath (Join-Path $std 'makensis.exe'))) {
            $diskCandidates.Add($std)
        }
    }

    foreach ($dir in $diskCandidates) {
        $norm = $dir.Trim().TrimEnd('\')
        if (-not $seenDirs.Add($norm)) { continue }

        $uninstExe = Join-Path $norm 'uninst-nsis.exe'
        $uninstStr = if (Test-Path -LiteralPath $uninstExe) { "`"$uninstExe`"" } else { '' }
        $ver = 'installed'
        foreach ($binName in @('NSIS.exe', 'makensis.exe', 'makensisw.exe')) {
            $binPath = Join-Path $norm $binName
            if (-not (Test-Path -LiteralPath $binPath)) { continue }
            try {
                $vi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($binPath)
                if (-not [string]::IsNullOrWhiteSpace($vi.ProductVersion)) {
                    $ver = $vi.ProductVersion.Trim()
                    break
                } elseif (-not [string]::IsNullOrWhiteSpace($vi.FileVersion)) {
                    $ver = $vi.FileVersion.Trim()
                    break
                }
            } catch {}
        }

        $found.Add([pscustomobject]@{
            DisplayName     = 'NSIS'
            Version         = $ver
            UninstallString = $uninstStr
            InstallLocation = $norm
            Label           = "NSIS $ver ($norm)"
        })
    }

    return $found
}

function Escape-IniValue {
    param([string]$Val)
    if ($null -eq $Val) { return '' }
    return ($Val -replace "[\r\n]+", ' ').Trim()
}

$entries = @(Get-UninstallEntries)
$phpList = @(Detect-Php)
$nodeList = @(Detect-Node -Entries $entries)
$pythonList = @(Detect-Python -Entries $entries)
$mariaList = @(Detect-MariaDB -Entries $entries)
$nsisList = @(Detect-Nsis -Entries $entries)

$mariaServicePresent = $false
try {
    $svc = Get-Service -Name 'MariaDB' -ErrorAction SilentlyContinue
    if ($svc) { $mariaServicePresent = $true }
} catch {}

if ($Json) {
    $payload = [ordered]@{
        php                   = @($phpList)
        node                  = @($nodeList)
        python                = @($pythonList)
        mariadb               = @($mariaList)
        mariadb_service_found = $mariaServicePresent
        nsis                  = @($nsisList)
    }
    Write-Output ($payload | ConvertTo-Json -Depth 5)
    exit 0
}

$lines = New-Object System.Collections.Generic.List[string]

$lines.Add('[PHP]')
$lines.Add("Count=$($phpList.Count)")
for ($i = 0; $i -lt $phpList.Count; $i++) {
    $p = $phpList[$i]
    $lines.Add("Version_$i=$(Escape-IniValue $p.Version)")
    $lines.Add("Branch_$i=$(Escape-IniValue $p.Branch)")
    $lines.Add("Dir_$i=$(Escape-IniValue $p.Dir)")
    $lines.Add("Label_$i=$(Escape-IniValue $p.Label)")
}
$lines.Add('')

$lines.Add('[Node]')
$lines.Add("Count=$($nodeList.Count)")
for ($i = 0; $i -lt $nodeList.Count; $i++) {
    $n = $nodeList[$i]
    $lines.Add("DisplayName_$i=$(Escape-IniValue $n.DisplayName)")
    $lines.Add("Version_$i=$(Escape-IniValue $n.Version)")
    $lines.Add("ProductCode_$i=$(Escape-IniValue $n.ProductCode)")
    $lines.Add("UninstallString_$i=$(Escape-IniValue $n.UninstallString)")
    $lines.Add("InstallLocation_$i=$(Escape-IniValue $n.InstallLocation)")
    $lines.Add("Label_$i=$(Escape-IniValue $n.Label)")
}
$lines.Add('')

$lines.Add('[Python]')
$lines.Add("Count=$($pythonList.Count)")
for ($i = 0; $i -lt $pythonList.Count; $i++) {
    $py = $pythonList[$i]
    $lines.Add("DisplayName_$i=$(Escape-IniValue $py.DisplayName)")
    $lines.Add("Version_$i=$(Escape-IniValue $py.Version)")
    $lines.Add("Branch_$i=$(Escape-IniValue $py.Branch)")
    $lines.Add("Scope_$i=$(Escape-IniValue $py.Scope)")
    $lines.Add("QuietUninstallString_$i=$(Escape-IniValue $py.QuietUninstallString)")
    $lines.Add("UninstallString_$i=$(Escape-IniValue $py.UninstallString)")
    $lines.Add("InstallLocation_$i=$(Escape-IniValue $py.InstallLocation)")
    $lines.Add("Label_$i=$(Escape-IniValue $py.Label)")
}
$lines.Add('')

$lines.Add('[MariaDB]')
$lines.Add("Count=$($mariaList.Count)")
$lines.Add("ServiceFound=$(if ($mariaServicePresent) { '1' } else { '0' })")
for ($i = 0; $i -lt $mariaList.Count; $i++) {
    $m = $mariaList[$i]
    $lines.Add("DisplayName_$i=$(Escape-IniValue $m.DisplayName)")
    $lines.Add("Version_$i=$(Escape-IniValue $m.Version)")
    $lines.Add("Branch_$i=$(Escape-IniValue $m.Branch)")
    $lines.Add("ProductCode_$i=$(Escape-IniValue $m.ProductCode)")
    $lines.Add("UninstallString_$i=$(Escape-IniValue $m.UninstallString)")
    $lines.Add("InstallLocation_$i=$(Escape-IniValue $m.InstallLocation)")
    $lines.Add("BinDir_$i=$(Escape-IniValue $m.BinDir)")
    $lines.Add("Label_$i=$(Escape-IniValue $m.Label)")
}
$lines.Add('')

$lines.Add('[NSIS]')
$lines.Add("Count=$($nsisList.Count)")
for ($i = 0; $i -lt $nsisList.Count; $i++) {
    $ns = $nsisList[$i]
    $lines.Add("DisplayName_$i=$(Escape-IniValue $ns.DisplayName)")
    $lines.Add("Version_$i=$(Escape-IniValue $ns.Version)")
    $lines.Add("UninstallString_$i=$(Escape-IniValue $ns.UninstallString)")
    $lines.Add("InstallLocation_$i=$(Escape-IniValue $ns.InstallLocation)")
    $lines.Add("Label_$i=$(Escape-IniValue $ns.Label)")
}

if (-not [string]::IsNullOrWhiteSpace($OutputIni)) {
    # Write UTF-16 LE (Unicode) so Unicode NSIS ReadINIStr reads paths reliably
    [System.IO.File]::WriteAllLines($OutputIni, $lines, [System.Text.Encoding]::Unicode)
    Write-Output "Detected: $($phpList.Count) PHP, $($nodeList.Count) Node.js, $($pythonList.Count) Python, $($mariaList.Count) MariaDB, $($nsisList.Count) NSIS."
} else {
    $lines | ForEach-Object { Write-Output $_ }
}

exit 0
