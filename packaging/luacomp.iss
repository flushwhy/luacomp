#ifndef MyAppVersion
  #error MyAppVersion must be supplied with /DMyAppVersion=<version>
#endif

#define AppName "LuaComp"
#define AppExeName "luacomp.exe"

[Setup]
AppId={{D48C9F61-9B5E-4B80-9E21-4FBB8F7E2C61}
AppName={#AppName}
AppVersion={#MyAppVersion}
AppPublisher=FlushLabs
DefaultDirName={localappdata}\Programs\LuaComp
DefaultGroupName=LuaComp
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ChangesEnvironment=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayName=LuaComp
UninstallDisplayIcon={app}\luacomp.exe
OutputDir=..\dist
OutputBaseFilename=luacomp-{#MyAppVersion}-windows-amd64-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Files]
Source: "..\dist\luacomp.exe"; DestDir: "{app}"; DestName: "{#AppExeName}"; Flags: ignoreversion

[Code]
procedure AddInstallDirToPath;
var
  CurrentPath, InstallDir: string;
begin
  InstallDir := ExpandConstant('{app}');
  if not RegQueryStringValue(HKCU, 'Environment', 'Path', CurrentPath) then CurrentPath := '';
  if Pos(';' + Lowercase(InstallDir) + ';', ';' + Lowercase(CurrentPath) + ';') = 0 then
  begin
    if CurrentPath <> '' then CurrentPath := CurrentPath + ';';
    RegWriteExpandStringValue(HKCU, 'Environment', 'Path', CurrentPath + InstallDir);
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then AddInstallDirToPath;
end;
