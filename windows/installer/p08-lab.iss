; Instalação inicial de laboratório. Reinstalação e desinstalação dependem
; da integração com as travas e a reconciliação do perfil.
#ifndef PackageDirectory
  #error PackageDirectory is required
#endif
#ifndef DistributionDirectory
  #error DistributionDirectory is required
#endif

[Setup]
AppId=MediaFlow.P08.Lab
AppName=MediaFlow
AppVersion=1.0.0
AppPublisher=MediaFlow
AppPublisherURL=https://github.com/Magayver89/MediaFlow
SetupArchitecture=x64
ArchitecturesAllowed=x64os
ArchitecturesInstallIn64BitMode=x64os
MinVersion=10.0.17763
PrivilegesRequired=lowest
DefaultDirName={localappdata}\Programs\MediaFlow
UsePreviousAppDir=no
DisableWelcomePage=no
DisableDirPage=no
DisableProgramGroupPage=yes
CloseApplications=no
RestartApplications=no
Uninstallable=no
OutputDir={#DistributionDirectory}
OutputBaseFilename=MediaFlow-Setup-1.0.0-x64
SetupIconFile=..\runner\resources\app_icon.ico
VersionInfoVersion=1.0.0.1
WizardStyle=modern
InfoBeforeFile=LAB-NOTICE.txt

[Languages]
Name: "ptbr"; MessagesFile: "compiler:Languages\BrazilianPortuguese.isl"

[Tasks]
Name: "desktopicon"; Description: "Criar atalho na área de trabalho"; Flags: unchecked

[Files]
Source: "{#PackageDirectory}\*"; DestDir: "{app}"; Excludes: "mediaflow-update.json"; Flags: recursesubdirs onlyifdoesntexist

[Icons]
Name: "{userprograms}\MediaFlow"; Filename: "{app}\MediaFlow.exe"; WorkingDir: "{app}"
Name: "{userdesktop}\MediaFlow"; Filename: "{app}\MediaFlow.exe"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\MediaFlow.exe"; Description: "Abrir MediaFlow"; Flags: postinstall skipifsilent unchecked

[Code]
function GetFileAttributes(FileName: string): Cardinal;
  external 'GetFileAttributesW@kernel32.dll stdcall';

function GetDriveType(RootName: string): Cardinal;
  external 'GetDriveTypeW@kernel32.dll stdcall';

function GetVolumeInformation(RootName, VolumeName: string;
  VolumeSize: Cardinal; var Serial, MaxName, Flags: Cardinal;
  FileSystemName: string; FileSystemSize: Cardinal): Boolean;
  external 'GetVolumeInformationW@kernel32.dll stdcall';

function KnownDirectory(Path: string): Boolean;
var
  Attr: Cardinal;
begin
  Attr := GetFileAttributes(Path);
  Result := (Attr <> $FFFFFFFF) and ((Attr and $10) <> 0) and ((Attr and $400) = 0);
end;

function PrepareToInstall(var NeedsRestart: Boolean): string;
var
  Target, Allowed, Root, FileSystem, VolumeName, Parent: string;
  Serial, MaxName, Flags: Cardinal;
begin
  Result := 'Use uma pasta nova em Programs, no perfil de um usuário de teste.';
  Target := ExpandConstant('{app}');
  Allowed := AddBackslash(ExpandConstant('{localappdata}\Programs'));
  if (CompareText(ExtractFilePath(Target), Allowed) <> 0) or
     (ExtractFileName(Target) = '') or (ExtractFileName(Target) = '.') or
     (ExtractFileName(Target) = '..') or (Pos(':', ExtractFileName(Target)) <> 0) or
     (GetFileAttributes(Target) <> $FFFFFFFF) then Exit;

  Root := AddBackslash(ExtractFileDrive(Allowed));
  if (Length(Root) <> 3) or (GetDriveType(Root) <> 3) then Exit;
  Parent := ExpandConstant('{localappdata}');
  while Length(Parent) > Length(Root) do begin
    if not KnownDirectory(Parent) then Exit;
    Parent := ExtractFileDir(Parent);
  end;
  Parent := RemoveBackslashUnlessRoot(Allowed);
  if (GetFileAttributes(Parent) <> $FFFFFFFF) and not KnownDirectory(Parent) then Exit;
  SetLength(FileSystem, 32);
  SetLength(VolumeName, 261);
  if not GetVolumeInformation(Root, VolumeName, 261, Serial, MaxName, Flags, FileSystem, 32) then Exit;
  SetLength(FileSystem, Pos(#0, FileSystem) - 1);
  if CompareText(FileSystem, 'NTFS') <> 0 then Exit;

  if GetFileAttributes(ExpandConstant('{localappdata}\MediaFlow')) <> $FFFFFFFF then begin
    Result := 'Este instalador de laboratório exige um perfil isolado sem dados anteriores do MediaFlow.';
    Exit;
  end;
  if (GetFileAttributes(ExpandConstant('{userprograms}\MediaFlow.lnk')) <> $FFFFFFFF) or
     (GetFileAttributes(ExpandConstant('{userdesktop}\MediaFlow.lnk')) <> $FFFFFFFF) then begin
    Result := 'Já existe um atalho MediaFlow neste perfil de teste.';
    Exit;
  end;
  if not FileExists(ExpandConstant('{sys}\MSVCP140.dll')) or
     not FileExists(ExpandConstant('{sys}\VCRUNTIME140.dll')) or
     not FileExists(ExpandConstant('{sys}\VCRUNTIME140_1.dll')) then begin
    Result := 'Instale o Microsoft Visual C++ Redistributable x64 e tente novamente.';
    Exit;
  end;
  Result := '';
end;
