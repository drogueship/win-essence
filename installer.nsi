; =============================================================================
; Dev Runtime Installer (NSIS 3.x / MUI2)
; Downloads and installs:
;   1. PHP (8.3+ x64 Thread Safe zip from downloads.php.net -> extract + System PATH)
;   2. Node.js (latest stable x64 MSI from nodejs.org -> msiexec /qn /norestart)
;   3. Python (3.12+ x64 exe from python.org -> /quiet InstallAllUsers=1 PrependPath=1)
;   4. MariaDB (5 non-RC/stable x64 MSI from downloads.mariadb.org -> service + System PATH)
;   5. NSIS (latest stable setup.exe from sourceforge.net -> /S + System PATH)
; =============================================================================

Unicode true

!include "MUI2.nsh"
!include "nsDialogs.nsh"
!include "LogicLib.nsh"
!include "WinMessages.nsh"
!include "FileFunc.nsh"
!include "x64.nsh"

!define APP_NAME "Dev Runtime Installer"
!define APP_VERSION "1.3.0"

Name "${APP_NAME}"
Caption "${APP_NAME} (PHP, Node.js, Python, MariaDB, NSIS)"
OutFile "dist\DevRuntimeInstaller.exe"
RequestExecutionLevel admin
ShowInstDetails show
SetCompressor /SOLID lzma
BrandingText "${APP_NAME} ${APP_VERSION}"

; -----------------------------------------------------------------------------
; Global Variables (declared before MUI_PAGE_* macros that reference them)
; -----------------------------------------------------------------------------
Var PsExe
Var VersionsIni
Var VersionsLoaded
Var Dialog

; UI Controls
Var CtrlPhpCheck
Var CtrlPhpCombo
Var CtrlPhpDir
Var CtrlPhpBrowse
Var CtrlNodeCheck
Var CtrlNodeInfo
Var CtrlPythonCheck
Var CtrlPythonCombo
Var CtrlMariaCheck
Var CtrlMariaCombo
Var CtrlMariaPass
Var CtrlNsisCheck
Var CtrlNsisInfo
Var CtrlRefreshBtn
Var CtrlStatus

; User Selections / State
Var InstallPhp
Var InstallNode
Var InstallPython
Var InstallMaria
Var InstallNsis

Var PhpCount
Var PhpSelectedIdx
Var PhpVersion
Var PhpUrl
Var PhpSha256
Var PhpInstallDir
Var PhpLastSuggestedDir

Var NodeAvailable
Var NodeVersion
Var NodeFileName
Var NodeUrl
Var NodeShaSumsUrl
Var NodeLabel

Var PythonCount
Var PythonSelectedIdx
Var PythonVersion
Var PythonFileName
Var PythonUrl

Var MariaCount
Var MariaSelectedIdx
Var MariaBranch
Var MariaVersion
Var MariaFileName
Var MariaUrl
Var MariaSha256
Var MariaPassword
Var MariaBinDir

Var NsisAvailable
Var NsisVersion
Var NsisFileName
Var NsisUrl
Var NsisLabel
Var NsisInstallDir

; CLI Overrides (optional, useful for /S silent installs)
Var CliPhpFilter
Var CliPhpDir
Var CliPythonFilter
Var CliMariaFilter

; Summary text for Finish page
Var FinishText
Var AnyFailure

; -----------------------------------------------------------------------------
; Modern UI Configuration
; -----------------------------------------------------------------------------
!define MUI_ABORTWARNING

!define MUI_WELCOMEPAGE_TITLE "Welcome to ${APP_NAME}"
!define MUI_WELCOMEPAGE_TEXT "This wizard downloads and installs Windows development runtimes directly from their official release servers:$\r$\n$\r$\n  - PHP (8.3+ x64 Thread Safe zip, extracted + added to PATH)$\r$\n  - Node.js (Latest stable x64 MSI)$\r$\n  - Python (3.12+ x64 installer, all users + added to PATH)$\r$\n  - MariaDB (5 stable/non-RC x64 MSI, Windows service + bin added to PATH)$\r$\n  - NSIS (Latest stable NSIS setup, silent install + added to PATH)$\r$\n$\r$\nClick Next to fetch the latest available versions."

!define MUI_FINISHPAGE_TITLE "Installation Complete"
!define MUI_FINISHPAGE_TEXT "$FinishText"

!insertmacro MUI_PAGE_WELCOME
Page custom RuntimePageCreate RuntimePageLeave
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_LANGUAGE "English"

; -----------------------------------------------------------------------------
; Helper Functions
; -----------------------------------------------------------------------------

Function ResolvePowerShellExe
    ; Prefer native 64-bit PowerShell when running as 32-bit NSIS on 64-bit Windows
    IfFileExists "$WINDIR\Sysnative\WindowsPowerShell\v1.0\powershell.exe" 0 +3
        StrCpy $PsExe "$WINDIR\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
        Return
    StrCpy $PsExe "$SYSDIR\WindowsPowerShell\v1.0\powershell.exe"
FunctionEnd

Function ParseCommandLine
    Push $R0
    Push $R1

    ${GetParameters} $R0

    ClearErrors
    ${GetOptions} $R0 "/NOPHP" $R1
    ${IfNot} ${Errors}
        StrCpy $InstallPhp 0
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/NONODE" $R1
    ${IfNot} ${Errors}
        StrCpy $InstallNode 0
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/NOPYTHON" $R1
    ${IfNot} ${Errors}
        StrCpy $InstallPython 0
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/NOMARIADB" $R1
    ${IfNot} ${Errors}
        StrCpy $InstallMaria 0
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/NONSIS" $R1
    ${IfNot} ${Errors}
        StrCpy $InstallNsis 0
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/PHP=" $R1
    ${IfNot} ${Errors}
        StrCpy $CliPhpFilter $R1
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/PHPDIR=" $R1
    ${IfNot} ${Errors}
        StrCpy $CliPhpDir $R1
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/PYTHON=" $R1
    ${IfNot} ${Errors}
        StrCpy $CliPythonFilter $R1
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/MARIADB=" $R1
    ${IfNot} ${Errors}
        StrCpy $CliMariaFilter $R1
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/MARIADBPW=" $R1
    ${IfNot} ${Errors}
        StrCpy $MariaPassword $R1
    ${EndIf}

    Pop $R1
    Pop $R0
