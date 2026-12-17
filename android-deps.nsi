; =============================================================================
; Android Build Dependencies Installer / Uninstaller (NSIS 3.x / MUI2)
; Headless Android APK build toolchain (no Android Studio required):
;   Install / Update mode:
;     1. Eclipse Temurin JDK LTS (17 / 21 x64 zip -> JAVA_HOME + System PATH)
;     2. Android SDK Command-Line Tools (dl.google.com repository2-3.xml ->
;        <SdkDir>\cmdline-tools\latest + ANDROID_HOME / ANDROID_SDK_ROOT + PATH)
;     3. Android SDK Packages via sdkmanager (platform-tools / adb,
;        platforms;android-XX, matching build-tools;XX.Y.Z, auto-accept licenses)
;   Uninstall mode:
;     - Detects installed JDK(s), Android SDK(s), and Gradle user cache
;     - Safely removes selected items, stops adb, cleans PATH & env vars
;     - Optional Gradle cache purge & Dry Run preview mode
; =============================================================================

Unicode true

!include "MUI2.nsh"
!include "nsDialogs.nsh"
!include "LogicLib.nsh"
!include "WinMessages.nsh"
!include "FileFunc.nsh"
!include "x64.nsh"

!define APP_NAME "Android Dependencies Installer"
!define APP_VERSION "1.0.0"

Name "${APP_NAME}"
Caption "${APP_NAME} (JDK, Android SDK, platform-tools, build-tools)"
OutFile "dist\AndroidDepsInstaller.exe"
RequestExecutionLevel admin
ShowInstDetails show
SetCompressor /SOLID lzma
BrandingText "${APP_NAME} ${APP_VERSION}"

; -----------------------------------------------------------------------------
; Global Variables (declared before MUI_PAGE_* macros)
; -----------------------------------------------------------------------------
Var PsExe
Var VersionsIni
Var InstalledIni
Var FeedsLoaded
Var ScanLoaded
Var Dialog

; Mode: "install" or "uninstall"
Var OperationMode

; UI Controls
Var CtrlModeInstall
Var CtrlModeUninstall
Var CtrlRefreshBtn
Var CtrlJdkCheck
Var CtrlJdkCombo
Var CtrlJdkDir
Var CtrlJdkBrowse
Var CtrlSdkCheck
Var CtrlSdkInfo
Var CtrlSdkDir
Var CtrlSdkBrowse
Var CtrlPtCheck
Var CtrlApiCheck
Var CtrlApiCombo
Var CtrlGradleCheck
Var CtrlDryRunCheck
Var CtrlStatus

; Install Selections & Feed Data
Var SelJdk
Var SelSdk
Var SelPlatformTools
Var SelApiPackages
Var SelPurgeGradle
Var DryRunMode

Var FeedJdkCount
Var FeedJdkIdx
Var FeedJdkMajor
Var FeedJdkVersion
Var FeedJdkUrl
Var FeedJdkSha256
Var JdkInstallDir
Var JdkLastSuggestedDir

Var FeedCmdAvailable
Var FeedCmdVersion
Var FeedCmdLabel
Var FeedCmdUrl
Var FeedCmdChecksum
Var FeedCmdChecksumType
Var FeedPtVersion

Var FeedApiCount
Var FeedApiIdx
Var FeedApiNumber
Var FeedPlatformPkg
Var FeedBuildToolsPkg
Var FeedBuildToolsVer
Var SdkInstallDir

; Detected Installations (Offline Scan)
Var DetJdkCount
Var DetJdkIdx
Var DetJdkPath
Var DetJdkVersion
Var DetJdkProductCode

Var DetSdkCount
Var DetSdkPath
Var DetSdkSummary

Var DetGradleFound
Var DetGradlePath

; CLI Overrides
Var CliJdkFilter
Var CliJdkDir
Var CliSdkDir
Var CliApiFilter
Var CliNoJdk
Var CliNoSdk
Var CliNoPt
Var CliNoApi
Var CliPurgeGradle

; Summary
Var FinishText
Var AnyFailure

; -----------------------------------------------------------------------------
; Modern UI Configuration
; -----------------------------------------------------------------------------
!define MUI_ABORTWARNING

!define MUI_WELCOMEPAGE_TITLE "Welcome to ${APP_NAME}"
!define MUI_WELCOMEPAGE_TEXT "This wizard installs or cleanly removes the headless Android APK build toolchain on Windows x64 (no Android Studio required):$\r$\n$\r$\n  - Eclipse Temurin JDK LTS (17 / 21 x64, sets JAVA_HOME + System PATH)$\r$\n  - Android SDK Command-Line Tools (sets ANDROID_HOME / ANDROID_SDK_ROOT + PATH)$\r$\n  - platform-tools (adb, fastboot) + Android SDK Platform & Build-Tools$\r$\n  - Built-in Uninstall mode (with safety guards, PATH/env cleanup & Dry Run)$\r$\n$\r$\nClick Next to scan your system and query official release feeds."

!define MUI_FINISHPAGE_TITLE "Operation Complete"
!define MUI_FINISHPAGE_TEXT "$FinishText"

!insertmacro MUI_PAGE_WELCOME
Page custom AndroidPageCreate AndroidPageLeave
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

    ClearErrors
    ${GetOptions} $R0 "/UNINSTALL" $R1
    ${IfNot} ${Errors}
        StrCpy $OperationMode "uninstall"
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/INSTALL" $R1
    ${IfNot} ${Errors}
        StrCpy $OperationMode "install"
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/DRYRUN" $R1
    ${IfNot} ${Errors}
        StrCpy $DryRunMode 1
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/NOJDK" $R1
    ${IfNot} ${Errors}
        StrCpy $CliNoJdk 1
        StrCpy $SelJdk 0
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/NOSDK" $R1
    ${IfNot} ${Errors}
        StrCpy $CliNoSdk 1
        StrCpy $SelSdk 0
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/NOPLATFORMTOOLS" $R1
    ${IfNot} ${Errors}
        StrCpy $CliNoPt 1
        StrCpy $SelPlatformTools 0
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/NOPLATFORM" $R1
    ${IfNot} ${Errors}
        StrCpy $CliNoApi 1
        StrCpy $SelApiPackages 0
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/NOBUILDTOOLS" $R1
    ${IfNot} ${Errors}
        StrCpy $CliNoApi 1
        StrCpy $SelApiPackages 0
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/PURGEGRADLE" $R1
    ${IfNot} ${Errors}
        StrCpy $CliPurgeGradle 1
        StrCpy $SelPurgeGradle 1
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/JDK=" $R1
    ${IfNot} ${Errors}
        StrCpy $CliJdkFilter $R1
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/JDKDIR=" $R1
    ${IfNot} ${Errors}
        StrCpy $CliJdkDir $R1
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/SDKDIR=" $R1
    ${IfNot} ${Errors}
        StrCpy $CliSdkDir $R1
    ${EndIf}

    ClearErrors
    ${GetOptions} $R0 "/API=" $R1
    ${IfNot} ${Errors}
        StrCpy $CliApiFilter $R1
    ${EndIf}

    Pop $R1
    Pop $R0
