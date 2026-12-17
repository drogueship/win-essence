<#
.SYNOPSIS
    Queries live download feeds for:
      1. PHP (8.3+ x64 Thread Safe zip from downloads.php.net)
      2. Node.js (latest stable x64 MSI from nodejs.org)
      3. Python (3.12+ latest patch per minor, amd64.exe from python.org)
      4. MariaDB (5 non-RC/stable x64 MSI releases from downloads.mariadb.org)
      5. NSIS (latest stable setup.exe from sourceforge.net)
    Writes an ASCII INI file for NSIS ReadINIStr.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$OutputIni
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# Enable TLS 1.2 (and TLS 1.3 if available on the host OS)
$tls = [Net.SecurityProtocolType]::Tls12
try {
    $tls = $tls -bor ([Net.SecurityProtocolType]3072)
    $tls = $tls -bor ([Net.SecurityProtocolType]12288)
} catch {
    # Ignore if TLS 1.3 enum value is unsupported on older .NET Framework builds
}
[Net.ServicePointManager]::SecurityProtocol = $tls

$userAgent = 'DevRuntimeInstaller/1.3 (Windows NT; Win64; x64)'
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
# 1. PHP (8.3 and up, x64 Thread Safe zip from downloads.php.net)
#    Thread Safe zips have no "-nts-" in the filename (e.g. php-8.5.13-Win32-vs17-x64.zip)
# ---------------------------------------------------------------------------
Add-IniLine '[PHP]'
$phpItems = @()
$phpError = ''
try {
    $phpFeedUrl = 'https://downloads.php.net/~windows/releases/releases.json'
    $phpJson = Invoke-RestMethod -Uri $phpFeedUrl -Headers @{ 'User-Agent' = $userAgent } -TimeoutSec 25

    foreach ($prop in $phpJson.PSObject.Properties) {
        $branch = $prop.Name
        if ($branch -notmatch '^(\d+)\.(\d+)$') { continue }

        $major = [int]$Matches[1]
        $minor = [int]$Matches[2]
        # Allow PHP 8.3, 8.4, and up (including 9.x+)
        if (($major -lt 8) -or ($major -eq 8 -and $minor -lt 3)) { continue }

        $entry = $prop.Value
        $fullVersion = [string]$entry.version

        # Match ts-vs16-x64, ts-vs17-x64, ts-vs18-x64, etc. (Thread Safe)
        $tsProp = $entry.PSObject.Properties |
            Where-Object { $_.Name -match '^ts-.*-x64$' } |
            Select-Object -First 1

        if ($null -eq $tsProp -or $null -eq $tsProp.Value.zip -or [string]::IsNullOrWhiteSpace($tsProp.Value.zip.path)) {
            continue
        }

        $zipPath = [string]$tsProp.Value.zip.path
        $zipSha256 = [string]$tsProp.Value.zip.sha256
        $zipSize = [string]$tsProp.Value.zip.size
        $downloadUrl = "https://downloads.php.net/~windows/releases/$zipPath"

        $phpItems += [PSCustomObject]@{
            Major        = $major
            Minor        = $minor
            Branch       = $branch
            Version      = $fullVersion
            Flavor       = $tsProp.Name
            FileName     = $zipPath
            Url          = $downloadUrl
            Sha256       = $zipSha256
            Size         = $zipSize
            SuggestedDir = "C:\php-$branch"
        }
    }

    $phpItems = $phpItems | Sort-Object -Property Major, Minor -Descending
} catch {
    $phpError = Sanitize-IniValue $_.Exception.Message
}

Add-IniLine "Count=$($phpItems.Count)"
Add-IniLine "Error=$phpError"
for ($i = 0; $i -lt $phpItems.Count; $i++) {
    $item = $phpItems[$i]
    $sizeSuffix = if ($item.Size) { " [$($item.Size)]" } else { '' }
    $label = "PHP $($item.Version) ($($item.Flavor))$sizeSuffix"
    Add-IniLine "Branch_$i=$($item.Branch)"
    Add-IniLine "Version_$i=$($item.Version)"
    Add-IniLine "Label_$i=$(Sanitize-IniValue $label)"
    Add-IniLine "FileName_$i=$(Sanitize-IniValue $item.FileName)"
    Add-IniLine "Url_$i=$(Sanitize-IniValue $item.Url)"
    Add-IniLine "Sha256_$i=$(Sanitize-IniValue $item.Sha256)"
    Add-IniLine "SuggestedDir_$i=$(Sanitize-IniValue $item.SuggestedDir)"
}

# ---------------------------------------------------------------------------
# 2. Node.js (Latest stable release x64 MSI from nodejs.org)
# ---------------------------------------------------------------------------
Add-IniLine ''
Add-IniLine '[Node]'
$nodeFound = $false
$nodeError = ''
$nodeVersion = ''
$nodeLts = ''
$nodeFileName = ''
$nodeUrl = ''
$nodeShaUrl = ''

try {
    $nodeFeedUrl = 'https://nodejs.org/dist/index.json'
    $nodeJson = Invoke-RestMethod -Uri $nodeFeedUrl -Headers @{ 'User-Agent' = $userAgent } -TimeoutSec 25

    $latest = $nodeJson | Where-Object {
        ($_.version -match '^v\d+\.\d+\.\d+$') -and ($_.files -contains 'win-x64-msi')
    } | Select-Object -First 1

    if ($null -ne $latest) {
        $nodeFound = $true
        $nodeVersion = [string]$latest.version
        $nodeLts = if ($latest.lts -and ($latest.lts -is [string])) { $latest.lts } else { '' }
        $nodeFileName = "node-$nodeVersion-x64.msi"
        $nodeUrl = "https://nodejs.org/dist/$nodeVersion/$nodeFileName"
        $nodeShaUrl = "https://nodejs.org/dist/$nodeVersion/SHASUMS256.txt"
    } else {
        $nodeError = 'No stable x64 MSI release found in nodejs.org/dist/index.json'
    }
} catch {
    $nodeError = Sanitize-IniValue $_.Exception.Message
}

$nodeLabel = if ($nodeFound) {
    if ($nodeLts) { "Node.js $nodeVersion (LTS: $nodeLts) - $nodeFileName" } else { "Node.js $nodeVersion (Latest) - $nodeFileName" }
} else {
    "Unavailable ($nodeError)"
}

Add-IniLine "Available=$(if ($nodeFound) { '1' } else { '0' })"
Add-IniLine "Version=$(Sanitize-IniValue $nodeVersion)"
Add-IniLine "Lts=$(Sanitize-IniValue $nodeLts)"
Add-IniLine "Label=$(Sanitize-IniValue $nodeLabel)"
Add-IniLine "FileName=$(Sanitize-IniValue $nodeFileName)"
Add-IniLine "Url=$(Sanitize-IniValue $nodeUrl)"
Add-IniLine "ShaSumsUrl=$(Sanitize-IniValue $nodeShaUrl)"
Add-IniLine "Error=$nodeError"

# ---------------------------------------------------------------------------
# 3. Python (Latest stable patch per minor release >= 3.12 from python.org)
# ---------------------------------------------------------------------------
Add-IniLine ''
Add-IniLine '[Python]'
$pyItems = @()
$pyError = ''

try {
    $pyPageUrl = 'https://www.python.org/downloads/windows/'
    $pyHtml = (Invoke-WebRequest -Uri $pyPageUrl -UseBasicParsing -Headers @{ 'User-Agent' = $userAgent } -TimeoutSec 25).Content

    $rx = [regex]'https://www\.python\.org/ftp/python/(3\.(\d+)\.(\d+))/python-\1-amd64\.exe'
    $byMinor = @{}

    foreach ($m in $rx.Matches($pyHtml)) {
        $verStr = $m.Groups[1].Value
        $minor = [int]$m.Groups[2].Value
        if ($minor -lt 12) { continue }

        $verObj = [version]$verStr
        if (-not $byMinor.ContainsKey($minor) -or ($verObj -gt $byMinor[$minor].VersionObj)) {
            $byMinor[$minor] = [PSCustomObject]@{
                Minor      = $minor
                Branch     = "3.$minor"
                VersionObj = $verObj
                Version    = $verStr
                FileName   = "python-$verStr-amd64.exe"
                Url        = $m.Value
            }
        }
    }

    $pyItems = $byMinor.Values | Sort-Object -Property Minor -Descending
} catch {
    $pyError = Sanitize-IniValue $_.Exception.Message
}

Add-IniLine "Count=$($pyItems.Count)"
Add-IniLine "Error=$pyError"
for ($i = 0; $i -lt $pyItems.Count; $i++) {
    $item = $pyItems[$i]
    $label = "Python $($item.Version) ($($item.Branch) x64)"
    Add-IniLine "Branch_$i=$($item.Branch)"
    Add-IniLine "Version_$i=$($item.Version)"
    Add-IniLine "Label_$i=$(Sanitize-IniValue $label)"
    Add-IniLine "FileName_$i=$(Sanitize-IniValue $item.FileName)"
    Add-IniLine "Url_$i=$(Sanitize-IniValue $item.Url)"
}

# ---------------------------------------------------------------------------
# 4. MariaDB (Up to 5 non-RC/Stable x64 MSI releases from downloads.mariadb.org)
# ---------------------------------------------------------------------------
Add-IniLine ''
Add-IniLine '[MariaDB]'
$mariaItems = @()
$mariaError = ''

try {
    $mariaRootUrl = 'https://downloads.mariadb.org/rest-api/mariadb/'
    $mariaRoot = Invoke-RestMethod -Uri $mariaRootUrl -Headers @{ 'User-Agent' = $userAgent } -TimeoutSec 25

    $stableBranches = @($mariaRoot.major_releases | Where-Object {
        $_.release_status -eq 'Stable'
    } | Select-Object -First 5)

    foreach ($br in $stableBranches) {
        $branchId = [string]$br.release_id
        $supportType = [string]$br.release_support_type
        $shortSupport = if ($supportType -match 'Long Term') { 'LTS' } else { $supportType }

        try {
            $brUrl = "https://downloads.mariadb.org/rest-api/mariadb/$branchId/"
            $brJson = Invoke-RestMethod -Uri $brUrl -Headers @{ 'User-Agent' = $userAgent } -TimeoutSec 25

            foreach ($relProp in $brJson.releases.PSObject.Properties) {
                $verStr = $relProp.Name
                # Ensure non-RC / stable release
                if ($verStr -notmatch '^\d+\.\d+\.\d+$') { continue }

                $msiFile = $relProp.Value.files | Where-Object {
                    $_.file_name -like '*-winx64.msi'
                } | Select-Object -First 1

                if ($null -ne $msiFile) {
                    $dlUrl = ([string]$msiFile.file_download_url) -replace '^http://', 'https://'
                    $sha256 = if ($msiFile.checksum -and $msiFile.checksum.sha256sum) { [string]$msiFile.checksum.sha256sum } else { '' }
                    $mariaItems += [PSCustomObject]@{
                        Branch   = $branchId
                        Version  = $verStr
                        Support  = $shortSupport
                        FileName = [string]$msiFile.file_name
                        Url      = $dlUrl
                        Sha256   = $sha256
                    }
                    break
                }
            }
        } catch {
            # Continue if a single branch query fails
        }
    }
} catch {
    $mariaError = Sanitize-IniValue $_.Exception.Message
}

Add-IniLine "Count=$($mariaItems.Count)"
Add-IniLine "Error=$mariaError"
for ($i = 0; $i -lt $mariaItems.Count; $i++) {
    $item = $mariaItems[$i]
    $supportSuffix = if ($item.Support) { " ($($item.Support))" } else { '' }
    $label = "MariaDB $($item.Version)$supportSuffix - $($item.FileName)"
    Add-IniLine "Branch_$i=$($item.Branch)"
    Add-IniLine "Version_$i=$($item.Version)"
    Add-IniLine "Label_$i=$(Sanitize-IniValue $label)"
    Add-IniLine "FileName_$i=$(Sanitize-IniValue $item.FileName)"
    Add-IniLine "Url_$i=$(Sanitize-IniValue $item.Url)"
    Add-IniLine "Sha256_$i=$(Sanitize-IniValue $item.Sha256)"
}

# ---------------------------------------------------------------------------
# 5. NSIS (Latest stable Windows setup.exe from SourceForge)
# ---------------------------------------------------------------------------
Add-IniLine ''
Add-IniLine '[NSIS]'
$nsisFound = $false
$nsisError = ''
$nsisVersion = ''
$nsisFileName = ''
$nsisUrl = ''

try {
    $nsisFeedUrl = 'https://sourceforge.net/projects/nsis/best_release.json'
    $nsisJson = Invoke-RestMethod -Uri $nsisFeedUrl -Headers @{ 'User-Agent' = $userAgent } -TimeoutSec 25

    $rel = $null
    if ($nsisJson -and $nsisJson.platform_releases -and $nsisJson.platform_releases.windows) {
        $rel = $nsisJson.platform_releases.windows
    } elseif ($nsisJson -and $nsisJson.release) {
        $rel = $nsisJson.release
    }

    if ($rel -and $rel.filename -and $rel.url) {
        $leaf = ([string]$rel.filename).Split('/')[-1]
        if ($leaf -match '^nsis-(\d+\.\d+(?:\.\d+)?)-setup\.exe$') {
            $nsisFound = $true
            $nsisVersion = $Matches[1]
            $nsisFileName = $leaf
            $nsisUrl = ([string]$rel.url) -replace '^http://', 'https://'
        }
    }

    # Fallback: SourceForge NSIS 3 RSS feed if best_release did not point to setup.exe
    if (-not $nsisFound) {
        $rssUrl = 'https://sourceforge.net/projects/nsis/rss?path=/NSIS%203'
        $rssText = (Invoke-WebRequest -Uri $rssUrl -UseBasicParsing -Headers @{ 'User-Agent' = $userAgent } -TimeoutSec 25).Content
        $rx = [regex]'https?://sourceforge\.net/projects/nsis/files/NSIS%203/(\d+\.\d+(?:\.\d+)?)/(nsis-\1-setup\.exe)/download'
        $bestVer = $null
        foreach ($m in $rx.Matches($rssText)) {
            $verStr = $m.Groups[1].Value
            try { $vObj = [version]($(if ($verStr -notmatch '\.\d+\.') { "$verStr.0" } else { $verStr })) } catch { continue }
            if ($null -eq $bestVer -or $vObj -gt $bestVer) {
                $bestVer = $vObj
                $nsisFound = $true
                $nsisVersion = $verStr
                $nsisFileName = $m.Groups[2].Value
                $nsisUrl = ($m.Value) -replace '^http://', 'https://'
            }
        }
    }

    if (-not $nsisFound) {
        $nsisError = 'No stable NSIS setup.exe release found on SourceForge'
    }
} catch {
    $nsisError = Sanitize-IniValue $_.Exception.Message
}

$nsisLabel = if ($nsisFound) {
    "NSIS $nsisVersion (Latest) - $nsisFileName"
} else {
    "Unavailable ($nsisError)"
}

Add-IniLine "Available=$(if ($nsisFound) { '1' } else { '0' })"
Add-IniLine "Version=$(Sanitize-IniValue $nsisVersion)"
Add-IniLine "Label=$(Sanitize-IniValue $nsisLabel)"
Add-IniLine "FileName=$(Sanitize-IniValue $nsisFileName)"
Add-IniLine "Url=$(Sanitize-IniValue $nsisUrl)"
Add-IniLine "Error=$nsisError"

# Write ASCII (no BOM) so NSIS ReadINIStr (GetPrivateProfileStringW) parses sections cleanly.
$parentDir = Split-Path -Parent $OutputIni
if ($parentDir -and -not (Test-Path -LiteralPath $parentDir)) {
    New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
}
[System.IO.File]::WriteAllLines($OutputIni, $lines, [System.Text.Encoding]::ASCII)

if ($phpItems.Count -eq 0 -and -not $nodeFound -and $pyItems.Count -eq 0 -and $mariaItems.Count -eq 0 -and -not $nsisFound) {
    Write-Error 'Failed to query any runtime feeds. Check your internet connection.'
    exit 1
}

exit 0
