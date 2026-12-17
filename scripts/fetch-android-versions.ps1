<#
.SYNOPSIS
    Queries live official release feeds for Android build dependencies:
      1. Eclipse Temurin JDK LTS (17 and 21 x64 Windows zip from api.adoptium.net)
      2. Android SDK Command-Line Tools (Windows zip + checksum from dl.google.com repository2-3.xml)
      3. Android SDK Platform-Tools, Android API Platforms, and matching Build-Tools
    Writes an ASCII INI file (no BOM) for NSIS ReadINIStr.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$OutputIni
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$tls = [Net.SecurityProtocolType]::Tls12
try {
    $tls = $tls -bor ([Net.SecurityProtocolType]3072)
    $tls = $tls -bor ([Net.SecurityProtocolType]12288)
} catch {}
[Net.ServicePointManager]::SecurityProtocol = $tls

$userAgent = 'AndroidDepsInstaller/1.0 (Windows NT; Win64; x64)'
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

# ---------------------------------------------------------------------------
# 1. Eclipse Temurin JDK LTS (17, 21) via Adoptium API v3
# ---------------------------------------------------------------------------
Add-IniLine '[JDK]'
$jdkItems = @()
$jdkError = ''

foreach ($major in @(17, 21)) {
    try {
        $apiUrl = "https://api.adoptium.net/v3/assets/latest/$major/hotspot?architecture=x64&image_type=jdk&os=windows&vendor=eclipse"
        $resp = Invoke-RestMethod -Uri $apiUrl -Headers @{ 'User-Agent' = $userAgent } -TimeoutSec 25
        $assets = @($resp)

        $selectedAsset = $null
        foreach ($asset in $assets) {
            if ($asset -and $asset.binary -and $asset.binary.package -and $asset.binary.package.link) {
                $link = [string]$asset.binary.package.link
                if ($link -match '\.zip($|\?)') {
                    $selectedAsset = $asset
                    break
                }
            }
            if ($asset -and $asset.binaries) {
                foreach ($b in @($asset.binaries)) {
                    if ($b -and $b.package -and $b.package.link -and ([string]$b.package.link) -match '\.zip($|\?)') {
                        $selectedAsset = [PSCustomObject]@{
                            version = $asset.version
                            release_name = $asset.release_name
                            binary = $b
                        }
                        break
                    }
                }
                if ($selectedAsset) { break }
            }
        }

        if ($selectedAsset) {
            $pkg = $selectedAsset.binary.package
            $verStr = ''
            if ($selectedAsset.release_name) {
                $verStr = ([string]$selectedAsset.release_name) -replace '^jdk-', ''
            } elseif ($selectedAsset.version -and $selectedAsset.version.semver) {
                $verStr = [string]$selectedAsset.version.semver
            } else {
                $verStr = "$major"
            }

            $sizeMB = ''
            if ($pkg.size -and [long]$pkg.size -gt 0) {
                $sizeMB = " ($([math]::Round(([long]$pkg.size / 1MB), 0)) MB)"
            }

            $jdkItems += [PSCustomObject]@{
                Major        = $major
                Version      = $verStr
                Label        = "Temurin $major LTS ($verStr)$sizeMB"
                Url          = [string]$pkg.link
                Sha256       = [string]$pkg.checksum
                SuggestedDir = "C:\Android\jdk-$major"
            }
        }
    } catch {
        if (-not $jdkError) {
            $jdkError = Sanitize-IniValue $_.Exception.Message
        }
    }
}

Add-IniLine "Count=$($jdkItems.Count)"
Add-IniLine "Error=$jdkError"
for ($i = 0; $i -lt $jdkItems.Count; $i++) {
    $it = $jdkItems[$i]
    Add-IniLine "Major_$i=$($it.Major)"
    Add-IniLine "Version_$i=$(Sanitize-IniValue $it.Version)"
    Add-IniLine "Label_$i=$(Sanitize-IniValue $it.Label)"
    Add-IniLine "Url_$i=$(Sanitize-IniValue $it.Url)"
    Add-IniLine "Sha256_$i=$(Sanitize-IniValue $it.Sha256)"
    Add-IniLine "SuggestedDir_$i=$(Sanitize-IniValue $it.SuggestedDir)"
}

# ---------------------------------------------------------------------------
# 2. Android SDK Repository XML (cmdline-tools, platform-tools, platforms, build-tools)
# ---------------------------------------------------------------------------
$repoBaseUrl = 'https://dl.google.com/android/repository/'
$repoXmlUrl = "${repoBaseUrl}repository2-3.xml"

$cmdAvailable = 0
$cmdVersion = ''
$cmdUrl = ''
$cmdChecksum = ''
$cmdChecksumType = 'sha1'
$cmdLabel = 'Failed to query dl.google.com'
$cmdError = ''

$ptVersion = ''
$apiItems = @()

