<#
.SYNOPSIS
    Offline scanner that detects installed Android build dependencies on Windows x64:
      1. JDKs (JAVA_HOME, C:\Android\jdk-*, Program Files\Eclipse Adoptium, Java, Microsoft, PATH)
      2. Android SDKs (ANDROID_HOME, ANDROID_SDK_ROOT, C:\Android\sdk, %LOCALAPPDATA%\Android\Sdk)
      3. Gradle user cache (GRADLE_USER_HOME or %USERPROFILE%\.gradle)
    Writes an ASCII INI file (no BOM) for NSIS ReadINIStr.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$OutputIni
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$lines = New-Object System.Collections.Generic.List[string]

function Add-IniLine {
    param([string]$Text)
    $lines.Add($Text)
}

function Sanitize-IniValue {
    param([string]$Value)
    if ($null -eq $Value) { return '' }
    return ($Value -replace '[\r\n]+', ' ').Trim()
}

function Normalize-PathKey {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    return $Path.Trim().TrimEnd('\').ToLowerInvariant()
}

function Get-RegistryEnvValue {
    param(
        [Microsoft.Win32.RegistryHive]$Hive,
        [string]$SubKey,
        [string]$Name
    )
    try {
        $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey($Hive, [Microsoft.Win32.RegistryView]::Registry64)
        try {
            $k = $base.OpenSubKey($SubKey, $false)
            if ($k) {
                try {
                    return [string]$k.GetValue($Name, '')
                } finally {
                    $k.Dispose()
                }
            }
        } finally {
            $base.Dispose()
        }
    } catch {}
    return ''
}

function Get-JdkVersionFromDir {
    param([string]$Dir)
    $releaseFile = Join-Path $Dir 'release'
    if (Test-Path -LiteralPath $releaseFile) {
        try {
            $content = Get-Content -LiteralPath $releaseFile -Raw -ErrorAction SilentlyContinue
            if ($content -match 'JAVA_VERSION="([^"]+)"') {
                return $Matches[1].Trim()
            }
        } catch {}
    }
    $javaExe = Join-Path $Dir 'bin\java.exe'
    if (Test-Path -LiteralPath $javaExe) {
        try {
            $out = & $javaExe -version 2>&1 | Out-String
            if ($out -match 'version\s+"([^"]+)"') {
                return $Matches[1].Trim()
            }
        } catch {}
    }
    return 'unknown'
}

# Collect Uninstall registry entries to check if a JDK was MSI-installed
$msiProducts = @()
$uninstallPaths = @(
    @{ Hive = [Microsoft.Win32.RegistryHive]::LocalMachine; View = [Microsoft.Win32.RegistryView]::Registry64; Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall' },
    @{ Hive = [Microsoft.Win32.RegistryHive]::LocalMachine; View = [Microsoft.Win32.RegistryView]::Registry32; Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall' }
)
foreach ($up in $uninstallPaths) {
    try {
        $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey($up.Hive, $up.View)
        try {
            $root = $base.OpenSubKey($up.Path, $false)
            if ($root) {
                try {
                    foreach ($subName in $root.GetSubKeyNames()) {
                        $sub = $root.OpenSubKey($subName, $false)
                        if (-not $sub) { continue }
                        try {
                            $dn = [string]$sub.GetValue('DisplayName', '')
                            if ($dn -match '(Temurin|Adoptium|OpenJDK|Java.*Development Kit|Microsoft Build of OpenJDK|Zulu|Corretto)') {
                                $msiProducts += [PSCustomObject]@{
                                    DisplayName     = $dn
                                    InstallLocation = [string]$sub.GetValue('InstallLocation', '')
                                    ProductCode     = if ($subName -match '^\{[0-9A-Fa-f-]+\}$') { $subName } else { '' }
                                }
                            }
                        } finally {
                            $sub.Dispose()
                        }
                    }
                } finally {
                    $root.Dispose()
                }
            }
        } finally {
            $base.Dispose()
        }
    } catch {}
}

# ---------------------------------------------------------------------------
# 1. Detect JDKs
# ---------------------------------------------------------------------------
$jdkCandidates = New-Object System.Collections.Generic.List[string]
$seenJdk = @{}

function Add-JdkCandidate {
    param([string]$Dir)
    if ([string]::IsNullOrWhiteSpace($Dir)) { return }
    $clean = $Dir.Trim().TrimEnd('\')
    if ([string]::IsNullOrWhiteSpace($clean)) { return }
    $key = Normalize-PathKey $clean
    if ($seenJdk.ContainsKey($key)) { return }
    if ((Test-Path -LiteralPath (Join-Path $clean 'bin\java.exe')) -and (Test-Path -LiteralPath (Join-Path $clean 'bin\javac.exe'))) {
        $seenJdk[$key] = $true
        $jdkCandidates.Add($clean)
    }
}

$machineJavaHome = Get-RegistryEnvValue -Hive LocalMachine -SubKey 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment' -Name 'JAVA_HOME'
$userJavaHome = Get-RegistryEnvValue -Hive CurrentUser -SubKey 'Environment' -Name 'JAVA_HOME'
Add-JdkCandidate $machineJavaHome
Add-JdkCandidate $userJavaHome
Add-JdkCandidate $env:JAVA_HOME

$jdkSearchRoots = @(
    'C:\Android',
    'C:\Program Files\Eclipse Adoptium',
    'C:\Program Files\Java',
    'C:\Program Files\Microsoft',
    'C:\Program Files\Zulu',
    'C:\Program Files\Amazon Corretto'
)
foreach ($root in $jdkSearchRoots) {
    if (Test-Path -LiteralPath $root) {
        Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue | ForEach-Object {
            Add-JdkCandidate $_.FullName
        }
    }
}

$javaCmd = Get-Command java.exe -ErrorAction SilentlyContinue
if ($javaCmd -and $javaCmd.Source) {
    $binDir = Split-Path -Parent $javaCmd.Source
    $homeDir = Split-Path -Parent $binDir
    Add-JdkCandidate $homeDir
}

$jdkDetected = @()
foreach ($dir in $jdkCandidates) {
    $ver = Get-JdkVersionFromDir -Dir $dir
    $prodCode = ''
    $dirNorm = Normalize-PathKey $dir
    foreach ($mp in $msiProducts) {
        if (-not [string]::IsNullOrWhiteSpace($mp.InstallLocation) -and (Normalize-PathKey $mp.InstallLocation) -eq $dirNorm) {
            $prodCode = $mp.ProductCode
            break
        }
    }
    $tag = if ($prodCode) { 'MSI' } else { 'Folder' }
    $jdkDetected += [PSCustomObject]@{
        Path        = $dir
        Version     = $ver
        ProductCode = $prodCode
        Label       = "JDK $ver [$tag] ($dir)"
    }
}

Add-IniLine '[JDK]'
Add-IniLine "Count=$($jdkDetected.Count)"
Add-IniLine "MachineJavaHome=$(Sanitize-IniValue $machineJavaHome)"
for ($i = 0; $i -lt $jdkDetected.Count; $i++) {
    $j = $jdkDetected[$i]
    Add-IniLine "Path_$i=$(Sanitize-IniValue $j.Path)"
    Add-IniLine "Version_$i=$(Sanitize-IniValue $j.Version)"
    Add-IniLine "ProductCode_$i=$(Sanitize-IniValue $j.ProductCode)"
    Add-IniLine "Label_$i=$(Sanitize-IniValue $j.Label)"
}

# ---------------------------------------------------------------------------
# 2. Detect Android SDKs
# ---------------------------------------------------------------------------
$sdkCandidates = New-Object System.Collections.Generic.List[string]
$seenSdk = @{}

function Test-IsAndroidSdkDir {
    param([string]$Dir)
    if (-not (Test-Path -LiteralPath $Dir -PathType Container)) { return $false }
    $markers = @('cmdline-tools', 'platform-tools', 'platforms', 'build-tools')
    foreach ($m in $markers) {
        if (Test-Path -LiteralPath (Join-Path $Dir $m) -PathType Container) {
            return $true
        }
    }
    return $false
}

function Add-SdkCandidate {
    param([string]$Dir)
    if ([string]::IsNullOrWhiteSpace($Dir)) { return }
    $clean = $Dir.Trim().TrimEnd('\')
    if ([string]::IsNullOrWhiteSpace($clean)) { return }
    $key = Normalize-PathKey $clean
    if ($seenSdk.ContainsKey($key)) { return }
    if (Test-IsAndroidSdkDir -Dir $clean) {
        $seenSdk[$key] = $true
        $sdkCandidates.Add($clean)
    }
}

$machineAndroidHome = Get-RegistryEnvValue -Hive LocalMachine -SubKey 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment' -Name 'ANDROID_HOME'
$machineSdkRoot = Get-RegistryEnvValue -Hive LocalMachine -SubKey 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment' -Name 'ANDROID_SDK_ROOT'
$userAndroidHome = Get-RegistryEnvValue -Hive CurrentUser -SubKey 'Environment' -Name 'ANDROID_HOME'
$userSdkRoot = Get-RegistryEnvValue -Hive CurrentUser -SubKey 'Environment' -Name 'ANDROID_SDK_ROOT'

Add-SdkCandidate $machineAndroidHome
Add-SdkCandidate $machineSdkRoot
Add-SdkCandidate $userAndroidHome
Add-SdkCandidate $userSdkRoot
Add-SdkCandidate $env:ANDROID_HOME
Add-SdkCandidate $env:ANDROID_SDK_ROOT
Add-SdkCandidate 'C:\Android\sdk'
if ($env:LOCALAPPDATA) {
    Add-SdkCandidate (Join-Path $env:LOCALAPPDATA 'Android\Sdk')
}

$sdkDetected = @()
foreach ($dir in $sdkCandidates) {
    $parts = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath (Join-Path $dir 'cmdline-tools\latest\bin\sdkmanager.bat')) {
        $parts.Add('cmdline-tools')
    } elseif (Test-Path -LiteralPath (Join-Path $dir 'cmdline-tools')) {
        $parts.Add('cmdline-tools')
    }
    if (Test-Path -LiteralPath (Join-Path $dir 'platform-tools\adb.exe')) {
        $parts.Add('platform-tools')
    }
    $platDir = Join-Path $dir 'platforms'
    if (Test-Path -LiteralPath $platDir) {
        $apis = @(Get-ChildItem -LiteralPath $platDir -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
        if ($apis.Count -gt 0) {
            $parts.Add(($apis -join ','))
        }
    }
    $btDir = Join-Path $dir 'build-tools'
    if (Test-Path -LiteralPath $btDir) {
        $bts = @(Get-ChildItem -LiteralPath $btDir -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
        if ($bts.Count -gt 0) {
            $parts.Add("build-tools $($bts -join ',')")
        }
    }
    $summary = if ($parts.Count -gt 0) { $parts -join '; ' } else { 'SDK folder' }
    $sdkDetected += [PSCustomObject]@{
        Path    = $dir
        Summary = $summary
        Label   = "$dir ($summary)"
    }
}

Add-IniLine '[SDK]'
Add-IniLine "Count=$($sdkDetected.Count)"
Add-IniLine "MachineAndroidHome=$(Sanitize-IniValue $machineAndroidHome)"
Add-IniLine "MachineAndroidSdkRoot=$(Sanitize-IniValue $machineSdkRoot)"
for ($i = 0; $i -lt $sdkDetected.Count; $i++) {
    $s = $sdkDetected[$i]
    Add-IniLine "Path_$i=$(Sanitize-IniValue $s.Path)"
    Add-IniLine "Summary_$i=$(Sanitize-IniValue $s.Summary)"
    Add-IniLine "Label_$i=$(Sanitize-IniValue $s.Label)"
}

# ---------------------------------------------------------------------------
# 3. Detect Gradle User Cache
# ---------------------------------------------------------------------------
$gradleDir = ''
if ($env:GRADLE_USER_HOME -and (Test-Path -LiteralPath $env:GRADLE_USER_HOME -PathType Container)) {
    $gradleDir = $env:GRADLE_USER_HOME.Trim().TrimEnd('\')
} elseif ($env:USERPROFILE) {
    $candidateGradle = Join-Path $env:USERPROFILE '.gradle'
    if (Test-Path -LiteralPath $candidateGradle -PathType Container) {
        $gradleDir = $candidateGradle
    }
}

Add-IniLine '[Gradle]'
Add-IniLine "Detected=$(if ($gradleDir) { 1 } else { 0 })"
Add-IniLine "Path=$(Sanitize-IniValue $gradleDir)"

$parentDir = Split-Path -Parent $OutputIni
if ($parentDir -and -not (Test-Path -LiteralPath $parentDir)) {
    New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
}
[System.IO.File]::WriteAllLines($OutputIni, $lines, [System.Text.Encoding]::ASCII)

exit 0