FunctionEnd

Function ScanInstalledAndroid
    Push $0
    Push $1

    IfSilent skip_scan_banner
        Banner::show /NOUNLOAD /set 76 "Scanning System..." "Detecting installed JDK, Android SDK, and Gradle cache..."
    skip_scan_banner:

    Delete "$InstalledIni"
    nsExec::ExecToStack '"$PsExe" -NoProfile -ExecutionPolicy Bypass -File "$PLUGINSDIR\detect-android.ps1" -OutputIni "$InstalledIni"'
    Pop $0
    Pop $1

    IfSilent skip_scan_destroy
        Banner::destroy
    skip_scan_destroy:

    IfFileExists "$InstalledIni" 0 scan_failed
        ReadINIStr $DetJdkCount "$InstalledIni" "JDK" "Count"
        ${If} $DetJdkCount == ""
            StrCpy $DetJdkCount 0
        ${EndIf}

        ReadINIStr $DetSdkCount "$InstalledIni" "SDK" "Count"
        ${If} $DetSdkCount == ""
            StrCpy $DetSdkCount 0
        ${EndIf}

        ${If} $DetSdkCount > 0
            ReadINIStr $DetSdkPath "$InstalledIni" "SDK" "Path_0"
            ReadINIStr $DetSdkSummary "$InstalledIni" "SDK" "Summary_0"
        ${Else}
            StrCpy $DetSdkPath ""
            StrCpy $DetSdkSummary ""
        ${EndIf}

        ReadINIStr $DetGradleFound "$InstalledIni" "Gradle" "Detected"
        ReadINIStr $DetGradlePath "$InstalledIni" "Gradle" "Path"
        ${If} $DetGradleFound == ""
            StrCpy $DetGradleFound 0
        ${EndIf}

        StrCpy $ScanLoaded 1
        Goto scan_done

    scan_failed:
        StrCpy $DetJdkCount 0
        StrCpy $DetSdkCount 0
        StrCpy $DetSdkPath ""
        StrCpy $DetSdkSummary ""
        StrCpy $DetGradleFound 0
        StrCpy $DetGradlePath ""
        StrCpy $ScanLoaded 0

    scan_done:
    Pop $1
    Pop $0
FunctionEnd

Function FetchAndroidFeeds
    Push $0
    Push $1

    IfSilent skip_feed_banner
        Banner::show /NOUNLOAD /set 76 "Fetching Android Release Feeds..." "Querying api.adoptium.net and dl.google.com..."
    skip_feed_banner:

    Delete "$VersionsIni"
    nsExec::ExecToStack '"$PsExe" -NoProfile -ExecutionPolicy Bypass -File "$PLUGINSDIR\fetch-android-versions.ps1" -OutputIni "$VersionsIni"'
    Pop $0
    Pop $1

    IfSilent skip_feed_destroy
        Banner::destroy
    skip_feed_destroy:

    IfFileExists "$VersionsIni" 0 feed_failed
        ReadINIStr $FeedJdkCount "$VersionsIni" "JDK" "Count"
        ${If} $FeedJdkCount == ""
            StrCpy $FeedJdkCount 0
        ${EndIf}

        ReadINIStr $FeedCmdAvailable "$VersionsIni" "CmdlineTools" "Available"
        ReadINIStr $FeedCmdVersion "$VersionsIni" "CmdlineTools" "Version"
        ReadINIStr $FeedCmdLabel "$VersionsIni" "CmdlineTools" "Label"
        ReadINIStr $FeedCmdUrl "$VersionsIni" "CmdlineTools" "Url"
        ReadINIStr $FeedCmdChecksum "$VersionsIni" "CmdlineTools" "Checksum"
        ReadINIStr $FeedCmdChecksumType "$VersionsIni" "CmdlineTools" "ChecksumType"
        ReadINIStr $FeedPtVersion "$VersionsIni" "CmdlineTools" "PlatformToolsVersion"
        ${If} $FeedCmdAvailable == ""
            StrCpy $FeedCmdAvailable 0
        ${EndIf}

        ReadINIStr $FeedApiCount "$VersionsIni" "AndroidAPI" "Count"
        ${If} $FeedApiCount == ""
            StrCpy $FeedApiCount 0
        ${EndIf}

        StrCpy $FeedsLoaded 1
        Goto feed_done

    feed_failed:
        StrCpy $FeedJdkCount 0
        StrCpy $FeedCmdAvailable 0
        StrCpy $FeedCmdLabel "Failed to query dl.google.com"
        StrCpy $FeedApiCount 0
        StrCpy $FeedsLoaded 0

    feed_done:
    Pop $1
    Pop $0
FunctionEnd

Function ApplyCliDefaults
    Push $0
    Push $1
    Push $2

    ; Match /JDK=17 or /JDK=21
    ${If} $CliJdkFilter != ""
    ${AndIf} $FeedJdkCount > 0
        StrCpy $0 0
        ${While} $0 < $FeedJdkCount
            ReadINIStr $1 "$VersionsIni" "JDK" "Major_$0"
            ReadINIStr $2 "$VersionsIni" "JDK" "Version_$0"
            ${If} $1 == $CliJdkFilter
            ${OrIf} $2 == $CliJdkFilter
                StrCpy $FeedJdkIdx $0
                ${Break}
            ${EndIf}
            IntOp $0 $0 + 1
        ${EndWhile}
    ${EndIf}

    ; Match /API=35 etc.
    ${If} $CliApiFilter != ""
    ${AndIf} $FeedApiCount > 0
        StrCpy $0 0
        ${While} $0 < $FeedApiCount
            ReadINIStr $1 "$VersionsIni" "AndroidAPI" "Api_$0"
            ${If} $1 == $CliApiFilter
                StrCpy $FeedApiIdx $0
                ${Break}
            ${EndIf}
            IntOp $0 $0 + 1
        ${EndWhile}
    ${EndIf}

    ${If} $CliJdkDir != ""
        StrCpy $JdkInstallDir $CliJdkDir
    ${EndIf}

    ${If} $CliSdkDir != ""
        StrCpy $SdkInstallDir $CliSdkDir
    ${EndIf}

    Pop $2
    Pop $1
    Pop $0
FunctionEnd

Function ResolveInstallMetadata
    ; Resolve selected JDK from feed INI
    ${If} $FeedJdkCount > 0
        ${If} $FeedJdkIdx == ""
            StrCpy $FeedJdkIdx 0
        ${EndIf}
        ReadINIStr $FeedJdkMajor "$VersionsIni" "JDK" "Major_$FeedJdkIdx"
        ReadINIStr $FeedJdkVersion "$VersionsIni" "JDK" "Version_$FeedJdkIdx"
        ReadINIStr $FeedJdkUrl "$VersionsIni" "JDK" "Url_$FeedJdkIdx"
        ReadINIStr $FeedJdkSha256 "$VersionsIni" "JDK" "Sha256_$FeedJdkIdx"
        ${If} $JdkInstallDir == ""
            ReadINIStr $JdkInstallDir "$VersionsIni" "JDK" "SuggestedDir_$FeedJdkIdx"
        ${EndIf}
    ${Else}
        StrCpy $FeedJdkMajor ""
        StrCpy $FeedJdkVersion ""
        StrCpy $FeedJdkUrl ""
        StrCpy $FeedJdkSha256 ""
    ${EndIf}

    ${If} $SdkInstallDir == ""
        StrCpy $SdkInstallDir "C:\Android\sdk"
    ${EndIf}

    ; Resolve selected Android API + Build-Tools
    ${If} $FeedApiCount > 0
        ${If} $FeedApiIdx == ""
            StrCpy $FeedApiIdx 0
        ${EndIf}
        ReadINIStr $FeedApiNumber "$VersionsIni" "AndroidAPI" "Api_$FeedApiIdx"
        ReadINIStr $FeedPlatformPkg "$VersionsIni" "AndroidAPI" "PlatformPackage_$FeedApiIdx"
        ReadINIStr $FeedBuildToolsPkg "$VersionsIni" "AndroidAPI" "BuildToolsPackage_$FeedApiIdx"
        ReadINIStr $FeedBuildToolsVer "$VersionsIni" "AndroidAPI" "BuildToolsVersion_$FeedApiIdx"
    ${Else}
        StrCpy $FeedApiNumber ""
        StrCpy $FeedPlatformPkg ""
        StrCpy $FeedBuildToolsPkg ""
        StrCpy $FeedBuildToolsVer ""
    ${EndIf}
FunctionEnd

Function ResolveUninstallMetadata
    ; Resolve detected JDK
    ${If} $DetJdkCount > 0
        ${If} $DetJdkIdx == ""
            StrCpy $DetJdkIdx 0
        ${EndIf}
        ReadINIStr $DetJdkPath "$InstalledIni" "JDK" "Path_$DetJdkIdx"
        ReadINIStr $DetJdkVersion "$InstalledIni" "JDK" "Version_$DetJdkIdx"
        ReadINIStr $DetJdkProductCode "$InstalledIni" "JDK" "ProductCode_$DetJdkIdx"
    ${Else}
        StrCpy $DetJdkPath ""
        StrCpy $DetJdkVersion ""
        StrCpy $DetJdkProductCode ""
    ${EndIf}

    ${If} $CliJdkDir != ""
        StrCpy $DetJdkPath $CliJdkDir
        StrCpy $DetJdkProductCode ""
    ${EndIf}

    ${If} $CliSdkDir != ""
        StrCpy $DetSdkPath $CliSdkDir
    ${EndIf}
FunctionEnd

; -----------------------------------------------------------------------------
; .onInit (Extract helper scripts, parse CLI, handle /S silent mode)
; -----------------------------------------------------------------------------
Function .onInit
    ${IfNot} ${RunningX64}
        MessageBox MB_ICONSTOP|MB_OK "This installer requires 64-bit Windows (x64)."
        Abort
    ${EndIf}

    InitPluginsDir
    Call ResolvePowerShellExe

    File "/oname=$PLUGINSDIR\download-file.ps1" "scripts\download-file.ps1"
    File "/oname=$PLUGINSDIR\add-to-path.ps1" "scripts\add-to-path.ps1"
    File "/oname=$PLUGINSDIR\remove-from-path.ps1" "scripts\remove-from-path.ps1"
    File "/oname=$PLUGINSDIR\set-env-var.ps1" "scripts\set-env-var.ps1"
    File "/oname=$PLUGINSDIR\fetch-android-versions.ps1" "scripts\fetch-android-versions.ps1"
    File "/oname=$PLUGINSDIR\detect-android.ps1" "scripts\detect-android.ps1"
    File "/oname=$PLUGINSDIR\install-android.ps1" "scripts\install-android.ps1"
    File "/oname=$PLUGINSDIR\uninstall-android.ps1" "scripts\uninstall-android.ps1"

    StrCpy $VersionsIni "$PLUGINSDIR\android-versions.ini"
    StrCpy $InstalledIni "$PLUGINSDIR\android-installed.ini"
    StrCpy $FeedsLoaded 0
    StrCpy $ScanLoaded 0

    ; Defaults
    StrCpy $OperationMode "install"
    StrCpy $SelJdk 1
    StrCpy $SelSdk 1
    StrCpy $SelPlatformTools 1
    StrCpy $SelApiPackages 1
    StrCpy $SelPurgeGradle 0
    StrCpy $DryRunMode 0

    StrCpy $FeedJdkIdx 0
    StrCpy $FeedApiIdx 0
    StrCpy $DetJdkIdx 0
    StrCpy $JdkInstallDir "C:\Android\jdk-17"
    StrCpy $JdkLastSuggestedDir "C:\Android\jdk-17"
    StrCpy $SdkInstallDir "C:\Android\sdk"

    StrCpy $CliJdkFilter ""
    StrCpy $CliJdkDir ""
    StrCpy $CliSdkDir ""
    StrCpy $CliApiFilter ""
    StrCpy $CliNoJdk 0
    StrCpy $CliNoSdk 0
    StrCpy $CliNoPt 0
    StrCpy $CliNoApi 0
    StrCpy $CliPurgeGradle 0

    Call ParseCommandLine

    IfSilent 0 init_done
        Call ScanInstalledAndroid
        ${If} $OperationMode == "install"
            Call FetchAndroidFeeds
            Call ApplyCliDefaults
            Call ResolveInstallMetadata
        ${Else}
            ; In silent uninstall, only remove items that were detected (or explicitly targeted via CLI path)
            ${If} $CliNoJdk == 0
                ${If} $DetJdkCount > 0
                ${OrIf} $CliJdkDir != ""
                    StrCpy $SelJdk 1
                ${Else}
                    StrCpy $SelJdk 0
                ${EndIf}
            ${EndIf}
            ${If} $CliNoSdk == 0
                ${If} $DetSdkCount > 0
                ${OrIf} $CliSdkDir != ""
                    StrCpy $SelSdk 1
                ${Else}
                    StrCpy $SelSdk 0
                ${EndIf}
            ${EndIf}
            Call ResolveUninstallMetadata
        ${EndIf}
    init_done:
