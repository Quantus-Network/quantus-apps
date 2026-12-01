; The Windows installer of Quantus Wallet, for Inno Setup 6. It installs for
; the person who runs it, without an administrator prompt; a newer version
; installs over an older one and keeps the wallet.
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
PrivilegesRequired=lowest
DefaultDirName={localappdata}\Programs\{#AppName}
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
Name: "{userprograms}\{#AppName}"; Filename: "{app}\{#AppExeName}"; AppUserModelID: "{#AppUserModelId}"; AppUserModelToastActivatorCLSID: "{#ActivatorGuid}"
Name: "{userdesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; AppUserModelID: "{#AppUserModelId}"; AppUserModelToastActivatorCLSID: "{#ActivatorGuid}"; Tasks: desktopicon

[Registry]
; The activator's server: a click on a notification while the app is closed
; starts it.
Root: HKCU; Subkey: "Software\Classes\CLSID\{{{#ActivatorGuid}}"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\CLSID\{{{#ActivatorGuid}}\LocalServer32"; ValueType: string; ValueName: ""; ValueData: """{app}\{#AppExeName}"""
; Written by the notifications plugin when the app starts; removed with the
; app, never made here.
Root: HKCU; Subkey: "Software\Classes\AppUserModelId\{#AppUserModelId}"; Flags: uninsdeletekey dontcreatekey
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\PushNotifications\Backup\{#AppUserModelId}"; Flags: uninsdeletekey dontcreatekey

[Run]
Filename: "{app}\{#AppExeName}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent
