; =============================================================================
; Dev Runtime Uninstaller (NSIS 3.x / MUI2)
; Detects and removes (Partial or All):
;   1. PHP (removes selected/all PHP folders + System PATH entries)
;   2. Node.js (runs MSI uninstall + cleans up System PATH)
;   3. Python (runs QuietUninstallString / Burn /uninstall /quiet + PATH cleanup)
;   4. MariaDB (stops service, runs MSI uninstall, cleans PATH, optional data purge)
;   5. NSIS (runs uninst-nsis.exe /S or folder removal + System PATH cleanup)
; =============================================================================

Unicode true

!include "MUI2.nsh"
!include "nsDialogs.nsh"
!include "LogicLib.nsh"
!include "WinMessages.nsh"
!include "FileFunc.nsh"
!include "x64.nsh"

!define APP_NAME "Dev Runtime Uninstaller"
!define APP_VERSION "1.1.0"

Name "${APP_NAME}"
Caption "${APP_NAME} (PHP, Node.js, Python, MariaDB, NSIS)"
OutFile "dist\DevRuntimeUninstaller.exe"
RequestExecutionLevel admin
ShowInstDetails show
SetCompressor /SOLID lzma
BrandingText "${APP_NAME} ${APP_VERSION}"

; -----------------------------------------------------------------------------
; Global Variables
; -----------------------------------------------------------------------------
Var PsExe
Var InstalledIni
Var ScanLoaded
Var Dialog

; UI Controls
Var CtrlPhpCheck
Var CtrlPhpCombo
Var CtrlPhpDir
Var CtrlPhpBrowse
Var CtrlNodeCheck
Var CtrlNodeCombo
Var CtrlPythonCheck
Var CtrlPythonCombo
Var CtrlMariaCheck
Var CtrlMariaCombo
Var CtrlMariaPurge
Var CtrlNsisCheck
Var CtrlNsisCombo
Var CtrlSelectAllBtn
Var CtrlSelectNoneBtn
Var CtrlRescanBtn
Var CtrlStatus

; Selections (1 = remove, 0 = keep)
Var RemovePhp
Var RemoveNode
Var RemovePython
Var RemoveMaria
Var RemoveNsis
Var PurgeMariaData
Var DryRunMode

; Detected counts & selected indices (-1 = all detected entries)
Var PhpCount
Var PhpSelIdx
Var PhpCustomDir
Var PhpHasAllItem

Var NodeCount
Var NodeSelIdx
Var NodeHasAllItem

Var PythonCount
Var PythonSelIdx
Var PythonHasAllItem

Var MariaCount
Var MariaSelIdx
Var MariaHasAllItem

Var NsisCount
Var NsisSelIdx
Var NsisHasAllItem

; CLI Parsing State
Var CliExplicitInclude
Var CliAll
Var CliIncPhp
Var CliIncNode
Var CliIncPython
Var CliIncMaria
Var CliIncNsis
Var CliNoPhp
Var CliNoNode
Var CliNoPython
Var CliNoMaria
Var CliNoNsis
Var CliPhpFilter
Var CliPhpDir
Var CliPythonFilter
Var CliMariaFilter

; Summary
Var FinishText
Var AnyFailure
Var DryRunArg
Var PurgeArg

; -----------------------------------------------------------------------------
; Modern UI Configuration
; -----------------------------------------------------------------------------
!define MUI_ABORTWARNING

!define MUI_WELCOMEPAGE_TITLE "Welcome to ${APP_NAME}"
!define MUI_WELCOMEPAGE_TEXT "This wizard scans your Windows x64 system and cleanly removes selected (partial) or all installed development runtimes:$\r$\n$\r$\n  - PHP (deletes chosen folder(s) and removes System PATH entries)$\r$\n  - Node.js (silent MSI uninstall + System PATH cleanup)$\r$\n  - Python (silent Burn/MSI uninstall + System PATH cleanup)$\r$\n  - MariaDB (stops service, MSI uninstall, PATH cleanup, optional data purge)$\r$\n  - NSIS (silent NSIS uninstall + System PATH cleanup)$\r$\n$\r$\nClick Next to scan your system for installed runtimes."

!define MUI_INSTFILESPAGE_FINISHHEADER_TEXT "Uninstall Complete"
!define MUI_INSTFILESPAGE_FINISHHEADER_SUBTEXT "Review the removal log below."

!define MUI_FINISHPAGE_TITLE "Uninstall Complete"
!define MUI_FINISHPAGE_TEXT "$FinishText"

!insertmacro MUI_PAGE_WELCOME
Page custom UninstallPageCreate UninstallPageLeave
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_LANGUAGE "English"

; -----------------------------------------------------------------------------
; Helper Functions
; -----------------------------------------------------------------------------

Function ResolvePowerShellExe
    IfFileExists "$WINDIR\Sysnative\WindowsPowerShell\v1.0\powershell.exe" 0 +3
        StrCpy $PsExe "$WINDIR\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
        Return
    StrCpy $PsExe "$SYSDIR\WindowsPowerShell\v1.0\powershell.exe"
FunctionEnd

Function ParseCommandLine
    Push $R0
    Push $R1

    ${GetParameters} $R0

    StrCpy $CliExplicitInclude 0
    StrCpy $CliAll 0
    StrCpy $CliIncPhp 0
    StrCpy $CliIncNode 0
    StrCpy $CliIncPython 0
    StrCpy $CliIncMaria 0
    StrCpy $CliIncNsis 0
    StrCpy $CliNoPhp 0
    StrCpy $CliNoNode 0
    StrCpy $CliNoPython 0
    StrCpy $CliNoMaria 0
    StrCpy $CliNoNsis 0
    StrCpy $CliPhpFilter ""
    StrCpy $CliPhpDir ""
    StrCpy $CliPythonFilter ""
    StrCpy $CliMariaFilter ""

    ClearErrors
    ${GetOptions} $R0 "/ALL" $R1
    ${IfNot} ${Errors}
        StrCpy $CliAll 1
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/DRYRUN" $R1
    ${IfNot} ${Errors}
        StrCpy $DryRunMode 1
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/PURGEDATA" $R1
    ${IfNot} ${Errors}
        StrCpy $PurgeMariaData 1
    ${EndIf}

    ; Include flags (partial mode)
    ClearErrors
    ${GetOptions} $R0 "/PHP=" $R1
    ${IfNot} ${Errors}
        StrCpy $CliExplicitInclude 1
        StrCpy $CliIncPhp 1
        StrCpy $CliPhpFilter $R1
    ${Else}
        ClearErrors
        ${GetOptions} $R0 "/PHP" $R1
        ${IfNot} ${Errors}
            StrCpy $CliExplicitInclude 1
            StrCpy $CliIncPhp 1
        ${EndIf}
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/PHPDIR=" $R1
    ${IfNot} ${Errors}
        StrCpy $CliExplicitInclude 1
        StrCpy $CliIncPhp 1
        StrCpy $CliPhpDir $R1
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/NODE" $R1
    ${IfNot} ${Errors}
        StrCpy $CliExplicitInclude 1
        StrCpy $CliIncNode 1
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/PYTHON=" $R1
    ${IfNot} ${Errors}
        StrCpy $CliExplicitInclude 1
        StrCpy $CliIncPython 1
        StrCpy $CliPythonFilter $R1
    ${Else}
        ClearErrors
        ${GetOptions} $R0 "/PYTHON" $R1
        ${IfNot} ${Errors}
            StrCpy $CliExplicitInclude 1
            StrCpy $CliIncPython 1
        ${EndIf}
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/MARIADB=" $R1
    ${IfNot} ${Errors}
        StrCpy $CliExplicitInclude 1
        StrCpy $CliIncMaria 1
        StrCpy $CliMariaFilter $R1
    ${Else}
        ClearErrors
        ${GetOptions} $R0 "/MARIADB" $R1
        ${IfNot} ${Errors}
            StrCpy $CliExplicitInclude 1
            StrCpy $CliIncMaria 1
        ${EndIf}
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/NSIS" $R1
    ${IfNot} ${Errors}
        StrCpy $CliExplicitInclude 1
        StrCpy $CliIncNsis 1
    ${EndIf}

    ; Exclude flags (mirror installer.nsi)
    ClearErrors
    ${GetOptions} $R0 "/NOPHP" $R1
    ${IfNot} ${Errors}
        StrCpy $CliNoPhp 1
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/NONODE" $R1
    ${IfNot} ${Errors}
        StrCpy $CliNoNode 1
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/NOPYTHON" $R1
    ${IfNot} ${Errors}
        StrCpy $CliNoPython 1
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/NOMARIADB" $R1
    ${IfNot} ${Errors}
        StrCpy $CliNoMaria 1
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/NONSIS" $R1
    ${IfNot} ${Errors}
        StrCpy $CliNoNsis 1
    ${EndIf}

    Pop $R1
    Pop $R0
FunctionEnd

Function ScanInstalledRuntimes
    Push $0
    Push $1

    IfSilent skip_scan_banner
        Banner::show /NOUNLOAD /set 76 "Scanning Installed Runtimes..." "Detecting PHP, Node.js, Python, MariaDB, and NSIS installations..."
    skip_scan_banner:

    Delete "$InstalledIni"
    nsExec::ExecToStack '"$PsExe" -NoProfile -ExecutionPolicy Bypass -File "$PLUGINSDIR\detect-installed.ps1" -OutputIni "$InstalledIni"'
    Pop $0
    Pop $1

    IfSilent skip_scan_destroy
        Banner::destroy
    skip_scan_destroy:

    IfFileExists "$InstalledIni" 0 scan_failed
        ReadINIStr $PhpCount "$InstalledIni" "PHP" "Count"
        ${If} $PhpCount == ""
            StrCpy $PhpCount 0
        ${EndIf}

        ReadINIStr $NodeCount "$InstalledIni" "Node" "Count"
        ${If} $NodeCount == ""
            StrCpy $NodeCount 0
        ${EndIf}

        ReadINIStr $PythonCount "$InstalledIni" "Python" "Count"
        ${If} $PythonCount == ""
            StrCpy $PythonCount 0
        ${EndIf}

        ReadINIStr $MariaCount "$InstalledIni" "MariaDB" "Count"
        ${If} $MariaCount == ""
            StrCpy $MariaCount 0
        ${EndIf}

        ReadINIStr $NsisCount "$InstalledIni" "NSIS" "Count"
        ${If} $NsisCount == ""
            StrCpy $NsisCount 0
        ${EndIf}

        StrCpy $ScanLoaded 1
        Goto scan_done

    scan_failed:
        StrCpy $PhpCount 0
        StrCpy $NodeCount 0
        StrCpy $PythonCount 0
        StrCpy $MariaCount 0
        StrCpy $NsisCount 0
        StrCpy $ScanLoaded 0

    scan_done:
    Pop $1
    Pop $0
FunctionEnd