FunctionEnd

; -----------------------------------------------------------------------------
; Custom Page: Install / Uninstall Android Dependencies
; -----------------------------------------------------------------------------

Function UpdateControlStates
    Push $0
    Push $1

    ${NSD_GetState} $CtrlJdkCheck $0
    ${If} $0 == ${BST_CHECKED}
        EnableWindow $CtrlJdkCombo 1
        EnableWindow $CtrlJdkDir 1
        EnableWindow $CtrlJdkBrowse 1
    ${Else}
        EnableWindow $CtrlJdkCombo 0
        EnableWindow $CtrlJdkDir 0
        EnableWindow $CtrlJdkBrowse 0
    ${EndIf}

    ${NSD_GetState} $CtrlSdkCheck $1
    ${If} $1 == ${BST_CHECKED}
        EnableWindow $CtrlSdkDir 1
        EnableWindow $CtrlSdkBrowse 1
    ${Else}
        EnableWindow $CtrlSdkDir 0
        EnableWindow $CtrlSdkBrowse 0
    ${EndIf}

    ${If} $OperationMode == "install"
        ShowWindow $CtrlPtCheck ${SW_SHOW}
        ShowWindow $CtrlApiCheck ${SW_SHOW}
        ShowWindow $CtrlApiCombo ${SW_SHOW}
        ShowWindow $CtrlGradleCheck ${SW_HIDE}
        ShowWindow $CtrlDryRunCheck ${SW_HIDE}

        ${If} $1 == ${BST_CHECKED}
            EnableWindow $CtrlPtCheck 1
            EnableWindow $CtrlApiCheck 1
            ${NSD_GetState} $CtrlApiCheck $0
            ${If} $0 == ${BST_CHECKED}
            ${AndIf} $FeedApiCount > 0
                EnableWindow $CtrlApiCombo 1
            ${Else}
                EnableWindow $CtrlApiCombo 0
            ${EndIf}
        ${Else}
            EnableWindow $CtrlPtCheck 0
            EnableWindow $CtrlApiCheck 0
            EnableWindow $CtrlApiCombo 0
        ${EndIf}
    ${Else}
        ShowWindow $CtrlPtCheck ${SW_HIDE}
        ShowWindow $CtrlApiCheck ${SW_HIDE}
        ShowWindow $CtrlApiCombo ${SW_HIDE}
        ShowWindow $CtrlGradleCheck ${SW_SHOW}
        ShowWindow $CtrlDryRunCheck ${SW_SHOW}
        EnableWindow $CtrlGradleCheck 1
        EnableWindow $CtrlDryRunCheck 1
    ${EndIf}

    Pop $1
    Pop $0
FunctionEnd

Function PopulateAndroidControls
    Push $0
    Push $1
    Push $2

    ; Clear combo boxes
    SendMessage $CtrlJdkCombo ${CB_RESETCONTENT} 0 0
    SendMessage $CtrlApiCombo ${CB_RESETCONTENT} 0 0

    ${If} $OperationMode == "install"
        ${NSD_SetState} $CtrlModeInstall ${BST_CHECKED}
        ${NSD_SetState} $CtrlModeUninstall ${BST_UNCHECKED}

        ${NSD_SetText} $CtrlJdkCheck "Install JDK"
        ${NSD_SetText} $CtrlSdkCheck "Install Android SDK"

        ; Populate JDK versions from Adoptium feed
        ${If} $FeedJdkCount > 0
            StrCpy $0 0
            ${While} $0 < $FeedJdkCount
                ReadINIStr $1 "$VersionsIni" "JDK" "Label_$0"
                SendMessage $CtrlJdkCombo ${CB_ADDSTRING} 0 "STR:$1"
                IntOp $0 $0 + 1
            ${EndWhile}
            SendMessage $CtrlJdkCombo ${CB_SETCURSEL} $FeedJdkIdx 0
            ReadINIStr $2 "$VersionsIni" "JDK" "SuggestedDir_$FeedJdkIdx"
            ${If} $CliJdkDir != ""
                ${NSD_SetText} $CtrlJdkDir "$CliJdkDir"
            ${Else}
                ${NSD_SetText} $CtrlJdkDir "$2"
                StrCpy $JdkLastSuggestedDir "$2"
            ${EndIf}
            ${If} $CliNoJdk == 0
                ${NSD_SetState} $CtrlJdkCheck ${BST_CHECKED}
            ${Else}
                ${NSD_SetState} $CtrlJdkCheck ${BST_UNCHECKED}
            ${EndIf}
        ${Else}
            SendMessage $CtrlJdkCombo ${CB_ADDSTRING} 0 "STR:(Failed to load Adoptium feed)"
            SendMessage $CtrlJdkCombo ${CB_SETCURSEL} 0 0
            ${NSD_SetText} $CtrlJdkDir "$JdkInstallDir"
            ${NSD_SetState} $CtrlJdkCheck ${BST_UNCHECKED}
        ${EndIf}

        ; Populate Android SDK cmdline-tools info + API combo
        ${If} $FeedCmdAvailable == "1"
            ${NSD_SetText} $CtrlSdkInfo "$FeedCmdLabel"
            ${If} $CliNoSdk == 0
                ${NSD_SetState} $CtrlSdkCheck ${BST_CHECKED}
            ${Else}
                ${NSD_SetState} $CtrlSdkCheck ${BST_UNCHECKED}
            ${EndIf}
        ${Else}
            ${NSD_SetText} $CtrlSdkInfo "$FeedCmdLabel"
            ${NSD_SetState} $CtrlSdkCheck ${BST_UNCHECKED}
        ${EndIf}

        ${If} $CliSdkDir != ""
            ${NSD_SetText} $CtrlSdkDir "$CliSdkDir"
        ${ElseIf} $DetSdkCount > 0
            ${NSD_SetText} $CtrlSdkDir "$DetSdkPath"
        ${Else}
            ${NSD_SetText} $CtrlSdkDir "C:\Android\sdk"
        ${EndIf}

        ${If} $FeedPtVersion != ""
            ${NSD_SetText} $CtrlPtCheck "platform-tools ($FeedPtVersion)"
        ${Else}
            ${NSD_SetText} $CtrlPtCheck "platform-tools (adb)"
        ${EndIf}

        ${If} $SelPlatformTools == 1
            ${NSD_SetState} $CtrlPtCheck ${BST_CHECKED}
        ${Else}
            ${NSD_SetState} $CtrlPtCheck ${BST_UNCHECKED}
        ${EndIf}

        ${If} $FeedApiCount > 0
            StrCpy $0 0
            ${While} $0 < $FeedApiCount
                ReadINIStr $1 "$VersionsIni" "AndroidAPI" "Label_$0"
                SendMessage $CtrlApiCombo ${CB_ADDSTRING} 0 "STR:$1"
                IntOp $0 $0 + 1
            ${EndWhile}
            SendMessage $CtrlApiCombo ${CB_SETCURSEL} $FeedApiIdx 0
            ${If} $SelApiPackages == 1
                ${NSD_SetState} $CtrlApiCheck ${BST_CHECKED}
            ${Else}
                ${NSD_SetState} $CtrlApiCheck ${BST_UNCHECKED}
            ${EndIf}
        ${Else}
            SendMessage $CtrlApiCombo ${CB_ADDSTRING} 0 "STR:(No APIs loaded)"
            SendMessage $CtrlApiCombo ${CB_SETCURSEL} 0 0
            ${NSD_SetState} $CtrlApiCheck ${BST_UNCHECKED}
        ${EndIf}

    ${Else}
        ; --- UNINSTALL MODE ---
        ${NSD_SetState} $CtrlModeInstall ${BST_UNCHECKED}
        ${NSD_SetState} $CtrlModeUninstall ${BST_CHECKED}

        ${NSD_SetText} $CtrlJdkCheck "Remove JDK"
        ${NSD_SetText} $CtrlSdkCheck "Remove Android SDK"

        ; Populate detected JDKs
        ${If} $DetJdkCount > 0
            StrCpy $0 0
            ${While} $0 < $DetJdkCount
                ReadINIStr $1 "$InstalledIni" "JDK" "Label_$0"
                SendMessage $CtrlJdkCombo ${CB_ADDSTRING} 0 "STR:$1"
                IntOp $0 $0 + 1
            ${EndWhile}
            SendMessage $CtrlJdkCombo ${CB_SETCURSEL} 0 0
            ReadINIStr $2 "$InstalledIni" "JDK" "Path_0"
            ${NSD_SetText} $CtrlJdkDir "$2"
            ${If} $CliNoJdk == 0
                ${NSD_SetState} $CtrlJdkCheck ${BST_CHECKED}
            ${Else}
                ${NSD_SetState} $CtrlJdkCheck ${BST_UNCHECKED}
            ${EndIf}
        ${Else}
            SendMessage $CtrlJdkCombo ${CB_ADDSTRING} 0 "STR:(No JDK detected)"
            SendMessage $CtrlJdkCombo ${CB_SETCURSEL} 0 0
            ${If} $CliJdkDir != ""
                ${NSD_SetText} $CtrlJdkDir "$CliJdkDir"
                ${NSD_SetState} $CtrlJdkCheck ${BST_CHECKED}
            ${Else}
                ${NSD_SetText} $CtrlJdkDir ""
                ${NSD_SetState} $CtrlJdkCheck ${BST_UNCHECKED}
            ${EndIf}
        ${EndIf}

        ; Populate detected Android SDK
        ${If} $DetSdkCount > 0
            ${NSD_SetText} $CtrlSdkInfo "Detected: $DetSdkSummary"
            ${NSD_SetText} $CtrlSdkDir "$DetSdkPath"
            ${If} $CliNoSdk == 0
                ${NSD_SetState} $CtrlSdkCheck ${BST_CHECKED}
            ${Else}
                ${NSD_SetState} $CtrlSdkCheck ${BST_UNCHECKED}
            ${EndIf}
        ${Else}
            ${NSD_SetText} $CtrlSdkInfo "No Android SDK detected"
            ${If} $CliSdkDir != ""
                ${NSD_SetText} $CtrlSdkDir "$CliSdkDir"
                ${NSD_SetState} $CtrlSdkCheck ${BST_CHECKED}
            ${Else}
                ${NSD_SetText} $CtrlSdkDir ""
                ${NSD_SetState} $CtrlSdkCheck ${BST_UNCHECKED}
            ${EndIf}
        ${EndIf}

        ; Gradle cache checkbox label
        ${If} $DetGradleFound == "1"
            ${NSD_SetText} $CtrlGradleCheck "Delete Gradle cache ($DetGradlePath)"
        ${Else}
            ${NSD_SetText} $CtrlGradleCheck "Delete Gradle cache (none detected)"
        ${EndIf}

        ${If} $SelPurgeGradle == 1
            ${NSD_SetState} $CtrlGradleCheck ${BST_CHECKED}
        ${Else}
            ${NSD_SetState} $CtrlGradleCheck ${BST_UNCHECKED}
        ${EndIf}

        ${If} $DryRunMode == 1
            ${NSD_SetState} $CtrlDryRunCheck ${BST_CHECKED}
        ${Else}
            ${NSD_SetState} $CtrlDryRunCheck ${BST_UNCHECKED}
        ${EndIf}
    ${EndIf}

    ; Status bar summary
    StrCpy $0 "Detected: JDK=$DetJdkCount, SDK=$DetSdkCount"
    ${If} $DetGradleFound == "1"
        StrCpy $0 "$0, .gradle=yes"
    ${EndIf}
    ${If} $FeedsLoaded == 1
        StrCpy $0 "$0  |  Feeds: JDK=$FeedJdkCount, APIs=$FeedApiCount"
    ${ElseIf} $OperationMode == "install"
        StrCpy $0 "$0  |  Feeds unavailable (click Refresh)"
    ${EndIf}
    ${NSD_SetText} $CtrlStatus "$0"

    Call UpdateControlStates

    Pop $2
    Pop $1
    Pop $0
FunctionEnd

Function OnModeInstallClick
    StrCpy $OperationMode "install"
    ${If} $FeedsLoaded == 0
        Call FetchAndroidFeeds
        Call ApplyCliDefaults
    ${EndIf}
    Call PopulateAndroidControls
FunctionEnd

Function OnModeUninstallClick
    StrCpy $OperationMode "uninstall"
    ${If} $ScanLoaded == 0
        Call ScanInstalledAndroid
    ${EndIf}
    Call PopulateAndroidControls
FunctionEnd

Function OnRefreshClick
    Call ScanInstalledAndroid
    ${If} $OperationMode == "install"
        Call FetchAndroidFeeds
        Call ApplyCliDefaults
    ${EndIf}
    Call PopulateAndroidControls
FunctionEnd

Function OnToggleControl
    Call UpdateControlStates
FunctionEnd

