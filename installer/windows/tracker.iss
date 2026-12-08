; Inno Setup script for By The Fire Tracker (Windows installer).
; Built by .github/workflows/release-tracker.yml with:
;   ISCC /DAppVersion=1.2.0 /DSourceDir=<flutter Release folder> /DOutputDir=<dist> tracker.iss

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\apps\tracker\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\dist"
#endif

#define AppName "By The Fire Tracker"
#define AppExe "ByTheFireTracker.exe"

[Setup]
; Never change AppId: Windows uses it to recognise updates of the same app.
AppId={{8F4B6C1E-3A27-4D95-B0C8-6E2F71A94D53}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=By The Fire
AppPublisherURL=https://github.com/vr0umvr0um/by-the-fire-releases
DefaultDirName={autopf}\By The Fire Tracker
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputDir}
OutputBaseFilename=ByTheFireTracker-{#AppVersion}-windows-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
; The flame of the app (tool/make_icons_test.dart in packages/ui).
SetupIconFile=..\..\apps\tracker\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
; The app may be running when it updates itself: close it, never reboot.
CloseApplications=force
RestartApplications=no

[Languages]
Name: "french"; MessagesFile: "compiler:Languages\French.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent
; Update started from the app (silent mode): start the new version again.
Filename: "{app}\{#AppExe}"; Flags: nowait runasoriginaluser; Check: WizardSilent