FunctionEnd

Function FetchLiveVersions
    Push $0
    Push $1

    IfSilent skip_banner_show
        Banner::show /NOUNLOAD /set 76 "Fetching Latest Versions..." "Querying php.net, nodejs.org, python.org, mariadb.org, and sourceforge.net..."
    skip_banner_show:

    Delete "$VersionsIni"
    nsExec::ExecToStack '"$PsExe" -NoProfile -ExecutionPolicy Bypass -File "$PLUGINSDIR\fetch-versions.ps1" -OutputIni "$VersionsIni"'
    Pop $0 ; exit code
    Pop $1 ; output

    IfSilent skip_banner_destroy
        Banner::destroy
    skip_banner_destroy:

    IfFileExists "$VersionsIni" 0 fetch_failed
        ReadINIStr $PhpCount "$VersionsIni" "PHP" "Count"
        ${If} $PhpCount == ""
            StrCpy $PhpCount 0
        ${EndIf}

        ReadINIStr $NodeAvailable "$VersionsIni" "Node" "Available"
        ReadINIStr $NodeVersion "$VersionsIni" "Node" "Version"
        ReadINIStr $NodeFileName "$VersionsIni" "Node" "FileName"
        ReadINIStr $NodeUrl "$VersionsIni" "Node" "Url"
        ReadINIStr $NodeShaSumsUrl "$VersionsIni" "Node" "ShaSumsUrl"
        ReadINIStr $NodeLabel "$VersionsIni" "Node" "Label"

        ReadINIStr $PythonCount "$VersionsIni" "Python" "Count"
        ${If} $PythonCount == ""
            StrCpy $PythonCount 0
        ${EndIf}

        ReadINIStr $MariaCount "$VersionsIni" "MariaDB" "Count"
        ${If} $MariaCount == ""
            StrCpy $MariaCount 0
        ${EndIf}

        ReadINIStr $NsisAvailable "$VersionsIni" "NSIS" "Available"
        ReadINIStr $NsisVersion "$VersionsIni" "NSIS" "Version"
        ReadINIStr $NsisFileName "$VersionsIni" "NSIS" "FileName"
        ReadINIStr $NsisUrl "$VersionsIni" "NSIS" "Url"
        ReadINIStr $NsisLabel "$VersionsIni" "NSIS" "Label"

        StrCpy $VersionsLoaded 1
        Goto fetch_done

    fetch_failed:
        StrCpy $PhpCount 0
        StrCpy $NodeAvailable 0
        StrCpy $NodeLabel "Failed to query nodejs.org"
        StrCpy $PythonCount 0
        StrCpy $MariaCount 0
        StrCpy $NsisAvailable 0
        StrCpy $NsisLabel "Failed to query sourceforge.net"
        StrCpy $VersionsLoaded 0

    fetch_done:
    Pop $1
    Pop $0
FunctionEnd

; Resolves selected PHP/Python/MariaDB metadata from INI indices into global vars
Function ResolveSelectedMetadata
    Push $0

    ; PHP
    ${If} $PhpCount > 0
        ${If} $PhpSelectedIdx == ""
            StrCpy $PhpSelectedIdx 0
        ${EndIf}
        ReadINIStr $PhpVersion "$VersionsIni" "PHP" "Version_$PhpSelectedIdx"
        ReadINIStr $PhpUrl "$VersionsIni" "PHP" "Url_$PhpSelectedIdx"
        ReadINIStr $PhpSha256 "$VersionsIni" "PHP" "Sha256_$PhpSelectedIdx"
        ${If} $PhpInstallDir == ""
            ReadINIStr $PhpInstallDir "$VersionsIni" "PHP" "SuggestedDir_$PhpSelectedIdx"
        ${EndIf}
    ${Else}
        StrCpy $PhpVersion ""
        StrCpy $PhpUrl ""
        StrCpy $PhpSha256 ""
    ${EndIf}

    ; Python
    ${If} $PythonCount > 0
        ${If} $PythonSelectedIdx == ""
            StrCpy $PythonSelectedIdx 0
        ${EndIf}
        ReadINIStr $PythonVersion "$VersionsIni" "Python" "Version_$PythonSelectedIdx"
        ReadINIStr $PythonFileName "$VersionsIni" "Python" "FileName_$PythonSelectedIdx"
        ReadINIStr $PythonUrl "$VersionsIni" "Python" "Url_$PythonSelectedIdx"
    ${Else}
        StrCpy $PythonVersion ""
        StrCpy $PythonFileName ""
        StrCpy $PythonUrl ""
    ${EndIf}

    ; MariaDB
    ${If} $MariaCount > 0
        ${If} $MariaSelectedIdx == ""
            StrCpy $MariaSelectedIdx 0
        ${EndIf}
        ReadINIStr $MariaBranch "$VersionsIni" "MariaDB" "Branch_$MariaSelectedIdx"
        ReadINIStr $MariaVersion "$VersionsIni" "MariaDB" "Version_$MariaSelectedIdx"
        ReadINIStr $MariaFileName "$VersionsIni" "MariaDB" "FileName_$MariaSelectedIdx"
        ReadINIStr $MariaUrl "$VersionsIni" "MariaDB" "Url_$MariaSelectedIdx"
        ReadINIStr $MariaSha256 "$VersionsIni" "MariaDB" "Sha256_$MariaSelectedIdx"
        StrCpy $MariaBinDir "$PROGRAMFILES64\MariaDB $MariaBranch\bin"
    ${Else}
        StrCpy $MariaBranch ""
        StrCpy $MariaVersion ""
        StrCpy $MariaFileName ""
        StrCpy $MariaUrl ""
        StrCpy $MariaSha256 ""
        StrCpy $MariaBinDir ""
    ${EndIf}

    Pop $0
FunctionEnd

; Matches optional /PHP=8.5, /PYTHON=3.14, /MARIADB=11.8 CLI arguments against fetched lists
Function ApplyCliFilters
    Push $0
    Push $1
    Push $2

    StrCpy $PhpSelectedIdx 0
    ${If} $CliPhpFilter != ""
    ${AndIf} $PhpCount > 0
        StrCpy $0 0
        ${DoWhile} $0 < $PhpCount
            ReadINIStr $1 "$VersionsIni" "PHP" "Branch_$0"
            ReadINIStr $2 "$VersionsIni" "PHP" "Version_$0"
            ${If} $1 == $CliPhpFilter
            ${OrIf} $2 == $CliPhpFilter
                StrCpy $PhpSelectedIdx $0
                ${ExitDo}
            ${EndIf}
            IntOp $0 $0 + 1
        ${Loop}
    ${EndIf}

    ${If} $CliPhpDir != ""
        StrCpy $PhpInstallDir $CliPhpDir
    ${EndIf}

    StrCpy $PythonSelectedIdx 0
    ${If} $CliPythonFilter != ""
    ${AndIf} $PythonCount > 0
        StrCpy $0 0
        ${DoWhile} $0 < $PythonCount
            ReadINIStr $1 "$VersionsIni" "Python" "Branch_$0"
            ReadINIStr $2 "$VersionsIni" "Python" "Version_$0"
            ${If} $1 == $CliPythonFilter
            ${OrIf} $2 == $CliPythonFilter
                StrCpy $PythonSelectedIdx $0
                ${ExitDo}
            ${EndIf}
            IntOp $0 $0 + 1
        ${Loop}
    ${EndIf}

    StrCpy $MariaSelectedIdx 0
    ${If} $CliMariaFilter != ""
    ${AndIf} $MariaCount > 0
        StrCpy $0 0
        ${DoWhile} $0 < $MariaCount
            ReadINIStr $1 "$VersionsIni" "MariaDB" "Branch_$0"
            ReadINIStr $2 "$VersionsIni" "MariaDB" "Version_$0"
            ${If} $1 == $CliMariaFilter
            ${OrIf} $2 == $CliMariaFilter
                StrCpy $MariaSelectedIdx $0
                ${ExitDo}
            ${EndIf}
            IntOp $0 $0 + 1
        ${Loop}
    ${EndIf}

    Pop $2
    Pop $1
    Pop $0
FunctionEnd

; -----------------------------------------------------------------------------
; .onInit
; -----------------------------------------------------------------------------
Function .onInit
    ${IfNot} ${RunningX64}
        MessageBox MB_ICONSTOP|MB_OK "This installer targets 64-bit Windows (x64) only."
        Abort
    ${EndIf}

    InitPluginsDir
    SetOutPath "$PLUGINSDIR"
    File "scripts\fetch-versions.ps1"
    File "scripts\download-file.ps1"
    File "scripts\add-to-path.ps1"
    File "scripts\install-php.ps1"
    ; Avoid leaving CWD in $PLUGINSDIR (where NSIS places native System.dll)
    SetOutPath "$TEMP"

    Call ResolvePowerShellExe
    StrCpy $VersionsIni "$PLUGINSDIR\versions.ini"
    StrCpy $VersionsLoaded 0

    ; Defaults: all five selected
    StrCpy $InstallPhp 1
    StrCpy $InstallNode 1
    StrCpy $InstallPython 1
    StrCpy $InstallMaria 1
    StrCpy $InstallNsis 1
    StrCpy $PhpSelectedIdx 0
    StrCpy $PythonSelectedIdx 0
    StrCpy $MariaSelectedIdx 0
    StrCpy $PhpInstallDir ""
    StrCpy $PhpLastSuggestedDir ""
    StrCpy $MariaPassword ""
    StrCpy $AnyFailure 0
    StrCpy $FinishText "Selected runtimes have been installed.$\r$\n$\r$\nOpen a new terminal window to use your installed tools."

    Call ParseCommandLine

    IfSilent 0 init_done
        Call FetchLiveVersions
        Call ApplyCliFilters
        Call ResolveSelectedMetadata
    init_done:
FunctionEnd