Function ApplySelectionDefaultsAndCli
    Push $0
    Push $1
    Push $2

    ; Determine checkbox defaults
    ${If} $CliExplicitInclude == 1
    ${AndIf} $CliAll == 0
        StrCpy $RemovePhp $CliIncPhp
        StrCpy $RemoveNode $CliIncNode
        StrCpy $RemovePython $CliIncPython
        StrCpy $RemoveMaria $CliIncMaria
        StrCpy $RemoveNsis $CliIncNsis
    ${Else}
        ; Default (or /ALL): pre-select every detected runtime unless excluded
        ${If} $PhpCount > 0
            StrCpy $RemovePhp 1
        ${Else}
            StrCpy $RemovePhp 0
        ${EndIf}

        ${If} $NodeCount > 0
            StrCpy $RemoveNode 1
        ${Else}
            StrCpy $RemoveNode 0
        ${EndIf}

        ${If} $PythonCount > 0
            StrCpy $RemovePython 1
        ${Else}
            StrCpy $RemovePython 0
        ${EndIf}

        ${If} $MariaCount > 0
            StrCpy $RemoveMaria 1
        ${Else}
            StrCpy $RemoveMaria 0
        ${EndIf}

        ${If} $NsisCount > 0
            StrCpy $RemoveNsis 1
        ${Else}
            StrCpy $RemoveNsis 0
        ${EndIf}
    ${EndIf}

    ${If} $CliNoPhp == 1
        StrCpy $RemovePhp 0
    ${EndIf}
    ${If} $CliNoNode == 1
        StrCpy $RemoveNode 0
    ${EndIf}
    ${If} $CliNoPython == 1
        StrCpy $RemovePython 0
    ${EndIf}
    ${If} $CliNoMaria == 1
        StrCpy $RemoveMaria 0
    ${EndIf}
    ${If} $CliNoNsis == 1
        StrCpy $RemoveNsis 0
    ${EndIf}

    ; Default target index: -1 means ALL detected versions for that runtime
    StrCpy $PhpSelIdx -1
    StrCpy $NodeSelIdx -1
    StrCpy $PythonSelIdx -1
    StrCpy $MariaSelIdx -1
    StrCpy $NsisSelIdx -1
    StrCpy $PhpCustomDir ""

    ${If} $CliPhpDir != ""
        StrCpy $PhpCustomDir $CliPhpDir
    ${ElseIf} $CliPhpFilter != ""
    ${AndIf} $PhpCount > 0
        StrCpy $0 0
        ${DoWhile} $0 < $PhpCount
            ReadINIStr $1 "$InstalledIni" "PHP" "Branch_$0"
            ReadINIStr $2 "$InstalledIni" "PHP" "Version_$0"
            ${If} $1 == $CliPhpFilter
            ${OrIf} $2 == $CliPhpFilter
                StrCpy $PhpSelIdx $0
                ${ExitDo}
            ${EndIf}
            IntOp $0 $0 + 1
        ${Loop}
    ${ElseIf} $PhpCount == 1
        StrCpy $PhpSelIdx 0
    ${EndIf}

    ${If} $NodeCount == 1
        StrCpy $NodeSelIdx 0
    ${EndIf}

    ${If} $CliPythonFilter != ""
    ${AndIf} $PythonCount > 0
        StrCpy $0 0
        ${DoWhile} $0 < $PythonCount
            ReadINIStr $1 "$InstalledIni" "Python" "Branch_$0"
            ReadINIStr $2 "$InstalledIni" "Python" "Version_$0"
            ${If} $1 == $CliPythonFilter
            ${OrIf} $2 == $CliPythonFilter
                StrCpy $PythonSelIdx $0
                ${ExitDo}
            ${EndIf}
            IntOp $0 $0 + 1
        ${Loop}
    ${ElseIf} $PythonCount == 1
        StrCpy $PythonSelIdx 0
    ${EndIf}

    ${If} $CliMariaFilter != ""
    ${AndIf} $MariaCount > 0
        StrCpy $0 0
        ${DoWhile} $0 < $MariaCount
            ReadINIStr $1 "$InstalledIni" "MariaDB" "Branch_$0"
            ReadINIStr $2 "$InstalledIni" "MariaDB" "Version_$0"
            ${If} $1 == $CliMariaFilter
            ${OrIf} $2 == $CliMariaFilter
                StrCpy $MariaSelIdx $0
                ${ExitDo}
            ${EndIf}
            IntOp $0 $0 + 1
        ${Loop}
    ${ElseIf} $MariaCount == 1
        StrCpy $MariaSelIdx 0
    ${EndIf}

    ${If} $NsisCount == 1
        StrCpy $NsisSelIdx 0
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
        MessageBox MB_ICONSTOP|MB_OK "This uninstaller targets 64-bit Windows (x64) only."
        Abort
    ${EndIf}

    InitPluginsDir
    SetOutPath "$PLUGINSDIR"
    File "scripts\detect-installed.ps1"
    File "scripts\remove-from-path.ps1"
    File "scripts\uninstall-runtime.ps1"
    SetOutPath "$TEMP"

    Call ResolvePowerShellExe
    StrCpy $InstalledIni "$PLUGINSDIR\installed.ini"
    StrCpy $ScanLoaded 0
    StrCpy $PurgeMariaData 0
    StrCpy $DryRunMode 0
    StrCpy $AnyFailure 0
    StrCpy $FinishText "Selected runtimes have been removed."

    Call ParseCommandLine

    IfSilent 0 init_done
        Call ScanInstalledRuntimes
        Call ApplySelectionDefaultsAndCli
    init_done:
FunctionEnd