function Get-RevisionTuple {
    param($RevNode)
    $maj = 0; $min = 0; $mic = 0; $prev = 0
    if ($RevNode) {
        $nMaj = $RevNode.SelectSingleNode("*[local-name()='major']")
        $nMin = $RevNode.SelectSingleNode("*[local-name()='minor']")
        $nMic = $RevNode.SelectSingleNode("*[local-name()='micro']")
        $nPre = $RevNode.SelectSingleNode("*[local-name()='preview']")
        if ($nMaj -and $nMaj.InnerText -match '^\d+$') { $maj = [int]$nMaj.InnerText }
        if ($nMin -and $nMin.InnerText -match '^\d+$') { $min = [int]$nMin.InnerText }
        if ($nMic -and $nMic.InnerText -match '^\d+$') { $mic = [int]$nMic.InnerText }
        if ($nPre -and $nPre.InnerText -match '^\d+$') { $prev = [int]$nPre.InnerText }
    }
    return [PSCustomObject]@{
        Major   = $maj
        Minor   = $min
        Micro   = $mic
        Preview = $prev
        Text    = "$maj.$min.$mic"
    }
}

try {
    $resp = Invoke-WebRequest -Uri $repoXmlUrl -UseBasicParsing -Headers @{ 'User-Agent' = $userAgent } -TimeoutSec 30
    [xml]$xml = $resp.Content

    $packages = $xml.SelectNodes("//*[local-name()='remotePackage']")

    $cmdCandidates = @()
    $platformByApi = @{}
    $buildToolsByMajor = @{}

    foreach ($pkg in $packages) {
        $pathAttr = [string]$pkg.GetAttribute('path')
        if ([string]::IsNullOrWhiteSpace($pathAttr)) { continue }

        # Skip non-stable channels when channelRef is present (channel-0 is stable)
        $channelRef = $pkg.SelectSingleNode("*[local-name()='channelRef']")
        if ($channelRef) {
            $chId = [string]$channelRef.GetAttribute('ref')
            if ($chId -and $chId -ne 'channel-0') { continue }
        }

        $revNode = $pkg.SelectSingleNode("*[local-name()='revision']")
        $rev = Get-RevisionTuple -RevNode $revNode
        if ($rev.Preview -gt 0) { continue }

        # A. Command-line tools
        if ($pathAttr -eq 'cmdline-tools;latest' -or $pathAttr -like 'cmdline-tools;*') {
            $archives = $pkg.SelectNodes("*[local-name()='archives']/*[local-name()='archive']")
            foreach ($arch in $archives) {
                $hostOs = $arch.SelectSingleNode("*[local-name()='host-os']")
                if (-not $hostOs -or $hostOs.InnerText.Trim() -ine 'windows') { continue }

                $complete = $arch.SelectSingleNode("*[local-name()='complete']")
                if (-not $complete) { continue }
                $uNode = $complete.SelectSingleNode("*[local-name()='url']")
                $cNode = $complete.SelectSingleNode("*[local-name()='checksum']")
                $sNode = $complete.SelectSingleNode("*[local-name()='size']")
                if (-not $uNode -or [string]::IsNullOrWhiteSpace($uNode.InnerText)) { continue }

                $relUrl = $uNode.InnerText.Trim()
                $fullUrl = if ($relUrl -match '^https?://') { $relUrl } else { "$repoBaseUrl$relUrl" }
                $chk = if ($cNode) { $cNode.InnerText.Trim().ToLowerInvariant() } else { '' }
                $chkType = if ($cNode -and $cNode.GetAttribute('type')) { $cNode.GetAttribute('type').Trim().ToLowerInvariant() } else { 'sha1' }
                $sz = if ($sNode -and $sNode.InnerText -match '^\d+$') { [long]$sNode.InnerText } else { 0 }

                $cmdCandidates += [PSCustomObject]@{
                    IsLatest     = ($pathAttr -eq 'cmdline-tools;latest')
                    Major        = $rev.Major
                    Minor        = $rev.Minor
                    Micro        = $rev.Micro
                    Version      = $rev.Text
                    Url          = $fullUrl
                    Checksum     = $chk
                    ChecksumType = $chkType
                    Size         = $sz
                }
            }
            continue
        }

        # B. Platform-Tools
        if ($pathAttr -eq 'platform-tools') {
            $ptVersion = $rev.Text
            continue
        }

        # C. Android SDK Platforms (stable integer API >= 30)
        if ($pathAttr -match '^platforms;android-(\d+)$') {
            $api = [int]$Matches[1]
            if ($api -ge 30) {
                $dispNode = $pkg.SelectSingleNode("*[local-name()='display-name']")
                $disp = if ($dispNode -and $dispNode.InnerText) { $dispNode.InnerText.Trim() } else { "Android SDK Platform $api" }
                if (-not $platformByApi.ContainsKey($api) -or $rev.Major -gt $platformByApi[$api].RevMajor) {
                    $platformByApi[$api] = [PSCustomObject]@{
                        Api         = $api
                        Package     = $pathAttr
                        DisplayName = $disp
                        RevMajor    = $rev.Major
                    }
                }
            }
            continue
        }

        # D. Build-Tools (stable, e.g. build-tools;35.0.1)
        if ($pathAttr -match '^build-tools;(\d+)\.(\d+)\.(\d+)$') {
            $btMaj = [int]$Matches[1]
            $btMin = [int]$Matches[2]
            $btMic = [int]$Matches[3]
            if ($btMaj -ge 30) {
                $score = ($btMaj * 1000000) + ($btMin * 1000) + $btMic
                if (-not $buildToolsByMajor.ContainsKey($btMaj) -or $score -gt $buildToolsByMajor[$btMaj].Score) {
                    $buildToolsByMajor[$btMaj] = [PSCustomObject]@{
                        Major   = $btMaj
                        Package = $pathAttr
                        Version = "$btMaj.$btMin.$btMic"
                        Score   = $score
                    }
                }
            }
            continue
        }
    }

    if ($cmdCandidates.Count -gt 0) {
        $bestCmd = $cmdCandidates |
            Sort-Object -Property @{ Expression = { if ($_.IsLatest) { 1 } else { 0 } }; Descending = $true },
                                  @{ Expression = { $_.Major }; Descending = $true },
                                  @{ Expression = { $_.Minor }; Descending = $true },
                                  @{ Expression = { $_.Micro }; Descending = $true } |
            Select-Object -First 1

        $cmdAvailable = 1
        $cmdVersion = $bestCmd.Version
        $cmdUrl = $bestCmd.Url
        $cmdChecksum = $bestCmd.Checksum
        $cmdChecksumType = $bestCmd.ChecksumType
        $szLabel = if ($bestCmd.Size -gt 0) { " ($([math]::Round(($bestCmd.Size / 1MB), 0)) MB)" } else { '' }
        $cmdLabel = "cmdline-tools $cmdVersion$szLabel"
    }

    # Build top 5 stable APIs with matching (or highest available) build-tools
    $highestBt = $null
    if ($buildToolsByMajor.Count -gt 0) {
        $highestBt = $buildToolsByMajor.Values | Sort-Object -Property Score -Descending | Select-Object -First 1
    }

    $sortedApis = $platformByApi.Keys | Sort-Object -Descending | Select-Object -First 5
    foreach ($api in $sortedApis) {
        $pInfo = $platformByApi[$api]
        $btInfo = if ($buildToolsByMajor.ContainsKey($api)) { $buildToolsByMajor[$api] } else { $highestBt }
        $btPkg = if ($btInfo) { $btInfo.Package } else { "build-tools;$api.0.0" }
        $btVer = if ($btInfo) { $btInfo.Version } else { "$api.0.0" }

        $apiItems += [PSCustomObject]@{
            Api               = $api
            PlatformPackage   = $pInfo.Package
            BuildToolsPackage = $btPkg
            BuildToolsVersion = $btVer
            Label             = "API $api (build-tools $btVer)"
        }
    }
} catch {
    $cmdError = Sanitize-IniValue $_.Exception.Message
}