; -----------------------------------------------------------------------------
; Custom Page: Runtime Selection & Options
; -----------------------------------------------------------------------------
Function PopulateRuntimeControls
    Push $0
    Push $1
    Push $2

    ; Clear combos
    SendMessage $CtrlPhpCombo ${CB_RESETCONTENT} 0 0
    SendMessage $CtrlPythonCombo ${CB_RESETCONTENT} 0 0
    SendMessage $CtrlMariaCombo ${CB_RESETCONTENT} 0 0

    ; Populate PHP dropdown
    ${If} $PhpCount > 0
        StrCpy $0 0
        ${DoWhile} $0 < $PhpCount
            ReadINIStr $1 "$VersionsIni" "PHP" "Label_$0"
            SendMessage $CtrlPhpCombo ${CB_ADDSTRING} 0 "STR:$1"
            IntOp $0 $0 + 1
        ${Loop}
        SendMessage $CtrlPhpCombo ${CB_SETCURSEL} $PhpSelectedIdx 0

        ReadINIStr $2 "$VersionsIni" "PHP" "SuggestedDir_$PhpSelectedIdx"
        ${If} $PhpInstallDir == ""
            StrCpy $PhpInstallDir $2
        ${EndIf}
        StrCpy $PhpLastSuggestedDir $2
        ${NSD_SetText} $CtrlPhpDir $PhpInstallDir
    ${Else}
        SendMessage $CtrlPhpCombo ${CB_ADDSTRING} 0 "STR:(No PHP 8.3+ releases loaded)"
        SendMessage $CtrlPhpCombo ${CB_SETCURSEL} 0 0
        StrCpy $InstallPhp 0
        ${NSD_SetState} $CtrlPhpCheck ${BST_UNCHECKED}
    ${EndIf}

    ; Populate Node label
    ${If} $NodeAvailable == "1"
        ${NSD_SetText} $CtrlNodeInfo $NodeLabel
    ${Else}
        ${NSD_SetText} $CtrlNodeInfo $NodeLabel
        StrCpy $InstallNode 0
        ${NSD_SetState} $CtrlNodeCheck ${BST_UNCHECKED}
    ${EndIf}

    ; Populate Python dropdown
    ${If} $PythonCount > 0
        StrCpy $0 0
        ${DoWhile} $0 < $PythonCount
            ReadINIStr $1 "$VersionsIni" "Python" "Label_$0"
            SendMessage $CtrlPythonCombo ${CB_ADDSTRING} 0 "STR:$1"
            IntOp $0 $0 + 1
        ${Loop}
        SendMessage $CtrlPythonCombo ${CB_SETCURSEL} $PythonSelectedIdx 0
    ${Else}
        SendMessage $CtrlPythonCombo ${CB_ADDSTRING} 0 "STR:(No Python 3.12+ releases loaded)"
        SendMessage $CtrlPythonCombo ${CB_SETCURSEL} 0 0
        StrCpy $InstallPython 0
        ${NSD_SetState} $CtrlPythonCheck ${BST_UNCHECKED}
    ${EndIf}

    ; Populate MariaDB dropdown
    ${If} $MariaCount > 0
        StrCpy $0 0
        ${DoWhile} $0 < $MariaCount
            ReadINIStr $1 "$VersionsIni" "MariaDB" "Label_$0"
            SendMessage $CtrlMariaCombo ${CB_ADDSTRING} 0 "STR:$1"
            IntOp $0 $0 + 1
        ${Loop}
        SendMessage $CtrlMariaCombo ${CB_SETCURSEL} $MariaSelectedIdx 0
        ${NSD_SetText} $CtrlMariaPass $MariaPassword
    ${Else}
        SendMessage $CtrlMariaCombo ${CB_ADDSTRING} 0 "STR:(No MariaDB stable releases loaded)"
        SendMessage $CtrlMariaCombo ${CB_SETCURSEL} 0 0
        StrCpy $InstallMaria 0
        ${NSD_SetState} $CtrlMariaCheck ${BST_UNCHECKED}
    ${EndIf}

    ; Populate NSIS label
    ${If} $NsisAvailable == "1"
        ${NSD_SetText} $CtrlNsisInfo $NsisLabel
    ${Else}
        ${NSD_SetText} $CtrlNsisInfo $NsisLabel
        StrCpy $InstallNsis 0
        ${NSD_SetState} $CtrlNsisCheck ${BST_UNCHECKED}
    ${EndIf}

    ; Update status text
    ${If} $VersionsLoaded == 1
        ${NSD_SetText} $CtrlStatus "Loaded: $PhpCount PHP, $PythonCount Python, $MariaCount MariaDB + Node/NSIS."
    ${Else}
        ${NSD_SetText} $CtrlStatus "Could not load live feeds. Check internet & click Refresh."
    ${EndIf}

    Call SyncControlEnableStates

    Pop $2
    Pop $1
    Pop $0
FunctionEnd

Function SyncControlEnableStates
    Push $0

    ; PHP controls
    ${NSD_GetState} $CtrlPhpCheck $0
    ${If} $0 == ${BST_CHECKED}
    ${AndIf} $PhpCount > 0
        EnableWindow $CtrlPhpCombo 1
        EnableWindow $CtrlPhpDir 1
        EnableWindow $CtrlPhpBrowse 1
    ${Else}
        EnableWindow $CtrlPhpCombo 0
        EnableWindow $CtrlPhpDir 0
        EnableWindow $CtrlPhpBrowse 0
    ${EndIf}

    ${If} $PhpCount == 0
        EnableWindow $CtrlPhpCheck 0
    ${Else}
        EnableWindow $CtrlPhpCheck 1
    ${EndIf}

    ; Node controls
    ${If} $NodeAvailable == "1"
        EnableWindow $CtrlNodeCheck 1
    ${Else}
        EnableWindow $CtrlNodeCheck 0
    ${EndIf}

    ; Python controls
    ${NSD_GetState} $CtrlPythonCheck $0
    ${If} $0 == ${BST_CHECKED}
    ${AndIf} $PythonCount > 0
        EnableWindow $CtrlPythonCombo 1
    ${Else}
        EnableWindow $CtrlPythonCombo 0
    ${EndIf}

    ${If} $PythonCount == 0
        EnableWindow $CtrlPythonCheck 0
    ${Else}
        EnableWindow $CtrlPythonCheck 1
    ${EndIf}

    ; MariaDB controls
    ${NSD_GetState} $CtrlMariaCheck $0
    ${If} $0 == ${BST_CHECKED}
    ${AndIf} $MariaCount > 0
        EnableWindow $CtrlMariaCombo 1
        EnableWindow $CtrlMariaPass 1
    ${Else}
        EnableWindow $CtrlMariaCombo 0
        EnableWindow $CtrlMariaPass 0
    ${EndIf}

    ${If} $MariaCount == 0
        EnableWindow $CtrlMariaCheck 0
    ${Else}
        EnableWindow $CtrlMariaCheck 1
    ${EndIf}

    ; NSIS controls
    ${If} $NsisAvailable == "1"
        EnableWindow $CtrlNsisCheck 1
    ${Else}
        EnableWindow $CtrlNsisCheck 0
    ${EndIf}

    Pop $0
FunctionEnd

Function OnPhpToggle
    Call SyncControlEnableStates
FunctionEnd

Function OnPythonToggle
    Call SyncControlEnableStates
FunctionEnd

Function OnMariaToggle
    Call SyncControlEnableStates
FunctionEnd

Function OnPhpVersionChange
    Push $0
    Push $1
    Push $2

    SendMessage $CtrlPhpCombo ${CB_GETCURSEL} 0 0 $0
    ${If} $0 >= 0
        StrCpy $PhpSelectedIdx $0
        ReadINIStr $1 "$VersionsIni" "PHP" "SuggestedDir_$0"
        ${NSD_GetText} $CtrlPhpDir $2

        ; Auto-update folder to C:\php-<major.minor> unless user customized it
        ${If} $2 == ""
        ${OrIf} $2 == $PhpLastSuggestedDir
            ${NSD_SetText} $CtrlPhpDir $1
            StrCpy $PhpInstallDir $1
        ${EndIf}
        StrCpy $PhpLastSuggestedDir $1
    ${EndIf}

    Pop $2
    Pop $1
    Pop $0
FunctionEnd

Function OnPhpBrowseClick
    Push $0
    ${NSD_GetText} $CtrlPhpDir $0
    nsDialogs::SelectFolderDialog "Select PHP installation folder" "$0"
    Pop $0
    ${If} $0 != "error"
        ${NSD_SetText} $CtrlPhpDir $0
        StrCpy $PhpInstallDir $0
    ${EndIf}
    Pop $0
FunctionEnd

Function OnRefreshClick
    ${NSD_SetText} $CtrlStatus "Querying php.net, nodejs.org, python.org, mariadb.org, NSIS..."
    EnableWindow $CtrlRefreshBtn 0
    Call FetchLiveVersions
    Call ApplyCliFilters
    Call PopulateRuntimeControls
    EnableWindow $CtrlRefreshBtn 1
FunctionEnd

Function RuntimePageCreate
    !insertmacro MUI_HEADER_TEXT "Select Runtimes & Versions" "Choose which runtimes to download and install."

    ${If} $VersionsLoaded == 0
        Call FetchLiveVersions
        Call ApplyCliFilters
    ${EndIf}

    nsDialogs::Create 1018
    Pop $Dialog
    ${If} $Dialog == error
        Abort
    ${EndIf}

    ; --- PHP Group (y=0..35) ---
    ${NSD_CreateGroupBox} 0u 0u 300u 35u "PHP (x64 Thread Safe + System PATH)"
    Pop $0

    ${NSD_CreateCheckbox} 8u 8u 72u 9u "Install PHP"
    Pop $CtrlPhpCheck
    ${If} $InstallPhp == 1
        ${NSD_SetState} $CtrlPhpCheck ${BST_CHECKED}
    ${EndIf}
    ${NSD_OnClick} $CtrlPhpCheck OnPhpToggle

    ${NSD_CreateLabel} 84u 9u 30u 9u "Version:"
    Pop $0

    ${NSD_CreateDropList} 116u 7u 176u 80u ""
    Pop $CtrlPhpCombo
    ${NSD_OnChange} $CtrlPhpCombo OnPhpVersionChange

    ${NSD_CreateLabel} 8u 22u 30u 9u "Folder:"
    Pop $0

    ${NSD_CreateText} 40u 20u 200u 11u ""
    Pop $CtrlPhpDir

    ${NSD_CreateButton} 244u 20u 48u 12u "Browse..."
    Pop $CtrlPhpBrowse
    ${NSD_OnClick} $CtrlPhpBrowse OnPhpBrowseClick

    ; --- Node.js Group (y=36..55) ---
    ${NSD_CreateGroupBox} 0u 36u 300u 19u "Node.js (Latest Stable x64 MSI)"
    Pop $0

    ${NSD_CreateCheckbox} 8u 44u 72u 9u "Install Node.js"
    Pop $CtrlNodeCheck
    ${If} $InstallNode == 1
        ${NSD_SetState} $CtrlNodeCheck ${BST_CHECKED}
    ${EndIf}

    ${NSD_CreateLabel} 84u 45u 208u 9u "Loading..."
    Pop $CtrlNodeInfo

    ; --- Python Group (y=56..77) ---
    ${NSD_CreateGroupBox} 0u 56u 300u 21u "Python (3.12+ x64, All Users + PATH)"
    Pop $0

    ${NSD_CreateCheckbox} 8u 64u 72u 9u "Install Python"
    Pop $CtrlPythonCheck
    ${If} $InstallPython == 1
        ${NSD_SetState} $CtrlPythonCheck ${BST_CHECKED}
    ${EndIf}
    ${NSD_OnClick} $CtrlPythonCheck OnPythonToggle

    ${NSD_CreateLabel} 84u 65u 30u 9u "Version:"
    Pop $0

    ${NSD_CreateDropList} 116u 63u 176u 80u ""
    Pop $CtrlPythonCombo

    ; --- MariaDB Group (y=78..108) ---
    ${NSD_CreateGroupBox} 0u 78u 300u 30u "MariaDB (Stable x64 MSI + Service + PATH)"
    Pop $0

    ${NSD_CreateCheckbox} 8u 85u 72u 9u "Install MariaDB"
    Pop $CtrlMariaCheck
    ${If} $InstallMaria == 1
        ${NSD_SetState} $CtrlMariaCheck ${BST_CHECKED}
    ${EndIf}
    ${NSD_OnClick} $CtrlMariaCheck OnMariaToggle

    ${NSD_CreateLabel} 84u 86u 30u 9u "Version:"
    Pop $0

    ${NSD_CreateDropList} 116u 84u 176u 80u ""
    Pop $CtrlMariaCombo

    ${NSD_CreateLabel} 8u 98u 86u 9u "Root password (opt.):"
    Pop $0

    ${NSD_CreatePassword} 96u 96u 102u 10u ""
    Pop $CtrlMariaPass

    ${NSD_CreateLabel} 204u 98u 90u 9u "Service: MariaDB (3306)"
    Pop $0

    ; --- NSIS Group (y=109..127) ---
    ${NSD_CreateGroupBox} 0u 109u 300u 18u "NSIS (Latest Stable Setup + System PATH)"
    Pop $0

    ${NSD_CreateCheckbox} 8u 116u 72u 9u "Install NSIS"
    Pop $CtrlNsisCheck
    ${If} $InstallNsis == 1
        ${NSD_SetState} $CtrlNsisCheck ${BST_CHECKED}
    ${EndIf}

    ${NSD_CreateLabel} 84u 117u 208u 9u "Loading..."
    Pop $CtrlNsisInfo

    ; --- Bottom Bar (y=129..140) ---
    ${NSD_CreateButton} 0u 129u 74u 11u "Refresh Feeds"
    Pop $CtrlRefreshBtn
    ${NSD_OnClick} $CtrlRefreshBtn OnRefreshClick

    ${NSD_CreateLabel} 80u 131u 220u 9u ""
    Pop $CtrlStatus

    Call PopulateRuntimeControls

    nsDialogs::Show
