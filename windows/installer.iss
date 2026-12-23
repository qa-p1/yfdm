; yfdm installer (Inno Setup). Built in CI: ISCC /DSrc=<Release dir> /DOut=<dir> installer.iss
#define AppName "yfdm"
#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif

[Setup]
AppId={{6E1B7C7A-8C3E-4D1E-9F57-2F6A9E0D5A11}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=yfdm
DefaultDirName={localappdata}\Programs\yfdm
DefaultGroupName=yfdm
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
OutputDir={#Out}
OutputBaseFilename=yfdm-windows-x64-setup
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\yfdm.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

[Files]
Source: "{#Src}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\yfdm"; Filename: "{app}\yfdm.exe"
Name: "{autodesktop}\yfdm"; Filename: "{app}\yfdm.exe"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Registry]
; yfdm://add?url=... links open the app.
Root: HKCU; Subkey: "Software\Classes\yfdm"; ValueType: string; ValueName: ""; ValueData: "URL:yfdm"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\yfdm"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\yfdm\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\yfdm.exe"" ""%1"""

[Run]
Filename: "{app}\yfdm.exe"; Description: "Open yfdm"; Flags: nowait postinstall skipifsilent