Function OnJdkComboChange
    Push $0
    Push $1
    Push $2

    SendMessage $CtrlJdkCombo ${CB_GETCURSEL} 0 0 $0
    ${If} $OperationMode == "install"
        ${If} $0 >= 0
        ${AndIf} $0 < $FeedJdkCount
            StrCpy $FeedJdkIdx $0
            ReadINIStr $1 "$VersionsIni" "JDK" "SuggestedDir_$0"
            ${NSD_GetText} $CtrlJdkDir $2
            ${If} $2 == ""
            ${OrIf} $2 == $JdkLastSuggestedDir
                ${NSD_SetText} $CtrlJdkDir "$1"
            ${EndIf}
            StrCpy $JdkLastSuggestedDir "$1"
        ${EndIf}
    ${Else}
        ${If} $0 >= 0
        ${AndIf} $0 < $DetJdkCount
            StrCpy $DetJdkIdx $0
            ReadINIStr $1 "$InstalledIni" "JDK" "Path_$0"
            ${NSD_SetText} $CtrlJdkDir "$1"
        ${EndIf}
    ${EndIf}

    Pop $2
    Pop $1
    Pop $0
FunctionEnd

Function OnJdkBrowseClick
    Push $0
    Push $1
    ${NSD_GetText} $CtrlJdkDir $0
    nsDialogs::SelectFolderDialog "Select JDK Folder" "$0"
    Pop $1
    ${If} $1 != "error"
    ${AndIf} $1 != ""
        ${NSD_SetText} $CtrlJdkDir "$1"
    ${EndIf}
    Pop $1
    Pop $0
FunctionEnd

Function OnSdkBrowseClick
    Push $0
    Push $1
    ${NSD_GetText} $CtrlSdkDir $0
    nsDialogs::SelectFolderDialog "Select Android SDK Folder" "$0"
    Pop $1
    ${If} $1 != "error"
    ${AndIf} $1 != ""
        ${NSD_SetText} $CtrlSdkDir "$1"
    ${EndIf}
    Pop $1
    Pop $0
FunctionEnd

Function AndroidPageCreate
    !insertmacro MUI_HEADER_TEXT "Android Build Dependencies" "Install or remove JDK, Android SDK command-line tools, platform-tools, and build-tools."

    ${If} $ScanLoaded == 0
        Call ScanInstalledAndroid
    ${EndIf}
    ${If} $OperationMode == "install"
    ${AndIf} $FeedsLoaded == 0
        Call FetchAndroidFeeds
        Call ApplyCliDefaults
    ${EndIf}

    nsDialogs::Create 1018
    Pop $Dialog
    ${If} $Dialog == error
        Abort
    ${EndIf}

    ; --- Mode Bar (y=0..14) ---
    ${NSD_CreateRadioButton} 0u 2u 116u 10u "Install / Update Deps"
    Pop $CtrlModeInstall
    ${NSD_AddStyle} $CtrlModeInstall ${WS_GROUP}
    ${NSD_OnClick} $CtrlModeInstall OnModeInstallClick

    ${NSD_CreateRadioButton} 120u 2u 104u 10u "Uninstall Android Deps"
    Pop $CtrlModeUninstall
    ${NSD_OnClick} $CtrlModeUninstall OnModeUninstallClick

    ${NSD_CreateButton} 228u 0u 72u 12u "Refresh / Rescan"
    Pop $CtrlRefreshBtn
    ${NSD_OnClick} $CtrlRefreshBtn OnRefreshClick

    ; --- JDK Group (y=16..55) ---
    ${NSD_CreateGroupBox} 0u 16u 300u 39u "Eclipse Temurin JDK (x64, JAVA_HOME + System PATH)"
    Pop $0

    ${NSD_CreateCheckbox} 8u 25u 74u 9u "Install JDK"
    Pop $CtrlJdkCheck
    ${NSD_OnClick} $CtrlJdkCheck OnToggleControl

    ${NSD_CreateLabel} 84u 26u 30u 9u "Version:"
    Pop $0

    ${NSD_CreateDropList} 116u 24u 176u 80u ""
    Pop $CtrlJdkCombo
    ${NSD_OnChange} $CtrlJdkCombo OnJdkComboChange

    ${NSD_CreateLabel} 8u 41u 30u 9u "Folder:"
    Pop $0

    ${NSD_CreateText} 40u 39u 200u 11u ""
    Pop $CtrlJdkDir

    ${NSD_CreateButton} 244u 39u 48u 12u "Browse..."
    Pop $CtrlJdkBrowse
    ${NSD_OnClick} $CtrlJdkBrowse OnJdkBrowseClick

    ; --- Android SDK Group (y=57..112) ---
    ${NSD_CreateGroupBox} 0u 57u 300u 55u "Android SDK (cmdline-tools, ANDROID_HOME + System PATH)"
    Pop $0

    ${NSD_CreateCheckbox} 8u 66u 104u 9u "Install Android SDK"
    Pop $CtrlSdkCheck
    ${NSD_OnClick} $CtrlSdkCheck OnToggleControl

    ${NSD_CreateLabel} 116u 67u 176u 9u "Loading..."
    Pop $CtrlSdkInfo

    ${NSD_CreateLabel} 8u 81u 30u 9u "Folder:"
    Pop $0

    ${NSD_CreateText} 40u 79u 200u 11u ""
    Pop $CtrlSdkDir

    ${NSD_CreateButton} 244u 79u 48u 12u "Browse..."
    Pop $CtrlSdkBrowse
    ${NSD_OnClick} $CtrlSdkBrowse OnSdkBrowseClick

    ; Install-only SDK sub-controls (y=94..107)
    ${NSD_CreateCheckbox} 8u 96u 94u 9u "platform-tools (adb)"
    Pop $CtrlPtCheck

    ${NSD_CreateCheckbox} 104u 96u 66u 9u "Platform+BT:"
    Pop $CtrlApiCheck
    ${NSD_OnClick} $CtrlApiCheck OnToggleControl

    ${NSD_CreateDropList} 172u 94u 120u 80u ""
    Pop $CtrlApiCombo

    ; --- Uninstall Options Row (y=114..126) ---
    ${NSD_CreateCheckbox} 4u 115u 186u 9u "Delete Gradle cache"
    Pop $CtrlGradleCheck

    ${NSD_CreateCheckbox} 194u 115u 106u 9u "Dry Run (preview only)"
    Pop $CtrlDryRunCheck

    ; --- Status Bar (y=129..140) ---
    ${NSD_CreateLabel} 0u 130u 300u 10u ""
    Pop $CtrlStatus

    Call PopulateAndroidControls

    nsDialogs::Show
FunctionEnd

