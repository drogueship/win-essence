# Win-Essence — Windows Dev Runtime & Android Deps Installers (NSIS)

> **Status: Early Alpha** — Built for personal Windows dev setup workflows and shared as-is. Flags and behavior may change. Always review scripts or test with `/DRYRUN` before running unattended installs/uninstalls.

## Download Prebuilt Installers

Just want to install without building from source? Grab the latest pre-compiled Windows x64 `.exe` binaries (and `SHA256SUMS.txt`) from [**GitHub Releases**](https://github.com/drogueship/win-essence/releases/latest):

- **`DevRuntimeInstaller.exe`** — Install PHP 8.3+, Node.js, Python 3.12+, MariaDB, and NSIS
- **`DevRuntimeUninstaller.exe`** — Partial or full runtime uninstaller + PATH/registry cleanup
- **`AndroidDepsInstaller.exe`** — Unified Temurin JDK 17/21 + headless Android SDK installer/uninstaller

> **Note:** Because alpha releases are unsigned, Windows SmartScreen will show *"Windows protected your PC"* — click **More info → Run anyway** (or verify against `SHA256SUMS.txt` / compile from source with `.\build.ps1`).

Windows x64 NSIS installers & uninstallers that dynamically query official release feeds (with a live progress banner) to download, verify, install, and cleanly remove essential Windows development runtimes:

1. **PHP (8.3+ x64 Thread Safe)**
   - Feed: `https://downloads.php.net/~windows/releases/releases.json`
   - Supports PHP **8.3, 8.4, 8.5, 8.6+** Thread Safe builds (`php-<version>-Win32-<vs>-x64.zip`, no `-nts-`).
   - Verifies the SHA-256 checksum from `releases.json`.
   - Suggests `C:\php-<major.minor>` (e.g., `C:\php-8.5` for PHP 8.5.x) as the default extraction folder, updating automatically when you change the selected PHP branch unless you enter a custom path.
   - Extracts the zip, adds the folder to the Windows System `PATH` (preserving `REG_EXPAND_SZ`), and broadcasts `WM_WININICHANGE`.

2. **Node.js (Latest Stable x64 MSI)**
   - Feed: `https://nodejs.org/dist/index.json` (skips alpha/prerelease builds and grabs the latest stable release with `win-x64-msi`).
   - Downloads `https://nodejs.org/dist/<version>/node-<version>-x64.msi` and verifies its SHA-256 against `SHASUMS256.txt`.
   - Installs silently via:
     ```bat
     msiexec /i node-v<version>-x64.msi /qn /norestart
     ```

3. **Python (3.12+ x64 Installer)**
   - Feed: `https://www.python.org/downloads/windows/`
   - Offers the latest stable patch for each minor release from **3.12 and up** that ships a `python-3.x.x-amd64.exe` installer.
   - Installs silently via:
     ```bat
     python-3.x.x-amd64.exe /quiet InstallAllUsers=1 PrependPath=1
     ```

4. **MariaDB (5 Stable / Non-RC x64 MSI Releases)**
   - Feed: `https://downloads.mariadb.org/rest-api/mariadb/` (filters to `Stable` releases, excluding RC builds, taking the top 5 branches).
   - Downloads `mariadb-<version>-winx64.msi` and verifies its SHA-256 checksum from the MariaDB API.
   - Installs silently with Windows service (`MariaDB` on port `3306`) and optional root password via:
     ```bat
     msiexec /i mariadb-<version>-winx64.msi ADDLOCAL=ALL SERVICENAME=MariaDB PORT=3306 PASSWORD="..." /qn /norestart
     ```
   - Adds `C:\Program Files\MariaDB <major.minor>\bin` to the Windows System `PATH` so `mysql` / `mariadb` work immediately in new terminals.

5. **NSIS (Latest Stable Setup)**
   - Feed: `https://sourceforge.net/projects/nsis/best_release.json` (with fallback to SourceForge's NSIS 3 RSS feed).
   - Downloads the latest `nsis-<version>-setup.exe` and installs silently via:
     ```bat
     nsis-<version>-setup.exe /S
     ```
   - Adds the installed NSIS directory (e.g. `C:\Program Files (x86)\NSIS`) to the Windows System `PATH` so `makensis` works immediately in new terminals (making the installer self-hosting!).

## Project Layout

```text
win-essence/
├── .github/workflows/
│   └── release.yml              # CI build & GitHub Release publisher (windows-latest)
├── installer.nsi                # Main NSIS Modern UI 2 installer script
├── uninstaller.nsi              # NSIS Modern UI 2 partial/all uninstaller script
├── android-deps.nsi             # Unified Android APK build deps installer/uninstaller
├── build.ps1                    # Compiles installers & uninstaller -> dist\
├── scripts/
│   ├── fetch-versions.ps1       # Live version discovery (writes versions.ini for NSIS)
│   ├── download-file.ps1        # HTTPS downloader + optional SHA-256 / SHASUMS256 check
│   ├── add-to-path.ps1          # Safe 64-bit System PATH updater (preserves REG_EXPAND_SZ)
│   ├── remove-from-path.ps1     # Safe 64-bit System PATH remover (preserves REG_EXPAND_SZ)
│   ├── set-env-var.ps1          # Safe 64-bit System environment variable setter/remover
│   ├── install-php.ps1          # PHP download, SHA-256 check, extraction, System PATH update
│   ├── detect-installed.ps1     # Detects installed PHP, Node.js, Python, MariaDB & NSIS
│   ├── uninstall-runtime.ps1    # Removes selected runtime(s) & cleans System PATH
│   ├── fetch-android-versions.ps1 # Live Adoptium JDK & Google Android SDK repo feed parser
│   ├── detect-android.ps1       # Offline scanner for JDK, Android SDK, and .gradle cache
│   ├── install-android.ps1      # Installs JDK, cmdline-tools, platform-tools, platform & build-tools
│   └── uninstall-android.ps1    # Safely removes JDK, Android SDK, optional .gradle + env/PATH cleanup
└── dist/                        # Build output (gitignored; publish via GitHub Releases)
    ├── DevRuntimeInstaller.exe
    ├── DevRuntimeUninstaller.exe
    └── AndroidDepsInstaller.exe
```

## Building

Requires [NSIS 3.x](https://nsis.sourceforge.io/) (uses only built-in NSIS plugins: `MUI2`, `nsDialogs`, `nsExec`, `Banner`).

```powershell
.\build.ps1                     # Builds all installers & uninstaller
.\build.ps1 -Target Uninstaller # Build only DevRuntimeUninstaller.exe
.\build.ps1 -Target AndroidDeps # Build only AndroidDepsInstaller.exe
```

Outputs: `dist\DevRuntimeInstaller.exe`, `dist\DevRuntimeUninstaller.exe`, and `dist\AndroidDepsInstaller.exe`.

## Silent / CLI Usage

You can run the installer unattended with `/S` and optional flags:

| Flag | Description |
|---|---|
| `/S` | Silent (unattended) installation |
| `/NOPHP` | Skip PHP installation |
| `/NONODE` | Skip Node.js installation |
| `/NOPYTHON` | Skip Python installation |
| `/NOMARIADB` | Skip MariaDB installation |
| `/NONSIS` | Skip NSIS installation |
| `/PHP=<branch-or-ver>` | Select PHP version (e.g. `/PHP=8.5` or `/PHP=8.5.13`) |
| `/PHPDIR=<path>` | Override PHP extraction directory (e.g. `/PHPDIR=C:\php-8.5`) |
| `/PYTHON=<branch-or-ver>` | Select Python version (e.g. `/PYTHON=3.14` or `/PYTHON=3.13.17`) |
| `/MARIADB=<branch-or-ver>` | Select MariaDB version (e.g. `/MARIADB=13.1` or `/MARIADB=12.3.4`) |
| `/MARIADBPW=<password>` | Set MariaDB `root` password (defaults to empty if omitted) |

Example:

```powershell
.\dist\DevRuntimeInstaller.exe /S /PHP=8.5 /PHPDIR=C:\php-8.5 /PYTHON=3.14 /MARIADB=12.3 /MARIADBPW=devpass
```

## Uninstaller (Partial or All)

`dist\DevRuntimeUninstaller.exe` scans your system offline for installed **PHP**, **Node.js**, **Python**, **MariaDB**, and **NSIS** runtimes and lets you remove either **specific runtimes/versions (partial)** or **everything detected (all)**:

- **Interactive GUI**:
  - Check any subset of runtimes, pick a single detected version or **"All detected installations"**, or click **Select All** / **Select None** / **Rescan**.
  - Safety guards: verifies `php.exe` before deleting a PHP folder, blocks system root directories, preserves MariaDB's `data\` folder unless you explicitly check **"Also delete MariaDB data directory (databases)"**, and shows a confirmation summary before removing anything.
- **Silent / CLI Usage**:

| Flag | Description |
|---|---|
| `/S` | Silent (unattended) uninstall |
| `/ALL` | Uninstall all detected runtimes (all PHP folders, Node.js, Python, MariaDB, NSIS) |
| `/PHP` or `/PHP=<ver>` | Uninstall PHP (all detected or matching branch/version, e.g. `/PHP=8.5`) |
| `/PHPDIR=<path>` | Uninstall a specific PHP directory (e.g. `/PHPDIR=C:\php-8.5`) |
| `/NODE` | Uninstall Node.js |
| `/PYTHON` or `/PYTHON=<ver>` | Uninstall Python (all detected or matching branch/version, e.g. `/PYTHON=3.14`) |
| `/MARIADB` or `/MARIADB=<ver>` | Uninstall MariaDB (stops service, runs MSI uninstall, cleans PATH) |
| `/NSIS` | Uninstall NSIS (runs `uninst-nsis.exe /S` or removes folder, cleans PATH) |
| `/NOPHP` `/NONODE` `/NOPYTHON` `/NOMARIADB` `/NONSIS` | Exclude specific runtimes (useful with `/ALL`) |
| `/PURGEDATA` | Also delete MariaDB `data\` folder (databases are preserved by default) |
| `/DRYRUN` | Preview uninstall actions without deleting files or modifying PATH/registry |

Examples:

```powershell
# Partial: uninstall only PHP 8.5 and MariaDB (keeping Node.js & Python, keeping MariaDB data)
.\dist\DevRuntimeUninstaller.exe /S /PHP=8.5 /MARIADB

# Partial: uninstall everything EXCEPT Python
.\dist\DevRuntimeUninstaller.exe /S /ALL /NOPYTHON

# Full: uninstall all detected runtimes + purge MariaDB data
.\dist\DevRuntimeUninstaller.exe /S /ALL /PURGEDATA

# Safe preview (no system changes)
.\dist\DevRuntimeUninstaller.exe /DRYRUN
```

## Android Build Dependencies Installer / Uninstaller

`dist\AndroidDepsInstaller.exe` is a single unified Install + Uninstall NSIS wizard for headless Android APK building on Windows x64 (no Android Studio required):

- **Install / Update mode:**
  1. **Eclipse Temurin JDK LTS (17 / 21 x64)** — queries Adoptium API v3 (`api.adoptium.net`), verifies SHA-256, extracts to `C:\Android\jdk-17` (customizable), sets System `JAVA_HOME`, and adds `bin\` to System `PATH`.
  2. **Android SDK Command-Line Tools** — parses Google's official `repository2-3.xml`, verifies checksum, extracts to `C:\Android\sdk\cmdline-tools\latest`, sets System `ANDROID_HOME` & `ANDROID_SDK_ROOT`, and adds `cmdline-tools\latest\bin` to System `PATH`.
  3. **SDK Packages (`sdkmanager`)** — automatically accepts Android SDK licenses and installs `platform-tools` (`adb`, added to `PATH`), selectable Android SDK Platform (`platforms;android-<API>`), and matching `build-tools`.
- **Uninstall mode:**
  - Scans offline for installed JDK(s), Android SDK(s), and Gradle user cache (`%USERPROFILE%\.gradle`).
  - Stops running `adb.exe`, verifies target folders with safety guards before deleting, cleans System `PATH` and `JAVA_HOME` / `ANDROID_HOME` / `ANDROID_SDK_ROOT`, optionally purges `.gradle`, and supports **Dry Run** preview.
- **Silent / CLI Usage:**

| Flag | Description |
|---|---|
| `/S` | Silent (unattended) execution |
| `/INSTALL` / `/UNINSTALL` | Select Install (default) or Uninstall mode |
| `/JDK=<17\|21>` | Choose Temurin JDK LTS major version |
| `/JDKDIR=<path>` | Override JDK install/uninstall directory (default `C:\Android\jdk-17`) |
| `/SDKDIR=<path>` | Override Android SDK directory (default `C:\Android\sdk`) |
| `/API=<number>` | Choose Android SDK API level + matching build-tools (e.g. `/API=35`) |
| `/NOJDK` `/NOSDK` | Skip JDK or Android SDK |
| `/NOPLATFORMTOOLS` `/NOPLATFORM` | Skip `platform-tools` or Platform + Build-Tools packages |
| `/PURGEGRADLE` | Also delete `%USERPROFILE%\.gradle` (Uninstall mode only) |
| `/DRYRUN` | Preview uninstall actions without modifying files, PATH, or registry |

```powershell
# Silent install: Temurin JDK 17 + Android SDK + platform-tools + latest API/build-tools
.\dist\AndroidDepsInstaller.exe /S /INSTALL /JDK=17

# Safe uninstall dry-run preview
.\dist\AndroidDepsInstaller.exe /S /UNINSTALL /DRYRUN
```

## Publishing & Downloading Releases (Security & Packaging Notes)

If you are downloading prebuilt `.exe` binaries from **GitHub Releases** — or learning how to package and distribute your own open-source Windows installers — here is why this project is structured the way it is:

- **Why `.exe` binaries live in GitHub Releases (not committed to git):**
  - Keeping `dist/` in `.gitignore` avoids bloating git history with binary blobs and keeps every commit readable as plain-text `.nsi` and `.ps1` source.
  - GitHub Releases automatically pairs uploaded `.exe` assets with the exact tagged source code archive, which also satisfies **GPL v3**'s corresponding-source requirement.
  - Alpha builds should be tagged (for example, `v1.3.0-alpha`) and marked **Pre-release** so downloaders know expectations upfront.

- **NSIS built-in CRC vs. Windows Authenticode & SmartScreen:**
  - Every NSIS executable includes an automatic **CRC integrity check** to detect corrupted or truncated downloads, but that is *not* a Windows Authenticode code-signing certificate.
  - Because unsigned alpha executables have no commercial code-signing certificate, Windows SmartScreen will typically show *"Windows protected your PC"* after downloading from a browser (click **More info → Run anyway**, or build locally from source).

- **Antivirus heuristic false positives:**
  - Compact LZMA-compressed NSIS installers that invoke PowerShell (`nsExec`) can occasionally trigger heuristic warnings in Windows Defender or VirusTotal because they share patterns with generic downloaders.
  - Every script this installer runs is plain text in `scripts/` and `installer.nsi` / `uninstaller.nsi` — users can inspect the full source and compile identical binaries themselves with `.\build.ps1` (and this installer even installs NSIS itself so the toolchain is self-hosting).

- **Verifying downloads with `SHA256SUMS.txt` (and CI builds):**
  - When publishing a release, generate and attach a `SHA256SUMS.txt` alongside the `.exe` files:
    ```powershell
    Get-FileHash .\dist\DevRuntimeInstaller.exe, .\dist\DevRuntimeUninstaller.exe, .\dist\AndroidDepsInstaller.exe -Algorithm SHA256 |
      ForEach-Object { "$($_.Hash.ToLower())  $(Split-Path -Leaf $_.Path)" } |
      Set-Content .\dist\SHA256SUMS.txt -Encoding ASCII
    ```
  - Downloaders can verify a binary before running it with `Get-FileHash .\DevRuntimeInstaller.exe -Algorithm SHA256`.
  - Pushing a `v*` tag triggers [`.github/workflows/release.yml`](.github/workflows/release.yml) on `windows-latest` to compile all installers from source, generate `SHA256SUMS.txt`, and publish the GitHub Release directly from public CI logs.

## License

Licensed under the [GNU General Public License v3.0](LICENSE).
