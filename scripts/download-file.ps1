<#
.SYNOPSIS
    Downloads a file over HTTPS with TLS 1.2+ and optionally verifies its SHA-256 hash
    against either an explicit hex hash or a SHASUMS256.txt manifest URL.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Url,

    [Parameter(Mandatory = $true)]
    [string]$OutFile,

    [string]$ExpectedSha256 = '',

    [string]$ShaSumsUrl = '',

    [string]$ShaSumsFileName = ''
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$tls = [Net.SecurityProtocolType]::Tls12
try {
    $tls = $tls -bor ([Net.SecurityProtocolType]3072)
    $tls = $tls -bor ([Net.SecurityProtocolType]12288)
} catch {}
[Net.ServicePointManager]::SecurityProtocol = $tls

$userAgent = 'DevRuntimeInstaller/1.0 (Windows NT; Win64; x64)'

$parent = Split-Path -Parent $OutFile
if ($parent -and -not (Test-Path -LiteralPath $parent)) {
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
}

Write-Output "Downloading $Url ..."

$downloaded = $false
$curlExe = Join-Path $env:SystemRoot 'System32\curl.exe'
if (Test-Path -LiteralPath $curlExe) {
    & $curlExe --fail --location --silent --show-error --retry 3 --retry-delay 2 --user-agent $userAgent --output $OutFile $Url
    if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $OutFile)) {
        $downloaded = $true
    } else {
        Write-Output "curl.exe exited with $LASTEXITCODE; falling back to .NET WebClient..."
    }
}

if (-not $downloaded) {
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add('User-Agent', $userAgent)
    try {
        $wc.DownloadFile($Url, $OutFile)
    } finally {
        $wc.Dispose()
    }
}

if (-not (Test-Path -LiteralPath $OutFile)) {
    Write-Error "Downloaded file not found: $OutFile"
    exit 1
}

$sizeMB = [math]::Round(((Get-Item -LiteralPath $OutFile).Length / 1MB), 2)
Write-Output "Downloaded $(Split-Path -Leaf $OutFile) ($sizeMB MB)."

# Resolve expected SHA-256 from SHASUMS256.txt if requested
if ([string]::IsNullOrWhiteSpace($ExpectedSha256) -and -not [string]::IsNullOrWhiteSpace($ShaSumsUrl)) {
    $lookupName = if ($ShaSumsFileName) { $ShaSumsFileName } else { Split-Path -Leaf $OutFile }
    try {
        Write-Output "Fetching checksums from $ShaSumsUrl ..."
        $sumsText = (Invoke-WebRequest -Uri $ShaSumsUrl -UseBasicParsing -Headers @{ 'User-Agent' = $userAgent } -TimeoutSec 20).Content
        foreach ($line in ($sumsText -split "`r?`n")) {
            if ($line -match '^([0-9a-fA-F]{64})\s+\*?(.+)$') {
                if ($Matches[2].Trim() -ieq $lookupName) {
                    $ExpectedSha256 = $Matches[1].ToLowerInvariant()
                    break
                }
            }
        }
    } catch {
        Write-Output "Warning: Could not fetch SHASUMS256.txt ($($_.Exception.Message)); skipping checksum check."
    }
}

if (-not [string]::IsNullOrWhiteSpace($ExpectedSha256)) {
    Write-Output 'Verifying SHA-256 checksum...'
    $actual = (Get-FileHash -LiteralPath $OutFile -Algorithm SHA256).Hash.ToLowerInvariant()
    $expected = $ExpectedSha256.Trim().ToLowerInvariant()
    if ($actual -ne $expected) {
        Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue
        Write-Error "SHA-256 mismatch! Expected $expected, got $actual."
        exit 2
    }
    Write-Output "SHA-256 verified: $actual"
}

exit 0
