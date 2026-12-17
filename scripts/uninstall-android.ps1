<#
.SYNOPSIS
    Cleanly removes selected Android build dependencies on Windows x64:
      - JDK (MSI uninstall if ProductCode provided, or verified folder removal + JAVA_HOME/PATH cleanup)
      - Android SDK (stops adb if running, verified SDK folder removal + ANDROID_HOME/ANDROID_SDK_ROOT/PATH cleanup)
      - Gradle user cache (optional, only when -PurgeGradle is passed, verified .gradle leaf name)
    Supports -DryRun for safe preview without modifying files, PATH, or registry.
#>
[CmdletBinding()]
param(
    [switch]$RemoveJdk,
    [string]$JdkDir = '',
    [string]$JdkProductCode = '',

    [switch]$RemoveSdk,
    [string]$SdkDir = '',

    [switch]$PurgeGradle,
    [string]$GradleDir = '',

    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$removePathScript = Join-Path $PSScriptRoot 'remove-from-path.ps1'
$setEnvScript = Join-Path $PSScriptRoot 'set-env-var.ps1'

function Test-IsSafeRemovalPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    $norm = $Path.Trim().TrimEnd('\')
    if ($norm.Length -lt 5) { return $false }
    if ($norm -match '^[A-Za-z]:$') { return $false }

    $blocked = @(
        $env:SystemRoot,
        $env:ProgramFiles,
        ${env:ProgramFiles(x86)},
        $env:USERPROFILE,
        'C:\Windows',
        'C:\Program Files',
        'C:\Program Files (x86)',
        'C:\Users',
        'C:\ProgramData'
    ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }

    foreach ($b in $blocked) {
        if ($norm -ieq $b.Trim().TrimEnd('\')) {
            return $false
        }
    }
    return $true
}

function Remove-EmptyAndroidRoot {
    param([string]$ChildDir)
    if ([string]::IsNullOrWhiteSpace($ChildDir)) { return }
    $parent = Split-Path -Parent ($ChildDir.Trim().TrimEnd('\'))
    if ($parent -ieq 'C:\Android' -and (Test-Path -LiteralPath $parent -PathType Container)) {
        $remaining = @(Get-ChildItem -LiteralPath $parent -Force -ErrorAction SilentlyContinue)
        if ($remaining.Count -eq 0) {
            if ($DryRun) {
                Write-Output "[DRY-RUN] Would remove empty folder $parent"
            } else {
                Remove-Item -LiteralPath $parent -Force -ErrorAction SilentlyContinue
                Write-Output "Removed empty folder $parent"
            }
        }
    }
}

$anyError = $false

# ---------------------------------------------------------------------------
# 1. Remove JDK
# ---------------------------------------------------------------------------
if ($RemoveJdk) {
    Write-Output '============================================================'
    $JdkDir = $JdkDir.Trim().TrimEnd('\')
    $JdkProductCode = $JdkProductCode.Trim()

    if ($JdkProductCode -match '^\{[0-9A-Fa-f-]+\}$') {
        if ($DryRun) {
            Write-Output "[DRY-RUN] Would run: msiexec /x $JdkProductCode /qn /norestart"
        } else {
            Write-Output "Uninstalling MSI JDK ($JdkProductCode)..."
            $proc = Start-Process -FilePath 'msiexec.exe' -ArgumentList "/x $JdkProductCode /qn /norestart" -Wait -PassThru
            if ($proc.ExitCode -ne 0 -and $proc.ExitCode -ne 3010 -and $proc.ExitCode -ne 1605) {
                Write-Output "ERROR: msiexec exited with code $($proc.ExitCode)."
                $anyError = $true
            } else {
                Write-Output 'MSI JDK uninstalled.'
            }
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($JdkDir)) {
        if (-not (Test-IsSafeRemovalPath -Path $JdkDir)) {
            Write-Output "ERROR: Blocked unsafe JDK removal path: $JdkDir"
            $anyError = $true
        } elseif (Test-Path -LiteralPath $JdkDir -PathType Container) {
            $javaExe = Join-Path $JdkDir 'bin\java.exe'
            if (-not (Test-Path -LiteralPath $javaExe)) {
                Write-Output "Skipping folder deletion of $JdkDir (bin\java.exe not found; safety guard)."
            } elseif ($DryRun) {
                Write-Output "[DRY-RUN] Would delete JDK folder: $JdkDir"
            } else {
                Write-Output "Deleting JDK folder $JdkDir ..."
                Remove-Item -LiteralPath $JdkDir -Recurse -Force
                Write-Output "Deleted $JdkDir."
            }
        } else {
            Write-Output "JDK folder already absent: $JdkDir"
        }

        $jdkBin = Join-Path $JdkDir 'bin'
        $pathArgs = @{ Directory = @($jdkBin, $JdkDir); DryRun = $DryRun.IsPresent }
        & $removePathScript @pathArgs

        & $setEnvScript -Name 'JAVA_HOME' -Remove -OnlyIfEquals $JdkDir -DryRun:$DryRun.IsPresent
        Remove-EmptyAndroidRoot -ChildDir $JdkDir
    }
}

# ---------------------------------------------------------------------------
# 2. Remove Android SDK
# ---------------------------------------------------------------------------
if ($RemoveSdk) {
    Write-Output '============================================================'
    $SdkDir = $SdkDir.Trim().TrimEnd('\')

    if ([string]::IsNullOrWhiteSpace($SdkDir)) {
        Write-Output 'No Android SDK directory specified; skipping.'
    } elseif (-not (Test-IsSafeRemovalPath -Path $SdkDir)) {
        Write-Output "ERROR: Blocked unsafe Android SDK removal path: $SdkDir"
        $anyError = $true
    } else {
        if (Test-Path -LiteralPath $SdkDir -PathType Container) {
            $isSdk = $false
            foreach ($m in @('cmdline-tools', 'platform-tools', 'platforms', 'build-tools', 'licenses')) {
                if (Test-Path -LiteralPath (Join-Path $SdkDir $m) -PathType Container) {
                    $isSdk = $true
                    break
                }
            }

            if (-not $isSdk) {
                Write-Output "ERROR: $SdkDir does not look like an Android SDK directory (no cmdline-tools/platform-tools/platforms/build-tools found)."
                $anyError = $true
            } elseif ($DryRun) {
                Write-Output "[DRY-RUN] Would stop adb.exe (if running) and delete Android SDK folder: $SdkDir"
            } else {
                $adbExe = Join-Path $SdkDir 'platform-tools\adb.exe'
                if (Test-Path -LiteralPath $adbExe) {
                    Write-Output 'Stopping adb server (if running)...'
                    try { & $adbExe kill-server 2>&1 | Out-Null } catch {}
                }
                Get-Process -Name 'adb' -ErrorAction SilentlyContinue | ForEach-Object {
                    try {
                        if ($_.Path -and $_.Path.StartsWith($SdkDir, [System.StringComparison]::OrdinalIgnoreCase)) {
                            Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue
                        }
                    } catch {}
                }

                Write-Output "Deleting Android SDK folder $SdkDir ..."
                Remove-Item -LiteralPath $SdkDir -Recurse -Force
                Write-Output "Deleted $SdkDir."
            }
        } else {
            Write-Output "Android SDK folder already absent: $SdkDir"
        }

        $sdkPathEntries = @(
            (Join-Path $SdkDir 'cmdline-tools\latest\bin'),
            (Join-Path $SdkDir 'platform-tools'),
            (Join-Path $SdkDir 'tools\bin'),
            (Join-Path $SdkDir 'emulator')
        )
        & $removePathScript -Directory $sdkPathEntries -DryRun:$DryRun.IsPresent
        & $setEnvScript -Name 'ANDROID_HOME' -Remove -OnlyIfEquals $SdkDir -DryRun:$DryRun.IsPresent
        & $setEnvScript -Name 'ANDROID_SDK_ROOT' -Remove -OnlyIfEquals $SdkDir -DryRun:$DryRun.IsPresent
        Remove-EmptyAndroidRoot -ChildDir $SdkDir
    }
}

# ---------------------------------------------------------------------------
# 3. Purge Gradle User Cache (explicit opt-in only)
# ---------------------------------------------------------------------------
if ($PurgeGradle) {
    Write-Output '============================================================'
    $GradleDir = $GradleDir.Trim().TrimEnd('\')
    if ([string]::IsNullOrWhiteSpace($GradleDir) -and $env:USERPROFILE) {
        $GradleDir = Join-Path $env:USERPROFILE '.gradle'
    }

    if ([string]::IsNullOrWhiteSpace($GradleDir)) {
        Write-Output 'No Gradle cache path found; skipping.'
    } elseif (-not (Test-IsSafeRemovalPath -Path $GradleDir)) {
        Write-Output "ERROR: Blocked unsafe Gradle cache path: $GradleDir"
        $anyError = $true
    } elseif ((Split-Path -Leaf $GradleDir) -ine '.gradle') {
        Write-Output "ERROR: Safety guard refused to delete '$GradleDir' (folder name is not '.gradle')."
        $anyError = $true
    } elseif (-not (Test-Path -LiteralPath $GradleDir -PathType Container)) {
        Write-Output "Gradle cache folder already absent: $GradleDir"
    } elseif ($DryRun) {
        Write-Output "[DRY-RUN] Would delete Gradle user cache folder: $GradleDir"
    } else {
        Write-Output "Deleting Gradle cache folder $GradleDir ..."
        Remove-Item -LiteralPath $GradleDir -Recurse -Force
        Write-Output "Deleted $GradleDir."
    }
}

if ($anyError) {
    exit 1
}

Write-Output 'Android dependencies uninstall completed.'
exit 0
