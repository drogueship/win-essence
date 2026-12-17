<#
.SYNOPSIS
    Downloads, verifies, extracts a PHP Windows x64 Thread Safe zip archive into TargetDir,
    and adds TargetDir to the Windows Machine PATH via add-to-path.ps1.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Url,

    [Parameter(Mandatory = $true)]
    [string]$TargetDir,

    [string]$ExpectedSha256 = '',

    [Parameter(Mandatory = $true)]
    [string]$TempDir
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$TargetDir = $TargetDir.Trim().TrimEnd('\')
if ([string]::IsNullOrWhiteSpace($TargetDir)) {
    Write-Error 'TargetDir cannot be empty.'
    exit 1
}

$zipName = [System.IO.Path]::GetFileName(([System.Uri]$Url).AbsolutePath)
if ([string]::IsNullOrWhiteSpace($zipName)) { $zipName = 'php-download.zip' }
$zipPath = Join-Path $TempDir $zipName

$downloadScript = Join-Path $PSScriptRoot 'download-file.ps1'
& $downloadScript -Url $Url -OutFile $zipPath -ExpectedSha256 $ExpectedSha256
if ($LASTEXITCODE -ne 0) {
    exit $LASTEXITCODE
}

Write-Output "Extracting $zipName to $TargetDir ..."
if (-not (Test-Path -LiteralPath $TargetDir)) {
    New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
try {
    $fullTarget = [System.IO.Path]::GetFullPath($TargetDir)
    if (-not $fullTarget.EndsWith([System.IO.Path]::DirectorySeparatorChar)) {
        $fullTarget += [System.IO.Path]::DirectorySeparatorChar
    }

    foreach ($entry in $archive.Entries) {
        $destPath = [System.IO.Path]::GetFullPath((Join-Path $TargetDir $entry.FullName))
        # Guard against Zip Slip path traversal
        if (-not $destPath.StartsWith($fullTarget, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "Blocked unsafe archive entry: $($entry.FullName)"
        }

        if ($entry.FullName.EndsWith('/') -or $entry.FullName.EndsWith('\')) {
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

Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue

$phpExe = Join-Path $TargetDir 'php.exe'
if (-not (Test-Path -LiteralPath $phpExe)) {
    Write-Error "Extraction completed, but php.exe was not found in $TargetDir."
    exit 3
}
Write-Output "Extracted PHP to $TargetDir."

$addToPathScript = Join-Path $PSScriptRoot 'add-to-path.ps1'
& $addToPathScript -Directory $TargetDir
if ($LASTEXITCODE -ne 0) {
    exit $LASTEXITCODE
}

Write-Output 'PHP installation finished successfully.'
exit 0