Function AndroidPageLeave
    Push $0
    Push $1

    ${NSD_GetState} $CtrlJdkCheck $0
    ${If} $0 == ${BST_CHECKED}
        StrCpy $SelJdk 1
    ${Else}
        StrCpy $SelJdk 0
    ${EndIf}

    ${NSD_GetState} $CtrlSdkCheck $0
    ${If} $0 == ${BST_CHECKED}
        StrCpy $SelSdk 1
    ${Else}
        StrCpy $SelSdk 0
    ${EndIf}

    ${If} $OperationMode == "install"
        ${NSD_GetState} $CtrlPtCheck $0
        ${If} $0 == ${BST_CHECKED}
            StrCpy $SelPlatformTools 1
        ${Else}
            StrCpy $SelPlatformTools 0
        ${EndIf}

        ${NSD_GetState} $CtrlApiCheck $0
        ${If} $0 == ${BST_CHECKED}
            StrCpy $SelApiPackages 1
        ${Else}
            StrCpy $SelApiPackages 0
        ${EndIf}

        ${If} $SelJdk == 0
        ${AndIf} $SelSdk == 0
            MessageBox MB_ICONEXCLAMATION|MB_OK "Please select at least one item to install (JDK or Android SDK)."
            Pop $1
            Pop $0
            Abort
        ${EndIf}

        ${If} $SelJdk == 1
            SendMessage $CtrlJdkCombo ${CB_GETCURSEL} 0 0 $FeedJdkIdx
            ${NSD_GetText} $CtrlJdkDir $JdkInstallDir
            ${If} $FeedJdkCount == 0
            ${OrIf} $FeedJdkIdx < 0
                MessageBox MB_ICONEXCLAMATION|MB_OK "No JDK release loaded. Click Refresh / Rescan or uncheck JDK."
                Pop $1
                Pop $0
                Abort
            ${EndIf}
            ${If} $JdkInstallDir == ""
                MessageBox MB_ICONEXCLAMATION|MB_OK "Please enter a target folder for the JDK (e.g. C:\Android\jdk-17)."
                Pop $1
                Pop $0
                Abort
            ${EndIf}
        ${EndIf}

        ${If} $SelSdk == 1
            ${NSD_GetText} $CtrlSdkDir $SdkInstallDir
            ${If} $FeedCmdAvailable != "1"
                MessageBox MB_ICONEXCLAMATION|MB_OK "Android Command-Line Tools feed was not loaded. Click Refresh / Rescan or uncheck Android SDK."
                Pop $1
                Pop $0
                Abort
            ${EndIf}
            ${If} $SdkInstallDir == ""
                MessageBox MB_ICONEXCLAMATION|MB_OK "Please enter a target folder for the Android SDK (e.g. C:\Android\sdk)."
                Pop $1
                Pop $0
                Abort
            ${EndIf}
            ${If} $SelApiPackages == 1
                SendMessage $CtrlApiCombo ${CB_GETCURSEL} 0 0 $FeedApiIdx
                ${If} $FeedApiCount == 0
                ${OrIf} $FeedApiIdx < 0
                    MessageBox MB_ICONEXCLAMATION|MB_OK "No Android API platform loaded. Uncheck Platform+BT or click Refresh / Rescan."
                    Pop $1
                    Pop $0
                    Abort
                ${EndIf}
            ${EndIf}
        ${EndIf}

        Call ResolveInstallMetadata
    ${Else}
        ; --- UNINSTALL VALIDATION & CONFIRMATION ---
        ${NSD_GetState} $CtrlGradleCheck $0
        ${If} $0 == ${BST_CHECKED}
            StrCpy $SelPurgeGradle 1
        ${Else}
            StrCpy $SelPurgeGradle 0
        ${EndIf}

        ${NSD_GetState} $CtrlDryRunCheck $0
        ${If} $0 == ${BST_CHECKED}
            StrCpy $DryRunMode 1
        ${Else}
            StrCpy $DryRunMode 0
        ${EndIf}

        ${If} $SelJdk == 0
        ${AndIf} $SelSdk == 0
        ${AndIf} $SelPurgeGradle == 0
            MessageBox MB_ICONEXCLAMATION|MB_OK "Please select at least one item to remove."
            Pop $1
            Pop $0
            Abort
        ${EndIf}

        ${If} $SelJdk == 1
            SendMessage $CtrlJdkCombo ${CB_GETCURSEL} 0 0 $DetJdkIdx
            Call ResolveUninstallMetadata
            ${NSD_GetText} $CtrlJdkDir $0
            ${If} $0 == ""
                MessageBox MB_ICONEXCLAMATION|MB_OK "Please specify a JDK folder to remove or uncheck Remove JDK."
                Pop $1
                Pop $0
                Abort
            ${EndIf}
            ${If} $0 != $DetJdkPath
                StrCpy $DetJdkPath "$0"
                StrCpy $DetJdkProductCode ""
            ${EndIf}
        ${EndIf}

        ${If} $SelSdk == 1
            ${NSD_GetText} $CtrlSdkDir $DetSdkPath
            ${If} $DetSdkPath == ""
                MessageBox MB_ICONEXCLAMATION|MB_OK "Please specify an Android SDK folder to remove or uncheck Remove Android SDK."
                Pop $1
                Pop $0
                Abort
            ${EndIf}
        ${EndIf}

        ; Build confirmation message
        ${If} $DryRunMode == 1
            StrCpy $1 "[DRY RUN - NO CHANGES WILL BE MADE]$\r$\n$\r$\nPreview removal of:"
        ${Else}
            StrCpy $1 "The following Android dependencies will be removed:$\r$\n"
        ${EndIf}
        ${If} $SelJdk == 1
            StrCpy $1 "$1$\r$\n  - JDK: $DetJdkPath"
        ${EndIf}
        ${If} $SelSdk == 1
            StrCpy $1 "$1$\r$\n  - Android SDK: $DetSdkPath"
        ${EndIf}
        ${If} $SelPurgeGradle == 1
            StrCpy $1 "$1$\r$\n  - Gradle cache: $DetGradlePath"
        ${EndIf}
        StrCpy $1 "$1$\r$\n$\r$\nContinue?"

        MessageBox MB_ICONQUESTION|MB_YESNO "$1" IDYES confirm_ok
            Pop $1
            Pop $0
            Abort
        confirm_ok:
    ${EndIf}

    Pop $1
    Pop $0
FunctionEnd

; -----------------------------------------------------------------------------
; Main Section: Execute Install or Uninstall
; -----------------------------------------------------------------------------
Section "Execute Android Dependencies Action" SecMain
    StrCpy $AnyFailure 0

    ${If} $OperationMode == "install"
        StrCpy $FinishText "Installation summary:$\r$\n"
        StrCpy $R0 ""

        ${If} $SelJdk == 1
            StrCpy $R0 '$R0 -InstallJdk -JdkUrl "$FeedJdkUrl" -JdkSha256 "$FeedJdkSha256" -JdkDir "$JdkInstallDir"'
            DetailPrint "Selected JDK: Temurin $FeedJdkMajor ($FeedJdkVersion) -> $JdkInstallDir"
        ${ElseIf} $DetJdkCount > 0
            ReadINIStr $R1 "$InstalledIni" "JDK" "Path_0"
            StrCpy $R0 '$R0 -JdkDir "$R1"'
        ${EndIf}

        ${If} $SelSdk == 1
            StrCpy $R0 '$R0 -InstallCmdlineTools -CmdlineUrl "$FeedCmdUrl" -CmdlineChecksum "$FeedCmdChecksum" -CmdlineChecksumType "$FeedCmdChecksumType" -SdkDir "$SdkInstallDir"'
            DetailPrint "Selected Android SDK: $SdkInstallDir ($FeedCmdLabel)"

            ${If} $SelPlatformTools == 1
                StrCpy $R0 '$R0 -InstallPlatformTools'
                DetailPrint "Selected SDK package: platform-tools"
            ${EndIf}

            ${If} $SelApiPackages == 1
            ${AndIf} $FeedPlatformPkg != ""
                StrCpy $R0 '$R0 -PlatformPackage "$FeedPlatformPkg" -BuildToolsPackage "$FeedBuildToolsPkg"'
                DetailPrint "Selected SDK packages: $FeedPlatformPkg, $FeedBuildToolsPkg"
            ${EndIf}
        ${EndIf}

        nsExec::ExecToLog '"$PsExe" -NoProfile -ExecutionPolicy Bypass -File "$PLUGINSDIR\install-android.ps1"$R0 -TempDir "$PLUGINSDIR"'
        Pop $0

        ${If} $0 == 0
            SendMessage ${HWND_BROADCAST} ${WM_WININICHANGE} 0 "STR:Environment" /TIMEOUT=5000
            ${If} $SelJdk == 1
                StrCpy $FinishText "$FinishText$\r$\n  [OK] Temurin JDK $FeedJdkVersion -> $JdkInstallDir (JAVA_HOME + PATH)"
            ${EndIf}
            ${If} $SelSdk == 1
                StrCpy $FinishText "$FinishText$\r$\n  [OK] Android SDK cmdline-tools -> $SdkInstallDir (ANDROID_HOME + PATH)"
                ${If} $SelPlatformTools == 1
                    StrCpy $FinishText "$FinishText$\r$\n  [OK] platform-tools (adb added to PATH)"
                ${EndIf}
                ${If} $SelApiPackages == 1
                ${AndIf} $FeedPlatformPkg != ""
                    StrCpy $FinishText "$FinishText$\r$\n  [OK] $FeedPlatformPkg + $FeedBuildToolsPkg"
                ${EndIf}
            ${EndIf}
            StrCpy $FinishText "$FinishText$\r$\n$\r$\nOpen a new terminal to use java, sdkmanager, adb, and Gradle."
        ${Else}
            StrCpy $AnyFailure 1
            DetailPrint "ERROR: Android dependencies install failed (exit code $0)."
            StrCpy $FinishText "$FinishText$\r$\n  [FAILED] Installation exited with code $0.$\r$\n$\r$\nReview the log details above or retry."
            SetErrorLevel 1
        ${EndIf}

    ${Else}
        ; --- UNINSTALL EXECUTION ---
        ${If} $DryRunMode == 1
            StrCpy $FinishText "Dry Run summary (no files or settings were modified):$\r$\n"
        ${Else}
            StrCpy $FinishText "Uninstall summary:$\r$\n"
        ${EndIf}

        StrCpy $R0 ""
        ${If} $SelJdk == 1
            StrCpy $R0 '$R0 -RemoveJdk -JdkDir "$DetJdkPath"'
            ${If} $DetJdkProductCode != ""
                StrCpy $R0 '$R0 -JdkProductCode "$DetJdkProductCode"'
            ${EndIf}
        ${EndIf}
        ${If} $SelSdk == 1
            StrCpy $R0 '$R0 -RemoveSdk -SdkDir "$DetSdkPath"'
        ${EndIf}
        ${If} $SelPurgeGradle == 1
            StrCpy $R0 '$R0 -PurgeGradle -GradleDir "$DetGradlePath"'
        ${EndIf}
        ${If} $DryRunMode == 1
            StrCpy $R0 '$R0 -DryRun'
        ${EndIf}

        ${If} $R0 == ""
            DetailPrint "Nothing detected or selected to uninstall."
            StrCpy $FinishText "$FinishText$\r$\n  [SKIPPED] Nothing detected to remove."
        ${Else}
            nsExec::ExecToLog '"$PsExe" -NoProfile -ExecutionPolicy Bypass -File "$PLUGINSDIR\uninstall-android.ps1"$R0'
            Pop $0

            ${If} $0 == 0
                ${If} $DryRunMode == 0
                    SendMessage ${HWND_BROADCAST} ${WM_WININICHANGE} 0 "STR:Environment" /TIMEOUT=5000
                ${EndIf}
                ${If} $SelJdk == 1
                    ${If} $DryRunMode == 1
                        StrCpy $FinishText "$FinishText$\r$\n  [DRY-RUN] Would remove JDK ($DetJdkPath) + JAVA_HOME/PATH"
                    ${Else}
                        StrCpy $FinishText "$FinishText$\r$\n  [OK] Removed JDK ($DetJdkPath) + JAVA_HOME/PATH"
                    ${EndIf}
                ${EndIf}
                ${If} $SelSdk == 1
                    ${If} $DryRunMode == 1
                        StrCpy $FinishText "$FinishText$\r$\n  [DRY-RUN] Would remove Android SDK ($DetSdkPath) + ANDROID_HOME/PATH"
                    ${Else}
                        StrCpy $FinishText "$FinishText$\r$\n  [OK] Removed Android SDK ($DetSdkPath) + ANDROID_HOME/PATH"
                    ${EndIf}
                ${EndIf}
                ${If} $SelPurgeGradle == 1
                    ${If} $DryRunMode == 1
                        StrCpy $FinishText "$FinishText$\r$\n  [DRY-RUN] Would delete Gradle cache ($DetGradlePath)"
                    ${Else}
                        StrCpy $FinishText "$FinishText$\r$\n  [OK] Deleted Gradle cache ($DetGradlePath)"
                    ${EndIf}
                ${EndIf}
                ${If} $DryRunMode == 0
                    StrCpy $FinishText "$FinishText$\r$\n$\r$\nOpen a new terminal to verify environment cleanup."
                ${EndIf}
            ${Else}
                StrCpy $AnyFailure 1
                DetailPrint "ERROR: Android dependencies uninstall failed (exit code $0)."
                StrCpy $FinishText "$FinishText$\r$\n  [FAILED] Uninstall exited with code $0.$\r$\n$\r$\nReview the log details above."
                SetErrorLevel 1
            ${EndIf}
        ${EndIf}
    ${EndIf}
SectionEnd