; -----------------------------------------------------------------------------
; Custom Page: Partial / All Uninstall Selection
; -----------------------------------------------------------------------------
Function PopulateUninstallControls
    Push $0
    Push $1
    Push $2

    SendMessage $CtrlPhpCombo ${CB_RESETCONTENT} 0 0
    SendMessage $CtrlNodeCombo ${CB_RESETCONTENT} 0 0
    SendMessage $CtrlPythonCombo ${CB_RESETCONTENT} 0 0
    SendMessage $CtrlMariaCombo ${CB_RESETCONTENT} 0 0
    SendMessage $CtrlNsisCombo ${CB_RESETCONTENT} 0 0

    ; --- PHP ---
    StrCpy $PhpHasAllItem 0
    ${If} $PhpCount > 1
        SendMessage $CtrlPhpCombo ${CB_ADDSTRING} 0 "STR:All detected PHP installations ($PhpCount)"
        StrCpy $PhpHasAllItem 1
    ${EndIf}
    ${If} $PhpCount > 0
        StrCpy $0 0
        ${DoWhile} $0 < $PhpCount
            ReadINIStr $1 "$InstalledIni" "PHP" "Label_$0"
            SendMessage $CtrlPhpCombo ${CB_ADDSTRING} 0 "STR:$1"
            IntOp $0 $0 + 1
        ${Loop}
        ${If} $PhpHasAllItem == 1
        ${AndIf} $PhpSelIdx == -1
            SendMessage $CtrlPhpCombo ${CB_SETCURSEL} 0 0
            ${NSD_SetText} $CtrlPhpDir "(All detected PHP folders)"
        ${Else}
            ${If} $PhpSelIdx < 0
                StrCpy $PhpSelIdx 0
            ${EndIf}
            IntOp $2 $PhpSelIdx + $PhpHasAllItem
            SendMessage $CtrlPhpCombo ${CB_SETCURSEL} $2 0
            ReadINIStr $1 "$InstalledIni" "PHP" "Dir_$PhpSelIdx"
            ${If} $PhpCustomDir != ""
                ${NSD_SetText} $CtrlPhpDir $PhpCustomDir
            ${Else}
                ${NSD_SetText} $CtrlPhpDir $1
            ${EndIf}
        ${EndIf}
    ${Else}
        SendMessage $CtrlPhpCombo ${CB_ADDSTRING} 0 "STR:(No PHP folder detected - use Browse...)"
        SendMessage $CtrlPhpCombo ${CB_SETCURSEL} 0 0
        ${NSD_SetText} $CtrlPhpDir $PhpCustomDir
    ${EndIf}

    ${If} $RemovePhp == 1
        ${NSD_SetState} $CtrlPhpCheck ${BST_CHECKED}
    ${Else}
        ${NSD_SetState} $CtrlPhpCheck ${BST_UNCHECKED}
    ${EndIf}

    ; --- Node.js ---
    StrCpy $NodeHasAllItem 0
    ${If} $NodeCount > 1
        SendMessage $CtrlNodeCombo ${CB_ADDSTRING} 0 "STR:All detected Node.js installations ($NodeCount)"
        StrCpy $NodeHasAllItem 1
    ${EndIf}
    ${If} $NodeCount > 0
        StrCpy $0 0
        ${DoWhile} $0 < $NodeCount
            ReadINIStr $1 "$InstalledIni" "Node" "Label_$0"
            SendMessage $CtrlNodeCombo ${CB_ADDSTRING} 0 "STR:$1"
            IntOp $0 $0 + 1
        ${Loop}
        SendMessage $CtrlNodeCombo ${CB_SETCURSEL} 0 0
    ${Else}
        SendMessage $CtrlNodeCombo ${CB_ADDSTRING} 0 "STR:(Not detected)"
        SendMessage $CtrlNodeCombo ${CB_SETCURSEL} 0 0
        StrCpy $RemoveNode 0
    ${EndIf}
    ${If} $RemoveNode == 1
        ${NSD_SetState} $CtrlNodeCheck ${BST_CHECKED}
    ${Else}
        ${NSD_SetState} $CtrlNodeCheck ${BST_UNCHECKED}
    ${EndIf}

    ; --- Python ---
    StrCpy $PythonHasAllItem 0
    ${If} $PythonCount > 1
        SendMessage $CtrlPythonCombo ${CB_ADDSTRING} 0 "STR:All detected Python installations ($PythonCount)"
        StrCpy $PythonHasAllItem 1
    ${EndIf}
    ${If} $PythonCount > 0
        StrCpy $0 0
        ${DoWhile} $0 < $PythonCount
            ReadINIStr $1 "$InstalledIni" "Python" "Label_$0"
            SendMessage $CtrlPythonCombo ${CB_ADDSTRING} 0 "STR:$1"
            IntOp $0 $0 + 1
        ${Loop}
        ${If} $PythonHasAllItem == 1
        ${AndIf} $PythonSelIdx == -1
            SendMessage $CtrlPythonCombo ${CB_SETCURSEL} 0 0
        ${Else}
            ${If} $PythonSelIdx < 0
                StrCpy $PythonSelIdx 0
            ${EndIf}
            IntOp $2 $PythonSelIdx + $PythonHasAllItem
            SendMessage $CtrlPythonCombo ${CB_SETCURSEL} $2 0
        ${EndIf}
    ${Else}
        SendMessage $CtrlPythonCombo ${CB_ADDSTRING} 0 "STR:(Not detected)"
        SendMessage $CtrlPythonCombo ${CB_SETCURSEL} 0 0
        StrCpy $RemovePython 0
    ${EndIf}
    ${If} $RemovePython == 1
        ${NSD_SetState} $CtrlPythonCheck ${BST_CHECKED}
    ${Else}
        ${NSD_SetState} $CtrlPythonCheck ${BST_UNCHECKED}
    ${EndIf}

    ; --- MariaDB ---
    StrCpy $MariaHasAllItem 0
    ${If} $MariaCount > 1
        SendMessage $CtrlMariaCombo ${CB_ADDSTRING} 0 "STR:All detected MariaDB installations ($MariaCount)"
        StrCpy $MariaHasAllItem 1
    ${EndIf}
    ${If} $MariaCount > 0
        StrCpy $0 0
        ${DoWhile} $0 < $MariaCount
            ReadINIStr $1 "$InstalledIni" "MariaDB" "Label_$0"
            SendMessage $CtrlMariaCombo ${CB_ADDSTRING} 0 "STR:$1"
            IntOp $0 $0 + 1
        ${Loop}
        ${If} $MariaHasAllItem == 1
        ${AndIf} $MariaSelIdx == -1
            SendMessage $CtrlMariaCombo ${CB_SETCURSEL} 0 0
        ${Else}
            ${If} $MariaSelIdx < 0
                StrCpy $MariaSelIdx 0
            ${EndIf}
            IntOp $2 $MariaSelIdx + $MariaHasAllItem
            SendMessage $CtrlMariaCombo ${CB_SETCURSEL} $2 0
        ${EndIf}
    ${Else}
        SendMessage $CtrlMariaCombo ${CB_ADDSTRING} 0 "STR:(Not detected)"
        SendMessage $CtrlMariaCombo ${CB_SETCURSEL} 0 0
        StrCpy $RemoveMaria 0
    ${EndIf}
    ${If} $RemoveMaria == 1
        ${NSD_SetState} $CtrlMariaCheck ${BST_CHECKED}
    ${Else}
        ${NSD_SetState} $CtrlMariaCheck ${BST_UNCHECKED}
    ${EndIf}
    ${If} $PurgeMariaData == 1
        ${NSD_SetState} $CtrlMariaPurge ${BST_CHECKED}
    ${Else}
        ${NSD_SetState} $CtrlMariaPurge ${BST_UNCHECKED}
    ${EndIf}

    ; --- NSIS ---
    StrCpy $NsisHasAllItem 0
    ${If} $NsisCount > 1
        SendMessage $CtrlNsisCombo ${CB_ADDSTRING} 0 "STR:All detected NSIS installations ($NsisCount)"
        StrCpy $NsisHasAllItem 1
    ${EndIf}
    ${If} $NsisCount > 0
        StrCpy $0 0
        ${DoWhile} $0 < $NsisCount
            ReadINIStr $1 "$InstalledIni" "NSIS" "Label_$0"
            SendMessage $CtrlNsisCombo ${CB_ADDSTRING} 0 "STR:$1"
            IntOp $0 $0 + 1
        ${Loop}
        SendMessage $CtrlNsisCombo ${CB_SETCURSEL} 0 0
    ${Else}
        SendMessage $CtrlNsisCombo ${CB_ADDSTRING} 0 "STR:(Not detected)"
        SendMessage $CtrlNsisCombo ${CB_SETCURSEL} 0 0
        StrCpy $RemoveNsis 0
    ${EndIf}
    ${If} $RemoveNsis == 1
        ${NSD_SetState} $CtrlNsisCheck ${BST_CHECKED}
    ${Else}
        ${NSD_SetState} $CtrlNsisCheck ${BST_UNCHECKED}
    ${EndIf}

    ${If} $ScanLoaded == 1
        ${NSD_SetText} $CtrlStatus "Found: $PhpCount PHP, $NodeCount Node, $PythonCount Py, $MariaCount MDB, $NsisCount NSIS."
    ${Else}
        ${NSD_SetText} $CtrlStatus "Scan failed. Click Rescan or Browse for PHP folder."
    ${EndIf}

    Call SyncUninstallControlStates

    Pop $2
    Pop $1
    Pop $0
FunctionEnd

