; The Windows installer of Quantus Wallet, for Inno Setup 6. It asks whether
; to install for all users (recommended: then only an administrator can change
; the app's files) or only for the person who runs it, without an
; administrator prompt; a newer version installs over an older one the same
; way and keeps the wallet.
;
; Built by desktop-app/build_windows_installer.sh, which defines AppVersion,
; BuildDir (Flutter's Release folder), RuntimeDir (the folder holding the
; Visual C++ runtime DLLs) and OutputDir. test/windows_installer_test.dart
; checks this file against the app.
;
; Saved as UTF-8 with a byte order mark, for the copyright sign.

#define AppName "Quantus Wallet"
#define AppExeName "quantus_desktop_wallet.exe"
; DesktopLocalNotifications.windowsAppUserModelId and windowsActivatorGuid in
; lib/providers/notifications_provider.dart.
#define AppUserModelId "Quantus.DesktopWallet"
#define ActivatorGuid "745d2a45-cfdc-4f29-91c2-0c8a985a2e19"

#ifndef AppVersion
  #error AppVersion is not defined: build with build_windows_installer.sh
#endif
#ifndef BuildDir
  #error BuildDir is not defined: build with build_windows_installer.sh
#endif
#ifndef RuntimeDir
  #error RuntimeDir is not defined: build with build_windows_installer.sh
#endif
#ifndef OutputDir
  #error OutputDir is not defined: build with build_windows_installer.sh
#endif

[Setup]
; Never change it: Windows knows the installed app by it.
AppId={{DA0E4B2E-0827-4AF6-9E0D-832E40D6C6FE}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher=Quantus Labs
AppPublisherURL=https://quantus.com
AppCopyright=Copyright © 2026 Quantus Labs. All rights reserved.
VersionInfoVersion={#AppVersion}
PrivilegesRequired=admin
PrivilegesRequiredOverridesAllowed=dialog
; Program Files for all users, the person's own Programs folder for only me.
DefaultDirName={autopf}\{#AppName}
DisableProgramGroupPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Windows 10 1809, the oldest Flutter supports.
MinVersion=10.0.17763
CloseApplications=yes
RestartApplications=no
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExeName}
UninstallDisplayName={#AppName}
WizardStyle=modern
Compression=lzma2
SolidCompression=yes
OutputDir={#OutputDir}
OutputBaseFilename=Quantus-Wallet-{#AppVersion}-Setup

[Messages]
; Inno Setup's text, and why all users is the recommended choice.
PrivilegesRequiredOverrideText1=%1 can be installed for all users (requires administrative privileges), or for you only. For all users, only an administrator can change the app's files, which keeps other programs from tampering with your wallet.

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
; Next to the .exe: Microsoft's runtime installer would need administrator
; rights.
Source: "{#RuntimeDir}\msvcp140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#RuntimeDir}\vcruntime140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#RuntimeDir}\vcruntime140_1.dll"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
; Windows files the app's notifications under the shortcut's app ID, and a
; click on one while the app is closed goes to its activator.
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExeName}"; AppUserModelID: "{#AppUserModelId}"; AppUserModelToastActivatorCLSID: "{#ActivatorGuid}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; AppUserModelID: "{#AppUserModelId}"; AppUserModelToastActivatorCLSID: "{#ActivatorGuid}"; Tasks: desktopicon

[Registry]
; HKA: the machine's keys when installed for all users, the person's own when
; installed only for them.
;
; The activator's server: a click on a notification while the app is closed
; starts it.
Root: HKA; Subkey: "Software\Classes\CLSID\{{{#ActivatorGuid}}"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\CLSID\{{{#ActivatorGuid}}\LocalServer32"; ValueType: string; ValueName: ""; ValueData: """{app}\{#AppExeName}"""
; Written by the notifications plugin when the app starts; removed with the
; app, never made here. The plugin writes them in the registry of the person
; running the app, so after an uninstall for all users they stay there,
; unused.
Root: HKA; Subkey: "Software\Classes\AppUserModelId\{#AppUserModelId}"; Flags: uninsdeletekey dontcreatekey
Root: HKA; Subkey: "Software\Microsoft\Windows\CurrentVersion\PushNotifications\Backup\{#AppUserModelId}"; Flags: uninsdeletekey dontcreatekey

[Run]
Filename: "{app}\{#AppExeName}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent
