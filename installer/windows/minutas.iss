; Instalador de Windows (Inno Setup 6). Se genera con:
;   iscc /DAppVersion=1.0.0 installer\windows\minutas.iss
; Requiere haber ejecutado antes: flutter build windows --release
; Instala por usuario (sin permisos de administrador).

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#define BuildDir "..\..\build\windows\x64\runner\Release"

[Setup]
AppId={{6E0C3D52-7B8B-4C8E-9C7A-3B1D4F0A9E21}
AppName=Minutas
AppVersion={#AppVersion}
AppPublisher=ACERTIS
DefaultDirName={localappdata}\Programs\Minutas
DefaultGroupName=Minutas
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
OutputDir=..\..\build\installer
OutputBaseFilename=Minutas-{#AppVersion}-Windows-x64-setup
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
WizardStyle=modern
UninstallDisplayIcon={app}\minutas.exe
SetupIconFile=..\..\windows\runner\resources\app_icon.ico

[Languages]
Name: "spanish"; MessagesFile: "compiler:Languages\Spanish.isl"

[Tasks]
Name: "desktopicon"; Description: "Crear acceso directo en el escritorio"; GroupDescription: "Accesos directos:"

[Files]
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Minutas"; Filename: "{app}\minutas.exe"
Name: "{group}\Desinstalar Minutas"; Filename: "{uninstallexe}"
Name: "{userdesktop}\Minutas"; Filename: "{app}\minutas.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\minutas.exe"; Description: "Abrir Minutas"; Flags: nowait postinstall skipifsilent

; Los datos del usuario (reuniones, perfiles de voz, modelos) están en
; %APPDATA%\ar.acertis\minutas y NO se borran al desinstalar, para no perder información.
