; Aerox Lite installer (Inno Setup 6). Builds AeroxLite-Setup.exe from the PyInstaller folder build\dist\AeroxLite.
;   ISCC /DAppVersion=5.3.0 packaging\windows\AeroxLite.iss      (CI passes the version; see build.yml)
; Per-user install without administrator rights, into the same folder as the PowerShell installer
; ("Install Aerox Lite.bat"), so either one can update a copy installed by the other.
; Silent use (the updater): AeroxLite-Setup.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART [/MERGETASKS="!desktopicon"]

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#define AppName "Aerox Lite"
#define AppExe "AeroxLite.exe"
#define Root ".." + "\" + ".."

[Setup]
AppId={{40CDDBA9-6423-495D-8926-DA538D6900B6}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher=reflex
AppPublisherURL=https://github.com/wizzard111/AEROX3wirelessDebloatWINDOWS
AppSupportURL=https://github.com/wizzard111/AEROX3wirelessDebloatWINDOWS/issues
AppUpdatesURL=https://github.com/wizzard111/AEROX3wirelessDebloatWINDOWS/releases
AppComments=Settings for SteelSeries mice without SteelSeries GG
VersionInfoVersion={#AppVersion}
VersionInfoDescription={#AppName} Setup
PrivilegesRequired=lowest
DefaultDirName={localappdata}\Programs\AeroxLite
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
UsePreviousTasks=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
; Files in use: the running app is closed (Restart Manager) and started again after a silent update.
CloseApplications=force
RestartApplications=no
SetupIconFile=AeroxLite.ico
UninstallDisplayIcon={app}\AeroxLite.ico
UninstallDisplayName={#AppName}
LicenseFile={#Root}\LICENSE
WizardStyle=modern
Compression=lzma2/max
SolidCompression=yes
OutputDir={#Root}\build\installer
OutputBaseFilename=AeroxLite-Setup
SetupLogging=yes

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "ru"; MessagesFile: "compiler:Languages\Russian.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[InstallDelete]
; The program folder is replaced as a whole: no file of an older build is left in _internal.
Type: filesandordirs; Name: "{app}\_internal"
; Left by the PowerShell installer; this installer brings its own uninstaller.
Type: files; Name: "{app}\uninstall.ps1"
Type: files; Name: "{app}\Uninstall Aerox Lite.cmd"

[Files]
Source: "{#Root}\build\dist\AeroxLite\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "AeroxLite.ico"; DestDir: "{app}"; Flags: ignoreversion
Source: "update.ps1"; DestDir: "{app}"; Flags: ignoreversion
Source: "Update Aerox Lite.cmd"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
; Same names and place as the PowerShell installer used, so its shortcuts are simply replaced.
Name: "{userprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"; WorkingDir: "{app}"; IconFilename: "{app}\AeroxLite.ico"; Comment: "SteelSeries mouse settings"
Name: "{userprograms}\Update {#AppName}"; Filename: "{app}\Update Aerox Lite.cmd"; WorkingDir: "{app}"; IconFilename: "{app}\AeroxLite.ico"; Comment: "Installs the newest version of Aerox Lite; the settings are kept"
Name: "{userdesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; WorkingDir: "{app}"; IconFilename: "{app}\AeroxLite.ico"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; WorkingDir: "{app}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
Type: filesandordirs; Name: "{app}\_internal"

[Code]
const
  LegacyKey = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\AeroxLite';
  RunKey = 'Software\Microsoft\Windows\CurrentVersion\Run';

function GGRunning(): Boolean;
var Locator, Wmi, Found: Variant;
begin
  Result := False;
  try
    Locator := CreateOleObject('WbemScripting.SWbemLocator');
    Wmi := Locator.ConnectServer('.', 'root\CIMV2');
    Found := Wmi.ExecQuery('SELECT ProcessId FROM Win32_Process WHERE Name LIKE ''SteelSeriesGG%'' OR Name LIKE ''SteelSeriesEngine%''');
    Result := Found.Count > 0;
  except
  end;
end;

function InitializeSetup(): Boolean;
begin
  Result := True;
  { GG overwrites the mouse settings while it runs. Setup does not close it: the user does. }
  while Result and GGRunning() and not WizardSilent() do
    case SuppressibleMsgBox('SteelSeries GG is running. It overwrites the mouse settings and lighting while it runs.' + #13#10#13#10 +
        'Quit it (right-click its icon next to the clock > Exit), then click Retry.' + #13#10 +
        'Ignore installs anyway.', mbInformation, MB_ABORTRETRYIGNORE, IDIGNORE) of
      IDABORT: Result := False;
      IDIGNORE: Break;
    end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  { A copy installed by the PowerShell installer: its Settings > Apps entry is replaced by this one. }
  if CurStep = ssPostInstall then
    RegDeleteKeyIncludingSubkeys(HKCU, LegacyKey);
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
    { "Start with Windows" belongs to the program: it goes with it. }
    RegDeleteValue(HKCU, RunKey, 'AeroxLite');
  if CurUninstallStep = usPostUninstall then
    if SuppressibleMsgBox('Also delete the Aerox Lite settings (' + ExpandConstant('{userappdata}\AeroxLite') + ')?' + #13#10 +
        'Choose No to keep them for a later install.', mbConfirmation, MB_YESNO or MB_DEFBUTTON2, IDNO) = IDYES then
    begin
      DelTree(ExpandConstant('{userappdata}\AeroxLite'), True, True, True);
      DelTree(ExpandConstant('{localappdata}\AeroxLite-updater'), True, True, True);
    end;
end;