FunctionEnd

Function RuntimePageLeave
    Push $0

    ; Read checkbox states
    ${NSD_GetState} $CtrlPhpCheck $0
    ${If} $0 == ${BST_CHECKED}
        StrCpy $InstallPhp 1
    ${Else}
        StrCpy $InstallPhp 0
    ${EndIf}

    ${NSD_GetState} $CtrlNodeCheck $0
    ${If} $0 == ${BST_CHECKED}
        StrCpy $InstallNode 1
    ${Else}
        StrCpy $InstallNode 0
    ${EndIf}

    ${NSD_GetState} $CtrlPythonCheck $0
    ${If} $0 == ${BST_CHECKED}
        StrCpy $InstallPython 1
    ${Else}
        StrCpy $InstallPython 0
    ${EndIf}

    ${NSD_GetState} $CtrlMariaCheck $0
    ${If} $0 == ${BST_CHECKED}
        StrCpy $InstallMaria 1
    ${Else}
        StrCpy $InstallMaria 0
    ${EndIf}

    ${NSD_GetState} $CtrlNsisCheck $0
    ${If} $0 == ${BST_CHECKED}
        StrCpy $InstallNsis 1
    ${Else}
        StrCpy $InstallNsis 0
    ${EndIf}

    ; Ensure at least one runtime is selected
    ${If} $InstallPhp == 0
    ${AndIf} $InstallNode == 0
    ${AndIf} $InstallPython == 0
    ${AndIf} $InstallMaria == 0
    ${AndIf} $InstallNsis == 0
        MessageBox MB_ICONEXCLAMATION|MB_OK "Please select at least one item to install."
        Pop $0
        Abort
    ${EndIf}

    ; Validate PHP
    ${If} $InstallPhp == 1
        SendMessage $CtrlPhpCombo ${CB_GETCURSEL} 0 0 $PhpSelectedIdx
        ${NSD_GetText} $CtrlPhpDir $PhpInstallDir
        ${If} $PhpCount == 0
        ${OrIf} $PhpSelectedIdx < 0
            MessageBox MB_ICONEXCLAMATION|MB_OK "No valid PHP version is available. Click Refresh Feeds or uncheck PHP."
            Pop $0
            Abort
        ${EndIf}
        ${If} $PhpInstallDir == ""
            MessageBox MB_ICONEXCLAMATION|MB_OK "Please specify an installation folder for PHP (e.g. C:\php-8.5)."
            Pop $0
            Abort
        ${EndIf}
    ${EndIf}

    ; Validate Node.js
    ${If} $InstallNode == 1
    ${AndIf} $NodeAvailable != "1"
        MessageBox MB_ICONEXCLAMATION|MB_OK "No valid Node.js release was loaded. Click Refresh Feeds or uncheck Node.js."
        Pop $0
        Abort
    ${EndIf}

    ; Validate Python
    ${If} $InstallPython == 1
        SendMessage $CtrlPythonCombo ${CB_GETCURSEL} 0 0 $PythonSelectedIdx
        ${If} $PythonCount == 0
        ${OrIf} $PythonSelectedIdx < 0
            MessageBox MB_ICONEXCLAMATION|MB_OK "No valid Python version is available. Click Refresh Feeds or uncheck Python."
            Pop $0
            Abort
        ${EndIf}
    ${EndIf}

    ; Validate MariaDB
    ${If} $InstallMaria == 1
        SendMessage $CtrlMariaCombo ${CB_GETCURSEL} 0 0 $MariaSelectedIdx
        ${NSD_GetText} $CtrlMariaPass $MariaPassword
        ${If} $MariaCount == 0
        ${OrIf} $MariaSelectedIdx < 0
            MessageBox MB_ICONEXCLAMATION|MB_OK "No valid MariaDB version is available. Click Refresh Feeds or uncheck MariaDB."
            Pop $0
            Abort
        ${EndIf}
    ${EndIf}

    ; Validate NSIS
    ${If} $InstallNsis == 1
    ${AndIf} $NsisAvailable != "1"
        MessageBox MB_ICONEXCLAMATION|MB_OK "No valid NSIS release was loaded. Click Refresh Feeds or uncheck NSIS."
        Pop $0
        Abort
    ${EndIf}

    Call ResolveSelectedMetadata

    Pop $0
FunctionEnd

