; Sohrabi Windows installer (Inno Setup 6). Never installs firewall policy.
#ifndef SourceDir
  #define SourceDir "..\app\build\windows\x64\runner\Release"
#endif
#ifndef OutDir
  #define OutDir "..\dist"
#endif

[Setup]
AppId={{6E1B7C52-3B5B-4C34-9E5F-5A4D0C7E2B11}
AppName=Sohrabi
AppVersion=2.1.2
AppPublisher=Sohrabi
DefaultDirName={localappdata}\Programs\Sohrabi
DefaultGroupName=Sohrabi
OutputDir={#OutDir}
OutputBaseFilename=Sohrabi-windows-x64-setup
SetupIconFile=..\app\assets\sohrabi.ico
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
WizardStyle=modern

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{group}\Sohrabi"; Filename: "{app}\sohrabi.exe"
Name: "{autodesktop}\Sohrabi"; Filename: "{app}\sohrabi.exe"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked
Name: "importlinks"; Description: "Use Sohrabi to open proxy import links (only unclaimed schemes)"; Flags: unchecked

[Registry]
Root: HKCU; Subkey: "Software\Classes\sohrabi"; ValueType: string; ValueData: "URL:Sohrabi"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\sohrabi"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\sohrabi\shell\open\command"; ValueType: string; ValueData: """{app}\sohrabi.exe"" ""%1"""

[Run]
Filename: "{app}\sohrabi.exe"; Description: "Launch Sohrabi"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{cmd}"; Parameters: "/C taskkill /IM sohrabi-core.exe /F"; Flags: runhidden; RunOnceId: "KillCore"

[Code]
// Do not hijack another VPN's handlers; opted-in imports only fill currently unclaimed schemes.
procedure RegisterImport(Scheme: String);
var
  Key, Command: String;
begin
  Key := 'Software\Classes\' + Scheme;
  Command := '"' + ExpandConstant('{app}\sohrabi.exe') + '" "%1"';
  if not RegKeyExists(HKCR, Scheme) then begin
    RegWriteStringValue(HKCU, Key, '', 'URL:Sohrabi import');
    RegWriteStringValue(HKCU, Key, 'URL Protocol', '');
    RegWriteStringValue(HKCU, Key + '\shell\open\command', '', Command);
  end;
end;

procedure UnregisterImport(Scheme: String);
var
  Key, Command, OwnCommand: String;
begin
  Key := 'Software\Classes\' + Scheme;
  OwnCommand := '"' + ExpandConstant('{app}\sohrabi.exe') + '" "%1"';
  if RegQueryStringValue(HKCU, Key + '\shell\open\command', '', Command)
    and (Command = OwnCommand) then
    RegDeleteKeyIncludingSubkeys(HKCU, Key);
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if (CurStep = ssPostInstall) and WizardIsTaskSelected('importlinks') then begin
    RegisterImport('vmess'); RegisterImport('vless'); RegisterImport('trojan');
    RegisterImport('ss'); RegisterImport('socks'); RegisterImport('socks5');
    RegisterImport('hysteria2'); RegisterImport('hy2'); RegisterImport('wireguard');
    RegisterImport('wg'); RegisterImport('aether');
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then begin
    UnregisterImport('vmess'); UnregisterImport('vless'); UnregisterImport('trojan');
    UnregisterImport('ss'); UnregisterImport('socks'); UnregisterImport('socks5');
    UnregisterImport('hysteria2'); UnregisterImport('hy2'); UnregisterImport('wireguard');
    UnregisterImport('wg'); UnregisterImport('aether');
  end;
end;