Function SyncUninstallControlStates
    Push $0

    ; PHP (always allow checking so user can browse to custom folder)
    ${NSD_GetState} $CtrlPhpCheck $0
    ${If} $0 == ${BST_CHECKED}
        ${If} $PhpCount > 0
            EnableWindow $CtrlPhpCombo 1
        ${Else}
            EnableWindow $CtrlPhpCombo 0
        ${EndIf}
        EnableWindow $CtrlPhpDir 1
        EnableWindow $CtrlPhpBrowse 1
    ${Else}
        EnableWindow $CtrlPhpCombo 0
        EnableWindow $CtrlPhpDir 0
        EnableWindow $CtrlPhpBrowse 0
    ${EndIf}

    ; Node.js
    ${If} $NodeCount == 0
        EnableWindow $CtrlNodeCheck 0
        EnableWindow $CtrlNodeCombo 0
    ${Else}
        EnableWindow $CtrlNodeCheck 1
        ${NSD_GetState} $CtrlNodeCheck $0
        ${If} $0 == ${BST_CHECKED}
            EnableWindow $CtrlNodeCombo 1
        ${Else}
            EnableWindow $CtrlNodeCombo 0
        ${EndIf}
    ${EndIf}

    ; Python
    ${If} $PythonCount == 0
        EnableWindow $CtrlPythonCheck 0
        EnableWindow $CtrlPythonCombo 0
    ${Else}
        EnableWindow $CtrlPythonCheck 1
        ${NSD_GetState} $CtrlPythonCheck $0
        ${If} $0 == ${BST_CHECKED}
            EnableWindow $CtrlPythonCombo 1
        ${Else}
            EnableWindow $CtrlPythonCombo 0
        ${EndIf}
    ${EndIf}

    ; MariaDB
    ${If} $MariaCount == 0
        EnableWindow $CtrlMariaCheck 0
        EnableWindow $CtrlMariaCombo 0
        EnableWindow $CtrlMariaPurge 0
    ${Else}
        EnableWindow $CtrlMariaCheck 1
        ${NSD_GetState} $CtrlMariaCheck $0
        ${If} $0 == ${BST_CHECKED}
            EnableWindow $CtrlMariaCombo 1
            EnableWindow $CtrlMariaPurge 1
        ${Else}
            EnableWindow $CtrlMariaCombo 0
            EnableWindow $CtrlMariaPurge 0
        ${EndIf}
    ${EndIf}

    ; NSIS
    ${If} $NsisCount == 0
        EnableWindow $CtrlNsisCheck 0
        EnableWindow $CtrlNsisCombo 0
    ${Else}
        EnableWindow $CtrlNsisCheck 1
        ${NSD_GetState} $CtrlNsisCheck $0
        ${If} $0 == ${BST_CHECKED}
            EnableWindow $CtrlNsisCombo 1
        ${Else}
            EnableWindow $CtrlNsisCombo 0
        ${EndIf}
    ${EndIf}

    Pop $0
FunctionEnd

Function OnAnyToggle
    Call SyncUninstallControlStates
FunctionEnd

Function OnPhpComboChange
    Push $0
    Push $1
    SendMessage $CtrlPhpCombo ${CB_GETCURSEL} 0 0 $0
    ${If} $PhpHasAllItem == 1
    ${AndIf} $0 == 0
        ${NSD_SetText} $CtrlPhpDir "(All detected PHP folders)"
    ${ElseIf} $0 >= 0
        IntOp $0 $0 - $PhpHasAllItem
        ReadINIStr $1 "$InstalledIni" "PHP" "Dir_$0"
        ${NSD_SetText} $CtrlPhpDir $1
    ${EndIf}
    Pop $1
    Pop $0
FunctionEnd

Function OnPhpBrowseClick
    Push $0
    ${NSD_GetText} $CtrlPhpDir $0
    ${If} $0 == "(All detected PHP folders)"
        StrCpy $0 "C:\"
    ${EndIf}
    nsDialogs::SelectFolderDialog "Select PHP installation folder to remove" "$0"
    Pop $0
    ${If} $0 != "error"
        ${NSD_SetText} $CtrlPhpDir $0
    ${EndIf}
    Pop $0
FunctionEnd

Function OnSelectAllClick
    ${If} $PhpCount > 0
        ${NSD_SetState} $CtrlPhpCheck ${BST_CHECKED}
        ${If} $PhpHasAllItem == 1
            SendMessage $CtrlPhpCombo ${CB_SETCURSEL} 0 0
            ${NSD_SetText} $CtrlPhpDir "(All detected PHP folders)"
        ${EndIf}
    ${EndIf}
    ${If} $NodeCount > 0
        ${NSD_SetState} $CtrlNodeCheck ${BST_CHECKED}
        SendMessage $CtrlNodeCombo ${CB_SETCURSEL} 0 0
    ${EndIf}
    ${If} $PythonCount > 0
        ${NSD_SetState} $CtrlPythonCheck ${BST_CHECKED}
        SendMessage $CtrlPythonCombo ${CB_SETCURSEL} 0 0
    ${EndIf}
    ${If} $MariaCount > 0
        ${NSD_SetState} $CtrlMariaCheck ${BST_CHECKED}
        SendMessage $CtrlMariaCombo ${CB_SETCURSEL} 0 0
    ${EndIf}
    ${If} $NsisCount > 0
        ${NSD_SetState} $CtrlNsisCheck ${BST_CHECKED}
        SendMessage $CtrlNsisCombo ${CB_SETCURSEL} 0 0
    ${EndIf}
    Call SyncUninstallControlStates
FunctionEnd

Function OnSelectNoneClick
    ${NSD_SetState} $CtrlPhpCheck ${BST_UNCHECKED}
    ${NSD_SetState} $CtrlNodeCheck ${BST_UNCHECKED}
    ${NSD_SetState} $CtrlPythonCheck ${BST_UNCHECKED}
    ${NSD_SetState} $CtrlMariaCheck ${BST_UNCHECKED}
    ${NSD_SetState} $CtrlNsisCheck ${BST_UNCHECKED}
    Call SyncUninstallControlStates
FunctionEnd

Function OnRescanClick
    ${NSD_SetText} $CtrlStatus "Scanning installed runtimes..."
    EnableWindow $CtrlRescanBtn 0
    Call ScanInstalledRuntimes
    Call ApplySelectionDefaultsAndCli
    Call PopulateUninstallControls
    EnableWindow $CtrlRescanBtn 1
FunctionEnd

Function UninstallPageCreate
    !insertmacro MUI_HEADER_TEXT "Select Runtimes to Uninstall (Partial or All)" "Check the runtimes you want to remove, or click Select All."

    ${If} $ScanLoaded == 0
        Call ScanInstalledRuntimes
        Call ApplySelectionDefaultsAndCli
    ${EndIf}

    nsDialogs::Create 1018
    Pop $Dialog
    ${If} $Dialog == error
        Abort
    ${EndIf}

    ; --- PHP Group (y=0..35) ---
    ${NSD_CreateGroupBox} 0u 0u 300u 35u "PHP (Folder + System PATH)"
    Pop $0

    ${NSD_CreateCheckbox} 8u 8u 78u 9u "Uninstall PHP"
    Pop $CtrlPhpCheck
    ${NSD_OnClick} $CtrlPhpCheck OnAnyToggle

    ${NSD_CreateLabel} 88u 9u 30u 9u "Target:"
    Pop $0

    ${NSD_CreateDropList} 118u 7u 174u 80u ""
    Pop $CtrlPhpCombo
    ${NSD_OnChange} $CtrlPhpCombo OnPhpComboChange

    ${NSD_CreateLabel} 8u 22u 30u 9u "Folder:"
    Pop $0

    ${NSD_CreateText} 40u 20u 200u 11u ""
    Pop $CtrlPhpDir

    ${NSD_CreateButton} 244u 20u 48u 12u "Browse..."
    Pop $CtrlPhpBrowse
    ${NSD_OnClick} $CtrlPhpBrowse OnPhpBrowseClick

    ; --- Node.js Group (y=36..56) ---
    ${NSD_CreateGroupBox} 0u 36u 300u 20u "Node.js (MSI + System PATH)"
    Pop $0

    ${NSD_CreateCheckbox} 8u 44u 78u 9u "Uninstall Node.js"
    Pop $CtrlNodeCheck
    ${NSD_OnClick} $CtrlNodeCheck OnAnyToggle

    ${NSD_CreateDropList} 92u 42u 200u 70u ""
    Pop $CtrlNodeCombo

    ; --- Python Group (y=57..77) ---
    ${NSD_CreateGroupBox} 0u 57u 300u 20u "Python (Quiet Uninstall + System PATH)"
    Pop $0

    ${NSD_CreateCheckbox} 8u 65u 78u 9u "Uninstall Python"
    Pop $CtrlPythonCheck
    ${NSD_OnClick} $CtrlPythonCheck OnAnyToggle

    ${NSD_CreateDropList} 92u 63u 200u 70u ""
    Pop $CtrlPythonCombo

    ; --- MariaDB Group (y=78..107) ---
    ${NSD_CreateGroupBox} 0u 78u 300u 29u "MariaDB (Service + MSI + System PATH)"
    Pop $0

    ${NSD_CreateCheckbox} 8u 85u 78u 9u "Uninstall MariaDB"
    Pop $CtrlMariaCheck
    ${NSD_OnClick} $CtrlMariaCheck OnAnyToggle

    ${NSD_CreateDropList} 92u 83u 200u 70u ""
    Pop $CtrlMariaCombo

    ${NSD_CreateCheckbox} 8u 96u 240u 9u "Also delete MariaDB data directory (databases)"
    Pop $CtrlMariaPurge

    ; --- NSIS Group (y=108..127) ---
    ${NSD_CreateGroupBox} 0u 108u 300u 19u "NSIS (Quiet Uninstall + System PATH)"
    Pop $0

    ${NSD_CreateCheckbox} 8u 115u 78u 9u "Uninstall NSIS"
    Pop $CtrlNsisCheck
    ${NSD_OnClick} $CtrlNsisCheck OnAnyToggle

    ${NSD_CreateDropList} 92u 113u 200u 70u ""
    Pop $CtrlNsisCombo

    ; --- Bottom Bar (y=129..140) ---
    ${NSD_CreateButton} 0u 129u 46u 11u "Select All"
    Pop $CtrlSelectAllBtn
    ${NSD_OnClick} $CtrlSelectAllBtn OnSelectAllClick

    ${NSD_CreateButton} 49u 129u 48u 11u "Select None"
    Pop $CtrlSelectNoneBtn
    ${NSD_OnClick} $CtrlSelectNoneBtn OnSelectNoneClick

    ${NSD_CreateButton} 100u 129u 40u 11u "Rescan"
    Pop $CtrlRescanBtn
    ${NSD_OnClick} $CtrlRescanBtn OnRescanClick

    ${NSD_CreateLabel} 145u 131u 155u 9u ""
    Pop $CtrlStatus

    Call PopulateUninstallControls

    nsDialogs::Show
FunctionEnd

Function UninstallPageLeave
    Push $0
    Push $1
    Push $2

    ${NSD_GetState} $CtrlPhpCheck $0
    ${If} $0 == ${BST_CHECKED}
        StrCpy $RemovePhp 1
    ${Else}
        StrCpy $RemovePhp 0
    ${EndIf}

    ${NSD_GetState} $CtrlNodeCheck $0
    ${If} $0 == ${BST_CHECKED}
        StrCpy $RemoveNode 1
    ${Else}
        StrCpy $RemoveNode 0
    ${EndIf}

    ${NSD_GetState} $CtrlPythonCheck $0
    ${If} $0 == ${BST_CHECKED}
        StrCpy $RemovePython 1
    ${Else}
        StrCpy $RemovePython 0
    ${EndIf}

    ${NSD_GetState} $CtrlMariaCheck $0
    ${If} $0 == ${BST_CHECKED}
        StrCpy $RemoveMaria 1
    ${Else}
        StrCpy $RemoveMaria 0
    ${EndIf}

    ${NSD_GetState} $CtrlMariaPurge $0
    ${If} $0 == ${BST_CHECKED}
        StrCpy $PurgeMariaData 1
    ${Else}
        StrCpy $PurgeMariaData 0
    ${EndIf}

    ${NSD_GetState} $CtrlNsisCheck $0
    ${If} $0 == ${BST_CHECKED}
        StrCpy $RemoveNsis 1
    ${Else}
        StrCpy $RemoveNsis 0
    ${EndIf}

    ${If} $RemovePhp == 0
    ${AndIf} $RemoveNode == 0
    ${AndIf} $RemovePython == 0
    ${AndIf} $RemoveMaria == 0
    ${AndIf} $RemoveNsis == 0
        MessageBox MB_ICONEXCLAMATION|MB_OK "Please select at least one runtime to uninstall."
        Pop $2
        Pop $1
        Pop $0
        Abort
    ${EndIf}

    ; Resolve PHP selection
    StrCpy $PhpCustomDir ""
    ${If} $RemovePhp == 1
        ${NSD_GetText} $CtrlPhpDir $1
        SendMessage $CtrlPhpCombo ${CB_GETCURSEL} 0 0 $0
        ${If} $PhpHasAllItem == 1
        ${AndIf} $0 == 0
        ${AndIf} $1 == "(All detected PHP folders)"
            StrCpy $PhpSelIdx -1
        ${Else}
            ${If} $1 == ""
            ${OrIf} $1 == "(All detected PHP folders)"
                MessageBox MB_ICONEXCLAMATION|MB_OK "Please specify a PHP installation folder to remove, or uncheck PHP."
                Pop $2
                Pop $1
                Pop $0
                Abort
            ${EndIf}
            StrCpy $PhpCustomDir $1
        ${EndIf}
    ${EndIf}

    ; Resolve Node selection
    ${If} $RemoveNode == 1
        SendMessage $CtrlNodeCombo ${CB_GETCURSEL} 0 0 $0
        ${If} $NodeHasAllItem == 1
        ${AndIf} $0 == 0
            StrCpy $NodeSelIdx -1
        ${Else}
            IntOp $NodeSelIdx $0 - $NodeHasAllItem
        ${EndIf}
    ${EndIf}

    ; Resolve Python selection
    ${If} $RemovePython == 1
        SendMessage $CtrlPythonCombo ${CB_GETCURSEL} 0 0 $0
        ${If} $PythonHasAllItem == 1
        ${AndIf} $0 == 0
            StrCpy $PythonSelIdx -1
        ${Else}
            IntOp $PythonSelIdx $0 - $PythonHasAllItem
        ${EndIf}
    ${EndIf}

    ; Resolve MariaDB selection
    ${If} $RemoveMaria == 1
        SendMessage $CtrlMariaCombo ${CB_GETCURSEL} 0 0 $0
        ${If} $MariaHasAllItem == 1
        ${AndIf} $0 == 0
            StrCpy $MariaSelIdx -1
        ${Else}
            IntOp $MariaSelIdx $0 - $MariaHasAllItem
        ${EndIf}
    ${EndIf}

    ; Resolve NSIS selection
    ${If} $RemoveNsis == 1
        SendMessage $CtrlNsisCombo ${CB_GETCURSEL} 0 0 $0
        ${If} $NsisHasAllItem == 1
        ${AndIf} $0 == 0
            StrCpy $NsisSelIdx -1
        ${Else}
            IntOp $NsisSelIdx $0 - $NsisHasAllItem
        ${EndIf}
    ${EndIf}

    ; Build confirmation prompt
    StrCpy $2 "The following runtimes will be uninstalled:$\r$\n"
    ${If} $RemovePhp == 1
        ${If} $PhpCustomDir != ""
            StrCpy $2 "$2$\r$\n  - PHP ($PhpCustomDir)"
        ${Else}
            StrCpy $2 "$2$\r$\n  - PHP (all $PhpCount detected folders)"
        ${EndIf}
    ${EndIf}
    ${If} $RemoveNode == 1
        StrCpy $2 "$2$\r$\n  - Node.js"
    ${EndIf}
    ${If} $RemovePython == 1
        ${If} $PythonSelIdx == -1
            StrCpy $2 "$2$\r$\n  - Python (all $PythonCount detected versions)"
        ${Else}
            ReadINIStr $1 "$InstalledIni" "Python" "Label_$PythonSelIdx"
            StrCpy $2 "$2$\r$\n  - $1"
        ${EndIf}
    ${EndIf}
    ${If} $RemoveMaria == 1
        ${If} $PurgeMariaData == 1
            StrCpy $2 "$2$\r$\n  - MariaDB (INCLUDING database data folder)"
        ${Else}
            StrCpy $2 "$2$\r$\n  - MariaDB (preserving data folder)"
        ${EndIf}
    ${EndIf}
    ${If} $RemoveNsis == 1
        ${If} $NsisSelIdx == -1
            StrCpy $2 "$2$\r$\n  - NSIS (all $NsisCount detected installations)"
        ${Else}
            ReadINIStr $1 "$InstalledIni" "NSIS" "Label_$NsisSelIdx"
            StrCpy $2 "$2$\r$\n  - $1"
        ${EndIf}
    ${EndIf}

    ${If} $DryRunMode == 1
        StrCpy $2 "$2$\r$\n$\r$\n[DRY-RUN MODE: No files or registry keys will be modified.]"
    ${EndIf}
    StrCpy $2 "$2$\r$\n$\r$\nContinue?"

    MessageBox MB_ICONQUESTION|MB_YESNO "$2" IDYES confirm_ok
        Pop $2
        Pop $1
        Pop $0
        Abort
    confirm_ok:

    Pop $2
    Pop $1
    Pop $0
FunctionEnd

; -----------------------------------------------------------------------------
; Main Uninstall Section
; -----------------------------------------------------------------------------
Section "Uninstall Selected Runtimes" SecUninstall
    StrCpy $FinishText "Summary of uninstall operations:$\r$\n"
    StrCpy $AnyFailure 0

    ${If} $DryRunMode == 1
        StrCpy $DryRunArg "-DryRun"
        DetailPrint "*** DRY-RUN MODE ENABLED: No changes will be applied ***"
    ${Else}
        StrCpy $DryRunArg ""
    ${EndIf}

    ${If} $PurgeMariaData == 1
        StrCpy $PurgeArg "-RemoveData"
    ${Else}
        StrCpy $PurgeArg ""
    ${EndIf}

    ; =========================================================================
    ; 1. PHP
    ; =========================================================================
    ${If} $RemovePhp == 1
        DetailPrint "============================================================"
        ${If} $PhpCustomDir != ""
            DetailPrint "Uninstalling PHP at $PhpCustomDir ..."
            nsExec::ExecToLog '"$PsExe" -NoProfile -ExecutionPolicy Bypass -File "$PLUGINSDIR\uninstall-runtime.ps1" -Runtime PHP -TargetDir "$PhpCustomDir" $DryRunArg'
            Pop $0
            ${If} $0 == 0
                StrCpy $FinishText "$FinishText$\r$\n  [OK] PHP removed ($PhpCustomDir)"
            ${Else}
                StrCpy $AnyFailure 1
                StrCpy $FinishText "$FinishText$\r$\n  [FAILED] PHP ($PhpCustomDir, exit code $0)"
            ${EndIf}
        ${ElseIf} $PhpCount > 0
            StrCpy $R0 0
            ${DoWhile} $R0 < $PhpCount
                ${If} $PhpSelIdx == -1
                ${OrIf} $PhpSelIdx == $R0
                    ReadINIStr $R1 "$InstalledIni" "PHP" "Dir_$R0"
                    ReadINIStr $R2 "$InstalledIni" "PHP" "Version_$R0"
                    DetailPrint "Uninstalling PHP $R2 at $R1 ..."
                    nsExec::ExecToLog '"$PsExe" -NoProfile -ExecutionPolicy Bypass -File "$PLUGINSDIR\uninstall-runtime.ps1" -Runtime PHP -TargetDir "$R1" $DryRunArg'
                    Pop $0
                    ${If} $0 == 0
                        StrCpy $FinishText "$FinishText$\r$\n  [OK] PHP $R2 removed ($R1)"
                    ${Else}
                        StrCpy $AnyFailure 1
                        StrCpy $FinishText "$FinishText$\r$\n  [FAILED] PHP $R2 ($R1, exit code $0)"
                    ${EndIf}
                ${EndIf}
                IntOp $R0 $R0 + 1
            ${Loop}
        ${Else}
            DetailPrint "No PHP installation detected to uninstall."
            StrCpy $FinishText "$FinishText$\r$\n  [SKIP] PHP (not detected)"
        ${EndIf}
    ${EndIf}

    ; =========================================================================
    ; 2. Node.js
    ; =========================================================================
    ${If} $RemoveNode == 1
        DetailPrint "============================================================"
        ${If} $NodeCount > 0
            StrCpy $R0 0
            ${DoWhile} $R0 < $NodeCount
                ${If} $NodeSelIdx == -1
                ${OrIf} $NodeSelIdx == $R0
                    ReadINIStr $R1 "$InstalledIni" "Node" "Label_$R0"
                    DetailPrint "Uninstalling $R1 ..."
                    nsExec::ExecToLog '"$PsExe" -NoProfile -ExecutionPolicy Bypass -File "$PLUGINSDIR\uninstall-runtime.ps1" -Runtime Node -IniFile "$InstalledIni" -Index $R0 $DryRunArg'
                    Pop $0
                    ${If} $0 == 0
                        StrCpy $FinishText "$FinishText$\r$\n  [OK] $R1 removed"
                    ${ElseIf} $0 == 3010
                        SetRebootFlag true
                        StrCpy $FinishText "$FinishText$\r$\n  [OK] $R1 removed (reboot recommended)"
                    ${Else}
                        StrCpy $AnyFailure 1
                        StrCpy $FinishText "$FinishText$\r$\n  [FAILED] $R1 (exit code $0)"
                    ${EndIf}
                ${EndIf}
                IntOp $R0 $R0 + 1
            ${Loop}
        ${Else}
            DetailPrint "No Node.js installation detected to uninstall."
            StrCpy $FinishText "$FinishText$\r$\n  [SKIP] Node.js (not detected)"
        ${EndIf}
    ${EndIf}

    ; =========================================================================
    ; 3. Python
    ; =========================================================================
    ${If} $RemovePython == 1
        DetailPrint "============================================================"
        ${If} $PythonCount > 0
            StrCpy $R0 0
            ${DoWhile} $R0 < $PythonCount
                ${If} $PythonSelIdx == -1
                ${OrIf} $PythonSelIdx == $R0
                    ReadINIStr $R1 "$InstalledIni" "Python" "Label_$R0"
                    DetailPrint "Uninstalling $R1 ..."
                    nsExec::ExecToLog '"$PsExe" -NoProfile -ExecutionPolicy Bypass -File "$PLUGINSDIR\uninstall-runtime.ps1" -Runtime Python -IniFile "$InstalledIni" -Index $R0 $DryRunArg'
                    Pop $0
                    ${If} $0 == 0
                        StrCpy $FinishText "$FinishText$\r$\n  [OK] $R1 removed"
                    ${ElseIf} $0 == 3010
                        SetRebootFlag true
                        StrCpy $FinishText "$FinishText$\r$\n  [OK] $R1 removed (reboot recommended)"
                    ${Else}
                        StrCpy $AnyFailure 1
                        StrCpy $FinishText "$FinishText$\r$\n  [FAILED] $R1 (exit code $0)"
                    ${EndIf}
                ${EndIf}
                IntOp $R0 $R0 + 1
            ${Loop}
        ${Else}
            DetailPrint "No Python installation detected to uninstall."
            StrCpy $FinishText "$FinishText$\r$\n  [SKIP] Python (not detected)"
        ${EndIf}
    ${EndIf}

    ; =========================================================================
    ; 4. MariaDB
    ; =========================================================================
    ${If} $RemoveMaria == 1
        DetailPrint "============================================================"
        ${If} $MariaCount > 0
            StrCpy $R0 0
            ${DoWhile} $R0 < $MariaCount
                ${If} $MariaSelIdx == -1
                ${OrIf} $MariaSelIdx == $R0
                    ReadINIStr $R1 "$InstalledIni" "MariaDB" "Label_$R0"
                    DetailPrint "Uninstalling $R1 ..."
                    nsExec::ExecToLog '"$PsExe" -NoProfile -ExecutionPolicy Bypass -File "$PLUGINSDIR\uninstall-runtime.ps1" -Runtime MariaDB -IniFile "$InstalledIni" -Index $R0 $PurgeArg $DryRunArg'
                    Pop $0
                    ${If} $0 == 0
                        StrCpy $FinishText "$FinishText$\r$\n  [OK] $R1 removed"
                    ${ElseIf} $0 == 3010
                        SetRebootFlag true
                        StrCpy $FinishText "$FinishText$\r$\n  [OK] $R1 removed (reboot recommended)"
                    ${Else}
                        StrCpy $AnyFailure 1
                        StrCpy $FinishText "$FinishText$\r$\n  [FAILED] $R1 (exit code $0)"
                    ${EndIf}
                ${EndIf}
                IntOp $R0 $R0 + 1
            ${Loop}
        ${Else}
            DetailPrint "No MariaDB installation detected to uninstall."
            StrCpy $FinishText "$FinishText$\r$\n  [SKIP] MariaDB (not detected)"
        ${EndIf}
    ${EndIf}

    ; =========================================================================
    ; 5. NSIS
    ; =========================================================================
    ${If} $RemoveNsis == 1
        DetailPrint "============================================================"
        ${If} $NsisCount > 0
            StrCpy $R0 0
            ${DoWhile} $R0 < $NsisCount
                ${If} $NsisSelIdx == -1
                ${OrIf} $NsisSelIdx == $R0
                    ReadINIStr $R1 "$InstalledIni" "NSIS" "Label_$R0"
                    DetailPrint "Uninstalling $R1 ..."
                    nsExec::ExecToLog '"$PsExe" -NoProfile -ExecutionPolicy Bypass -File "$PLUGINSDIR\uninstall-runtime.ps1" -Runtime NSIS -IniFile "$InstalledIni" -Index $R0 $DryRunArg'
                    Pop $0
                    ${If} $0 == 0
                        StrCpy $FinishText "$FinishText$\r$\n  [OK] $R1 removed"
                    ${ElseIf} $0 == 3010
                        SetRebootFlag true
                        StrCpy $FinishText "$FinishText$\r$\n  [OK] $R1 removed (reboot recommended)"
                    ${Else}
                        StrCpy $AnyFailure 1
                        StrCpy $FinishText "$FinishText$\r$\n  [FAILED] $R1 (exit code $0)"
                    ${EndIf}
                ${EndIf}
                IntOp $R0 $R0 + 1
            ${Loop}
        ${Else}
            DetailPrint "No NSIS installation detected to uninstall."
            StrCpy $FinishText "$FinishText$\r$\n  [SKIP] NSIS (not detected)"
        ${EndIf}
    ${EndIf}

    ; Broadcast updated System PATH to open shells/Explorer
    ${If} $DryRunMode == 0
        SendMessage ${HWND_BROADCAST} ${WM_WININICHANGE} 0 "STR:Environment" /TIMEOUT=5000
    ${EndIf}

    ${If} $DryRunMode == 1
        StrCpy $FinishText "$FinishText$\r$\n$\r$\nDry-run complete. No changes were made."
    ${ElseIf} $AnyFailure == 0
        StrCpy $FinishText "$FinishText$\r$\n$\r$\nOpen a new terminal window to see the updated PATH."
    ${Else}
        StrCpy $FinishText "$FinishText$\r$\n$\r$\nOne or more removals failed. Review the log or retry."
        SetErrorLevel 1
    ${EndIf}
SectionEnd