Add-IniLine '[CmdlineTools]'
Add-IniLine "Available=$cmdAvailable"
Add-IniLine "Version=$(Sanitize-IniValue $cmdVersion)"
Add-IniLine "Label=$(Sanitize-IniValue $cmdLabel)"
Add-IniLine "Url=$(Sanitize-IniValue $cmdUrl)"
Add-IniLine "Checksum=$(Sanitize-IniValue $cmdChecksum)"
Add-IniLine "ChecksumType=$(Sanitize-IniValue $cmdChecksumType)"
Add-IniLine "PlatformToolsVersion=$(Sanitize-IniValue $ptVersion)"
Add-IniLine "Error=$cmdError"

Add-IniLine '[AndroidAPI]'
Add-IniLine "Count=$($apiItems.Count)"
for ($i = 0; $i -lt $apiItems.Count; $i++) {
    $a = $apiItems[$i]
    Add-IniLine "Api_$i=$($a.Api)"
    Add-IniLine "PlatformPackage_$i=$(Sanitize-IniValue $a.PlatformPackage)"
    Add-IniLine "BuildToolsPackage_$i=$(Sanitize-IniValue $a.BuildToolsPackage)"
    Add-IniLine "BuildToolsVersion_$i=$(Sanitize-IniValue $a.BuildToolsVersion)"
    Add-IniLine "Label_$i=$(Sanitize-IniValue $a.Label)"
}

$parentDir = Split-Path -Parent $OutputIni
if ($parentDir -and -not (Test-Path -LiteralPath $parentDir)) {
    New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
}
[System.IO.File]::WriteAllLines($OutputIni, $lines, [System.Text.Encoding]::ASCII)

if ($jdkItems.Count -eq 0 -and $cmdAvailable -eq 0) {
    Write-Error 'Failed to query Adoptium and Google Android SDK feeds. Check your internet connection.'
    exit 1
}

exit 0
