; Hazel Server 的 Windows 安装程序（Inno Setup 6）。scripts/server/build-win.ps1 调用：
;   ISCC /DAppVersion=1.2.3 /DSrcDir=<解开的 hazel-server-…-win-x64.zip> /DIcon=<app_icon.ico> /O<输出目录> installer.iss
; 装到 Program Files（要管理员：顺便给防火墙加规则，不然手机连不进来）；数据在当前用户的 %LOCALAPPDATA%\HazelServer。
; 安装时问一次影片文件夹；装完就启动，并登记成开机启动。
; 静默安装（测试、批量部署）：HazelServer-x.y.z-setup.exe /VERYSILENT /MEDIA=D:\Videos [/NOOPEN=1] [/PORT=17680]
[Setup]
AppId={{8E0C3B7A-51B3-4F0E-9C66-2A7D0F6C9B41}
AppName=Hazel Server
AppVersion={#AppVersion}
AppPublisher=aimesh
AppPublisherURL=https://get.hazel.direct/
DefaultDirName={autopf}\Hazel Server
DefaultGroupName=Hazel Server
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputBaseFilename=HazelServer-{#AppVersion}-setup
SetupIconFile={#Icon}
UninstallDisplayIcon={app}\hazel.ico
Compression=lzma2/fast
SolidCompression=no
WizardStyle=modern
; 语言跟着系统界面走，不弹「选择安装语言」
ShowLanguageDialog=no
; 少点几下：不要欢迎页和「准备安装」页，第一页就是选影片文件夹
DisableWelcomePage=yes
DisableReadyPage=yes
CloseApplications=no

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "zh"; MessagesFile: "..\..\..\flutter_proto\windows\ChineseSimplified.isl"

[CustomMessages]
en.MediaTitle=Where are your videos?
zh.MediaTitle=影片放在哪里？
en.MediaSub=Hazel Server turns this folder into your private media library.
zh.MediaSub=Hazel 服务器会把这个文件夹里的视频变成你的私人片库。
en.MediaLabel=Media folder (a local folder, an external drive or a mapped network drive):
zh.MediaLabel=影片文件夹（本机的文件夹、移动硬盘、映射好的网络盘都可以）：
en.MediaMissing=Please choose an existing folder.
zh.MediaMissing=请选一个已经存在的文件夹。
en.OpenSetup=Open Hazel Server
zh.OpenSetup=打开 Hazel 服务器

[Files]
Source: "{#SrcDir}\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion
Source: "{#Icon}"; DestDir: "{app}"; DestName: "hazel.ico"; Flags: ignoreversion

[Icons]
Name: "{group}\Hazel Server"; Filename: "{app}\HazelServer.exe"; IconFilename: "{app}\hazel.ico"; Comment: "{cm:OpenSetup}"

[Registry]
Root: HKLM; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "HazelServer"; ValueData: """{app}\HazelServer.exe"" --background"; Flags: uninsdeletevalue

[Run]
; 防火墙：放行服务器本身和远程直连组件（按程序放行，端口改了也不用动）
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""Hazel Server"""; Flags: runhidden
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""Hazel Server"" dir=in action=allow program=""{app}\hazel-server\node.exe"" enable=yes profile=any"; Flags: runhidden
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""Hazel Server"" dir=in action=allow program=""{app}\hazel-server\app\hazel-net.exe"" enable=yes profile=any"; Flags: runhidden
Filename: "{app}\HazelServer.exe"; Parameters: "{code:LaunchArgs}"; Flags: nowait runasoriginaluser

[UninstallRun]
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -Command ""Get-Process HazelServer,node,hazel-net,ffmpeg,ffprobe -ErrorAction SilentlyContinue | Where-Object {{ $_.Path -like '{app}\*' } | Stop-Process -Force"""; Flags: runhidden; RunOnceId: "stop"
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""Hazel Server"""; Flags: runhidden; RunOnceId: "fw"

[Code]
var
  MediaPage: TInputDirWizardPage;

function ParamOf(const Name: String): String;
begin
  Result := ExpandConstant('{param:' + Name + '}');
end;

procedure StopRunning();
var
  R: Integer;
begin
  Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
    '-NoProfile -Command "Get-Process HazelServer,node,hazel-net,ffmpeg,ffprobe -ErrorAction SilentlyContinue | Where-Object { $_.Path -like ''' + ExpandConstant('{app}') + '\*'' } | Stop-Process -Force; Start-Sleep 1"',
    '', SW_HIDE, ewWaitUntilTerminated, R);
end;

procedure InitializeWizard();
begin
  MediaPage := CreateInputDirPage(wpWelcome, CustomMessage('MediaTitle'), CustomMessage('MediaSub'), CustomMessage('MediaLabel'), False, '');
  MediaPage.Add('');
  MediaPage.Values[0] := ParamOf('MEDIA');
  if MediaPage.Values[0] = '' then
    MediaPage.Values[0] := GetPreviousData('Media', ExpandConstant('{uservideos}'));
end;

procedure RegisterPreviousData(PreviousDataKey: Integer);
begin
  SetPreviousData(PreviousDataKey, 'Media', MediaPage.Values[0]);
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  Result := True;
  if (CurPageID = MediaPage.ID) and not DirExists(MediaPage.Values[0]) then
  begin
    MsgBox(CustomMessage('MediaMissing'), mbError, MB_OK);
    Result := False;
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  StopRunning();
  Result := '';
end;

function LaunchArgs(Param: String): String;
begin
  Result := '--media "' + MediaPage.Values[0] + '"';
  if ParamOf('PORT') <> '' then Result := Result + ' --port ' + ParamOf('PORT');
  if ParamOf('NOOPEN') <> '' then Result := Result + ' --no-open';
end;
