<#
.SYNOPSIS
    Installs selected Android build dependencies on Windows x64:
      - Eclipse Temurin JDK zip -> extracts to JdkDir, sets System JAVA_HOME + PATH
      - Android Command-Line Tools zip -> extracts to <SdkDir>\cmdline-tools\latest,
        sets System ANDROID_HOME + ANDROID_SDK_ROOT + PATH
      - Android SDK packages via sdkmanager.bat (platform-tools, platforms;android-XX, build-tools;XX.Y.Z)
        with automatic license acceptance + platform-tools added to System PATH.
#>
[CmdletBinding()]
param(
    [switch]$InstallJdk,
    [string]$JdkUrl = '',
    [string]$JdkSha256 = '',
    [string]$JdkDir = 'C:\Android\jdk-17',

    [switch]$InstallCmdlineTools,
    [string]$CmdlineUrl = '',
    [string]$CmdlineChecksum = '',
    [string]$CmdlineChecksumType = 'sha1',
    [string]$SdkDir = 'C:\Android\sdk',

    [switch]$InstallPlatformTools,
    [string]$PlatformPackage = '',
    [string]$BuildToolsPackage = '',

    [Parameter(Mandatory = $true)]
    [string]$TempDir
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$downloadScript = Join-Path $PSScriptRoot 'download-file.ps1'
$addToPathScript = Join-Path $PSScriptRoot 'add-to-path.ps1'
$setEnvScript = Join-Path $PSScriptRoot 'set-env-var.ps1'

function Expand-ZipSafe {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ZipPath,
        [Parameter(Mandatory = $true)]
        [string]$TargetDir,
        [switch]$StripSingleTopDir
    )

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    if (-not (Test-Path -LiteralPath $TargetDir)) {
        New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null
    }

    $fullTarget = [System.IO.Path]::GetFullPath($TargetDir)
    if (-not $fullTarget.EndsWith([System.IO.Path]::DirectorySeparatorChar)) {
        $fullTarget += [System.IO.Path]::DirectorySeparatorChar
    }

    $archive = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        $prefixToStrip = ''
        if ($StripSingleTopDir) {
            $topDirs = @{}
            $hasRootFiles = $false
            foreach ($entry in $archive.Entries) {
                $norm = $entry.FullName -replace '\\', '/'
                $slashIdx = $norm.IndexOf('/')
                if ($slashIdx -le 0) {
                    if (-not [string]::IsNullOrWhiteSpace($norm)) {
                        $hasRootFiles = $true
                        break
                    }
                } else {
                    $topDirs[$norm.Substring(0, $slashIdx)] = $true
                }
            }
            if (-not $hasRootFiles -and $topDirs.Count -eq 1) {
                $onlyTop = @($topDirs.Keys)[0]
                $prefixToStrip = "$onlyTop/"
            }
        }

        foreach ($entry in $archive.Entries) {
            $rel = $entry.FullName -replace '\\', '/'
            if ($prefixToStrip -and $rel.StartsWith($prefixToStrip, [System.StringComparison]::OrdinalIgnoreCase)) {
                $rel = $rel.Substring($prefixToStrip.Length)
            }
            if ([string]::IsNullOrWhiteSpace($rel)) { continue }

            $destPath = [System.IO.Path]::GetFullPath((Join-Path $TargetDir ($rel -replace '/', '\')))
            if (-not $destPath.StartsWith($fullTarget, [System.StringComparison]::OrdinalIgnoreCase)) {
                throw "Blocked unsafe archive entry: $($entry.FullName)"
            }

            if ($rel.EndsWith('/')) {
                if (-not (Test-Path -LiteralPath $destPath)) {
                    New-Item -ItemType Directory -Path $destPath -Force | Out-Null
                }
            } else {
                $entryDir = Split-Path -Parent $destPath
                if ($entryDir -and -not (Test-Path -LiteralPath $entryDir)) {
                    New-Item -ItemType Directory -Path $entryDir -Force | Out-Null
                }
                [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $destPath, $true)
            }
        }
    } finally {
        $archive.Dispose()
    }
}

function Resolve-JavaHomeForSdkManager {
    param([string]$PreferredDir)

    $candidates = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrWhiteSpace($PreferredDir)) { $candidates.Add($PreferredDir.Trim().TrimEnd('\')) }
    if (-not [string]::IsNullOrWhiteSpace($env:JAVA_HOME)) { $candidates.Add($env:JAVA_HOME.Trim().TrimEnd('\')) }

    foreach ($hive in @([Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryHive]::CurrentUser)) {
        try {
            $sub = if ($hive -eq [Microsoft.Win32.RegistryHive]::LocalMachine) {
                'SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
            } else {
                'Environment'
            }
            $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey($hive, [Microsoft.Win32.RegistryView]::Registry64)
            try {
                $k = $base.OpenSubKey($sub, $false)
                if ($k) {
                    try {
                        $val = [string]$k.GetValue('JAVA_HOME', '')
                        if (-not [string]::IsNullOrWhiteSpace($val)) { $candidates.Add($val.Trim().TrimEnd('\')) }
                    } finally { $k.Dispose() }
                }
            } finally { $base.Dispose() }
        } catch {}
    }

    $javaCmd = Get-Command java.exe -ErrorAction SilentlyContinue
    if ($javaCmd -and $javaCmd.Source) {
        $candidates.Add((Split-Path -Parent (Split-Path -Parent $javaCmd.Source)))
    }

    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath (Join-Path $c 'bin\java.exe'))) {
            return $c
        }
    }
    return ''
}

$JdkDir = $JdkDir.Trim().TrimEnd('\')
$SdkDir = $SdkDir.Trim().TrimEnd('\')

# ---------------------------------------------------------------------------
# 1. Eclipse Temurin JDK
# ---------------------------------------------------------------------------
if ($InstallJdk) {
    if ([string]::IsNullOrWhiteSpace($JdkUrl)) {
        Write-Error 'JdkUrl is required when -InstallJdk is specified.'
        exit 1
    }
    if ([string]::IsNullOrWhiteSpace($JdkDir)) {
        Write-Error 'JdkDir cannot be empty.'
        exit 1
    }

    Write-Output '============================================================'
    Write-Output "Installing Eclipse Temurin JDK to $JdkDir ..."
    $jdkZip = Join-Path $TempDir 'temurin-jdk.zip'
    & $downloadScript -Url $JdkUrl -OutFile $jdkZip -ExpectedSha256 $JdkSha256
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    Write-Output "Extracting JDK archive to $JdkDir ..."
    Expand-ZipSafe -ZipPath $jdkZip -TargetDir $JdkDir -StripSingleTopDir
    Remove-Item -LiteralPath $jdkZip -Force -ErrorAction SilentlyContinue

    $javaExe = Join-Path $JdkDir 'bin\java.exe'
    if (-not (Test-Path -LiteralPath $javaExe)) {
        Write-Error "JDK extraction completed, but bin\java.exe was not found in $JdkDir."
        exit 3
    }

    & $setEnvScript -Name 'JAVA_HOME' -Value $JdkDir
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    $jdkBin = Join-Path $JdkDir 'bin'
    & $addToPathScript -Directory $jdkBin
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    $env:JAVA_HOME = $JdkDir
    $env:PATH = "$jdkBin;$env:PATH"
    Write-Output "JDK installed successfully at $JdkDir."
}

# ---------------------------------------------------------------------------
# 2. Android SDK Command-Line Tools
# ---------------------------------------------------------------------------
if ($InstallCmdlineTools) {
    if ([string]::IsNullOrWhiteSpace($CmdlineUrl)) {
        Write-Error 'CmdlineUrl is required when -InstallCmdlineTools is specified.'
        exit 1
    }
    if ([string]::IsNullOrWhiteSpace($SdkDir)) {
        Write-Error 'SdkDir cannot be empty.'
        exit 1
    }

    Write-Output '============================================================'
    Write-Output "Installing Android SDK Command-Line Tools to $SdkDir\cmdline-tools\latest ..."
    $cmdZip = Join-Path $TempDir 'android-cmdline-tools.zip'

    $sha256Arg = ''
    $sha1Expected = ''
    if (-not [string]::IsNullOrWhiteSpace($CmdlineChecksum)) {
        $chkClean = $CmdlineChecksum.Trim().ToLowerInvariant()
        if ($CmdlineChecksumType -ieq 'sha256' -or $chkClean.Length -eq 64) {
            $sha256Arg = $chkClean
        } elseif ($CmdlineChecksumType -ieq 'sha1' -or $chkClean.Length -eq 40) {
            $sha1Expected = $chkClean
        }
    }

    & $downloadScript -Url $CmdlineUrl -OutFile $cmdZip -ExpectedSha256 $sha256Arg
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    if ($sha1Expected) {
        Write-Output 'Verifying SHA-1 checksum...'
        $actualSha1 = (Get-FileHash -LiteralPath $cmdZip -Algorithm SHA1).Hash.ToLowerInvariant()
        if ($actualSha1 -ne $sha1Expected) {
            Remove-Item -LiteralPath $cmdZip -Force -ErrorAction SilentlyContinue
            Write-Error "SHA-1 mismatch! Expected $sha1Expected, got $actualSha1."
            exit 2
        }
        Write-Output "SHA-1 verified: $actualSha1"
    }

    $cmdlineLatestDir = Join-Path $SdkDir 'cmdline-tools\latest'
    if (Test-Path -LiteralPath $cmdlineLatestDir) {
        Write-Output "Updating existing $cmdlineLatestDir ..."
        Remove-Item -LiteralPath $cmdlineLatestDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    Write-Output "Extracting command-line tools to $cmdlineLatestDir ..."
    Expand-ZipSafe -ZipPath $cmdZip -TargetDir $cmdlineLatestDir -StripSingleTopDir
    Remove-Item -LiteralPath $cmdZip -Force -ErrorAction SilentlyContinue

    $sdkManagerBat = Join-Path $cmdlineLatestDir 'bin\sdkmanager.bat'
    if (-not (Test-Path -LiteralPath $sdkManagerBat)) {
        Write-Error "Extraction completed, but sdkmanager.bat was not found at $sdkManagerBat."
        exit 4
    }

    & $setEnvScript -Name 'ANDROID_HOME' -Value $SdkDir
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    & $setEnvScript -Name 'ANDROID_SDK_ROOT' -Value $SdkDir
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    $cmdlineBin = Join-Path $cmdlineLatestDir 'bin'
    & $addToPathScript -Directory $cmdlineBin
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    $env:ANDROID_HOME = $SdkDir
    $env:ANDROID_SDK_ROOT = $SdkDir
    Write-Output "Android Command-Line Tools installed successfully at $cmdlineLatestDir."
}

# ---------------------------------------------------------------------------
# 3. Android SDK Packages via sdkmanager.bat
# ---------------------------------------------------------------------------
$sdkPackages = New-Object System.Collections.Generic.List[string]
if ($InstallPlatformTools) { $sdkPackages.Add('platform-tools') }
if (-not [string]::IsNullOrWhiteSpace($PlatformPackage)) { $sdkPackages.Add($PlatformPackage.Trim()) }
if (-not [string]::IsNullOrWhiteSpace($BuildToolsPackage)) { $sdkPackages.Add($BuildToolsPackage.Trim()) }

if ($sdkPackages.Count -gt 0) {
    Write-Output '============================================================'
    Write-Output "Installing Android SDK packages: $($sdkPackages -join ', ') ..."

    $sdkManagerBat = Join-Path $SdkDir 'cmdline-tools\latest\bin\sdkmanager.bat'
    if (-not (Test-Path -LiteralPath $sdkManagerBat)) {
        Write-Error "sdkmanager.bat not found at $sdkManagerBat. Enable Android SDK Command-Line Tools first."
        exit 5
    }

    $resolvedJavaHome = Resolve-JavaHomeForSdkManager -PreferredDir $JdkDir
    if ([string]::IsNullOrWhiteSpace($resolvedJavaHome)) {
        Write-Error 'No JDK found for sdkmanager.bat. Enable Eclipse Temurin JDK or set JAVA_HOME.'
        exit 6
    }

    $env:JAVA_HOME = $resolvedJavaHome
    $env:ANDROID_HOME = $SdkDir
    $env:ANDROID_SDK_ROOT = $SdkDir
    $env:PATH = "$(Join-Path $resolvedJavaHome 'bin');$env:PATH"
    Write-Output "Using JAVA_HOME=$resolvedJavaHome"

    # Accept Android SDK licenses non-interactively
    Write-Output 'Accepting Android SDK licenses...'
    $licCmd = "(for /L %i in (1,1,40) do @echo y) | `"$sdkManagerBat`" --sdk_root=`"$SdkDir`" --licenses"
    & cmd.exe /d /c $licCmd 2>&1 | ForEach-Object {
        $line = [string]$_
        if ($line -and $line -notmatch '^\s*Accept\?\s*\(y/N\):?\s*$') {
            Write-Output $line
        }
    }

    # Install requested SDK packages
    $quotedPkgs = ($sdkPackages | ForEach-Object { "`"$_`"" }) -join ' '
    Write-Output "Running sdkmanager --sdk_root=`"$SdkDir`" $quotedPkgs ..."
    $instCmd = "(for /L %i in (1,1,20) do @echo y) | `"$sdkManagerBat`" --sdk_root=`"$SdkDir`" $quotedPkgs"
    & cmd.exe /d /c $instCmd 2>&1 | ForEach-Object {
        $line = [string]$_
        if (-not [string]::IsNullOrWhiteSpace($line)) {
            Write-Output $line
        }
    }
    if ($LASTEXITCODE -ne 0) {
        Write-Error "sdkmanager exited with code $LASTEXITCODE."
        exit $LASTEXITCODE
    }

    if ($InstallPlatformTools) {
        $ptDir = Join-Path $SdkDir 'platform-tools'
        if (Test-Path -LiteralPath $ptDir) {
            & $addToPathScript -Directory $ptDir
            if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        }
    }

    Write-Output 'Android SDK packages installed successfully.'
}

Write-Output 'Android dependencies installation completed.'
exit 0