; -----------------------------------------------------------------------------
; Main Installation Section
; -----------------------------------------------------------------------------
Section "Install Selected Runtimes" SecMain
    StrCpy $FinishText "Summary of operations:$\r$\n"
    StrCpy $AnyFailure 0

    ; =========================================================================
    ; 1. PHP (Download TS zip -> Verify SHA-256 -> Extract -> Add to System PATH)
    ; =========================================================================
    ${If} $InstallPhp == 1
        DetailPrint "============================================================"
        DetailPrint "Installing PHP $PhpVersion (Thread Safe) to $PhpInstallDir ..."
        DetailPrint "URL: $PhpUrl"

        nsExec::ExecToLog '"$PsExe" -NoProfile -ExecutionPolicy Bypass -File "$PLUGINSDIR\install-php.ps1" -Url "$PhpUrl" -TargetDir "$PhpInstallDir" -ExpectedSha256 "$PhpSha256" -TempDir "$PLUGINSDIR"'
        Pop $0

        ${If} $0 == 0
            SendMessage ${HWND_BROADCAST} ${WM_WININICHANGE} 0 "STR:Environment" /TIMEOUT=5000
            DetailPrint "PHP $PhpVersion installed successfully."
            StrCpy $FinishText "$FinishText$\r$\n  [OK] PHP $PhpVersion -> $PhpInstallDir (added to System PATH)"
        ${Else}
            DetailPrint "ERROR: PHP installation failed (exit code $0)."
            StrCpy $AnyFailure 1
            StrCpy $FinishText "$FinishText$\r$\n  [FAILED] PHP $PhpVersion (exit code $0)"
        ${EndIf}
    ${EndIf}

    ; =========================================================================
    ; 2. Node.js (Download latest x64 MSI -> Verify SHA-256 -> msiexec /qn)
    ; =========================================================================
    ${If} $InstallNode == 1
        DetailPrint "============================================================"
        DetailPrint "Installing Node.js $NodeVersion ..."
        DetailPrint "URL: $NodeUrl"

        nsExec::ExecToLog '"$PsExe" -NoProfile -ExecutionPolicy Bypass -File "$PLUGINSDIR\download-file.ps1" -Url "$NodeUrl" -OutFile "$PLUGINSDIR\$NodeFileName" -ShaSumsUrl "$NodeShaSumsUrl" -ShaSumsFileName "$NodeFileName"'
        Pop $0

        ${If} $0 == 0
            DetailPrint "Running: msiexec /i $\"$PLUGINSDIR\$NodeFileName$\" /qn /norestart"
            ExecWait 'msiexec /i "$PLUGINSDIR\$NodeFileName" /qn /norestart' $1
            Delete "$PLUGINSDIR\$NodeFileName"

            ${If} $1 == 0
                DetailPrint "Node.js $NodeVersion installed successfully."
                StrCpy $FinishText "$FinishText$\r$\n  [OK] Node.js $NodeVersion"
            ${ElseIf} $1 == 3010
                DetailPrint "Node.js $NodeVersion installed successfully (reboot recommended)."
                SetRebootFlag true
                StrCpy $FinishText "$FinishText$\r$\n  [OK] Node.js $NodeVersion (reboot recommended)"
            ${Else}
                DetailPrint "ERROR: Node.js MSI installer exited with code $1."
                StrCpy $AnyFailure 1
                StrCpy $FinishText "$FinishText$\r$\n  [FAILED] Node.js $NodeVersion (msiexec code $1)"
            ${EndIf}
        ${Else}
            DetailPrint "ERROR: Failed to download Node.js $NodeVersion (exit code $0)."
            StrCpy $AnyFailure 1
            StrCpy $FinishText "$FinishText$\r$\n  [FAILED] Node.js $NodeVersion download (exit code $0)"
        ${EndIf}
    ${EndIf}

    ; =========================================================================
    ; 3. Python (Download amd64.exe -> /quiet InstallAllUsers=1 PrependPath=1)
    ; =========================================================================
    ${If} $InstallPython == 1
        DetailPrint "============================================================"
        DetailPrint "Installing Python $PythonVersion ..."
        DetailPrint "URL: $PythonUrl"

        nsExec::ExecToLog '"$PsExe" -NoProfile -ExecutionPolicy Bypass -File "$PLUGINSDIR\download-file.ps1" -Url "$PythonUrl" -OutFile "$PLUGINSDIR\$PythonFileName"'
        Pop $0

        ${If} $0 == 0
            DetailPrint "Running: $\"$PLUGINSDIR\$PythonFileName$\" /quiet InstallAllUsers=1 PrependPath=1"
            ExecWait '"$PLUGINSDIR\$PythonFileName" /quiet InstallAllUsers=1 PrependPath=1' $1
            Delete "$PLUGINSDIR\$PythonFileName"

            ${If} $1 == 0
                DetailPrint "Python $PythonVersion installed successfully."
                StrCpy $FinishText "$FinishText$\r$\n  [OK] Python $PythonVersion (All Users, PrependPath)"
            ${ElseIf} $1 == 3010
                DetailPrint "Python $PythonVersion installed successfully (reboot recommended)."
                SetRebootFlag true
                StrCpy $FinishText "$FinishText$\r$\n  [OK] Python $PythonVersion (reboot recommended)"
            ${Else}
                DetailPrint "ERROR: Python installer exited with code $1."
                StrCpy $AnyFailure 1
                StrCpy $FinishText "$FinishText$\r$\n  [FAILED] Python $PythonVersion (exit code $1)"
            ${EndIf}
        ${Else}
            DetailPrint "ERROR: Failed to download Python $PythonVersion (exit code $0)."
            StrCpy $AnyFailure 1
            StrCpy $FinishText "$FinishText$\r$\n  [FAILED] Python $PythonVersion download (exit code $0)"
        ${EndIf}
    ${EndIf}

    ; =========================================================================
    ; 4. MariaDB (Download stable winx64.msi -> Verify SHA-256 -> msiexec w/ Service -> PATH)
    ; =========================================================================
    ${If} $InstallMaria == 1
        DetailPrint "============================================================"
        DetailPrint "Installing MariaDB $MariaVersion ..."
        DetailPrint "URL: $MariaUrl"

        nsExec::ExecToLog '"$PsExe" -NoProfile -ExecutionPolicy Bypass -File "$PLUGINSDIR\download-file.ps1" -Url "$MariaUrl" -OutFile "$PLUGINSDIR\$MariaFileName" -ExpectedSha256 "$MariaSha256"'
        Pop $0

        ${If} $0 == 0
            ${If} $MariaPassword == ""
                DetailPrint "Running: msiexec /i $\"$PLUGINSDIR\$MariaFileName$\" ADDLOCAL=ALL SERVICENAME=MariaDB PORT=3306 PASSWORD=$\"$\" /qn /norestart"
                ExecWait 'msiexec /i "$PLUGINSDIR\$MariaFileName" ADDLOCAL=ALL SERVICENAME=MariaDB PORT=3306 PASSWORD="" /qn /norestart' $1
            ${Else}
                DetailPrint "Running: msiexec /i $\"$PLUGINSDIR\$MariaFileName$\" ADDLOCAL=ALL SERVICENAME=MariaDB PORT=3306 PASSWORD=*** /qn /norestart"
                ExecWait 'msiexec /i "$PLUGINSDIR\$MariaFileName" ADDLOCAL=ALL SERVICENAME=MariaDB PORT=3306 PASSWORD="$MariaPassword" /qn /norestart' $1
            ${EndIf}
            Delete "$PLUGINSDIR\$MariaFileName"

            ${If} $1 == 0
            ${OrIf} $1 == 3010
                ${If} $1 == 3010
                    SetRebootFlag true
                ${EndIf}

                ; Add C:\Program Files\MariaDB <branch>\bin to System PATH
                nsExec::ExecToLog '"$PsExe" -NoProfile -ExecutionPolicy Bypass -File "$PLUGINSDIR\add-to-path.ps1" -Directory "$MariaBinDir"'
                Pop $2
                ${If} $2 == 0
                    SendMessage ${HWND_BROADCAST} ${WM_WININICHANGE} 0 "STR:Environment" /TIMEOUT=5000
                    DetailPrint "MariaDB $MariaVersion installed (service: MariaDB, PATH: $MariaBinDir)."
                    ${If} $1 == 3010
                        StrCpy $FinishText "$FinishText$\r$\n  [OK] MariaDB $MariaVersion (Service + PATH, reboot recommended)"
                    ${Else}
                        StrCpy $FinishText "$FinishText$\r$\n  [OK] MariaDB $MariaVersion (Service: MariaDB + PATH)"
                    ${EndIf}
                ${Else}
                    DetailPrint "WARNING: MariaDB installed, but failed to add $MariaBinDir to PATH (exit code $2)."
                    StrCpy $FinishText "$FinishText$\r$\n  [OK] MariaDB $MariaVersion (Service: MariaDB; PATH update failed)"
                ${EndIf}
            ${Else}
                DetailPrint "ERROR: MariaDB MSI installer exited with code $1."
                StrCpy $AnyFailure 1
                StrCpy $FinishText "$FinishText$\r$\n  [FAILED] MariaDB $MariaVersion (msiexec code $1)"
            ${EndIf}
        ${Else}
            DetailPrint "ERROR: Failed to download MariaDB $MariaVersion (exit code $0)."
            StrCpy $AnyFailure 1
            StrCpy $FinishText "$FinishText$\r$\n  [FAILED] MariaDB $MariaVersion download (exit code $0)"
        ${EndIf}
    ${EndIf}

    ; =========================================================================
    ; 5. NSIS (Download latest setup.exe -> /S -> Add to System PATH)
    ; =========================================================================
    ${If} $InstallNsis == 1
        DetailPrint "============================================================"
        DetailPrint "Installing NSIS $NsisVersion ..."
        DetailPrint "URL: $NsisUrl"

        nsExec::ExecToLog '"$PsExe" -NoProfile -ExecutionPolicy Bypass -File "$PLUGINSDIR\download-file.ps1" -Url "$NsisUrl" -OutFile "$PLUGINSDIR\$NsisFileName"'
        Pop $0

        ${If} $0 == 0
            DetailPrint "Running: $\"$PLUGINSDIR\$NsisFileName$\" /S"
            ExecWait '"$PLUGINSDIR\$NsisFileName" /S' $1
            Delete "$PLUGINSDIR\$NsisFileName"

            ${If} $1 == 0
            ${OrIf} $1 == 3010
                ${If} $1 == 3010
                    SetRebootFlag true
                ${EndIf}

                ; Resolve installed NSIS directory (32-bit default C:\Program Files (x86)\NSIS)
                SetRegView 32
                ReadRegStr $NsisInstallDir HKLM "SOFTWARE\NSIS" ""
                ${If} $NsisInstallDir == ""
                    SetRegView 64
                    ReadRegStr $NsisInstallDir HKLM "SOFTWARE\NSIS" ""
                ${EndIf}
                SetRegView lastused
                ${If} $NsisInstallDir == ""
                    StrCpy $NsisInstallDir "$PROGRAMFILES32\NSIS"
                ${EndIf}

                nsExec::ExecToLog '"$PsExe" -NoProfile -ExecutionPolicy Bypass -File "$PLUGINSDIR\add-to-path.ps1" -Directory "$NsisInstallDir"'
                Pop $2
                ${If} $2 == 0
                    SendMessage ${HWND_BROADCAST} ${WM_WININICHANGE} 0 "STR:Environment" /TIMEOUT=5000
                    DetailPrint "NSIS $NsisVersion installed (PATH: $NsisInstallDir)."
                    ${If} $1 == 3010
                        StrCpy $FinishText "$FinishText$\r$\n  [OK] NSIS $NsisVersion (PATH: $NsisInstallDir, reboot recommended)"
                    ${Else}
                        StrCpy $FinishText "$FinishText$\r$\n  [OK] NSIS $NsisVersion -> $NsisInstallDir (added to System PATH)"
                    ${EndIf}
                ${Else}
                    DetailPrint "WARNING: NSIS installed, but failed to add $NsisInstallDir to PATH (exit code $2)."
                    StrCpy $FinishText "$FinishText$\r$\n  [OK] NSIS $NsisVersion (PATH update failed)"
                ${EndIf}
            ${Else}
                DetailPrint "ERROR: NSIS installer exited with code $1."
                StrCpy $AnyFailure 1
                StrCpy $FinishText "$FinishText$\r$\n  [FAILED] NSIS $NsisVersion (exit code $1)"
            ${EndIf}
        ${Else}
            DetailPrint "ERROR: Failed to download NSIS $NsisVersion (exit code $0)."
            StrCpy $AnyFailure 1
            StrCpy $FinishText "$FinishText$\r$\n  [FAILED] NSIS $NsisVersion download (exit code $0)"
        ${EndIf}
    ${EndIf}

    ${If} $AnyFailure == 0
        StrCpy $FinishText "$FinishText$\r$\n$\r$\nOpen a new terminal window to use your installed tools."
    ${Else}
        StrCpy $FinishText "$FinishText$\r$\n$\r$\nOne or more items failed. Review the installation details or retry."
        SetErrorLevel 1
    ${EndIf}
SectionEnd
