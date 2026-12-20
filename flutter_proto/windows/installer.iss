; 榛子 Hazel Windows 安装程序（Inno Setup 6）。CI 里构建：iscc /DAppVersion=x.y.z /DSrcDir=<Release 目录> installer.iss
; - 装到当前用户目录（%LOCALAPPDATA%\Programs\Hazel），不要管理员权限：应用内更新可以静默安装、不弹 UAC
; - 应用内更新用 /SILENT 运行它；装完自动重新打开应用
; - AppId 固定，以后的版本原地覆盖
#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SrcDir
  #define SrcDir "..\build\windows\x64\runner\Release"
#endif

[Setup]
AppId={{5B51B3DB-C323-4B2B-A82F-C047DA7BA443}
AppName=Hazel
AppVersion={#AppVersion}
AppVerName=Hazel {#AppVersion}
AppPublisher=aimesh
AppPublisherURL=https://get.hazel.direct/
DefaultDirName={localappdata}\Programs\Hazel
UsePreviousAppDir=no
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
DisableWelcomePage=yes
PrivilegesRequired=lowest
ChangesAssociations=yes
OutputBaseFilename=Hazel-{#AppVersion}-setup
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
SetupIconFile=runner\resources\app_icon.ico
UninstallDisplayIcon={app}\Hazel.exe
UninstallDisplayName=Hazel 榛子
CloseApplications=force
RestartApplications=no
VersionInfoVersion={#AppVersion}

[Languages]
; 中文语言文件随仓库带着（jrsoftware/issrc Files/Languages），不依赖 runner 上装的 Inno 版本
Name: "zh"; MessagesFile: "ChineseSimplified.isl"
Name: "en"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SrcDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[InstallDelete]
; 换版本时先清掉旧的数据文件（Flutter 资源、插件 dll），免得残留
Type: filesandordirs; Name: "{app}\data"

[Icons]
Name: "{userprograms}\Hazel"; Filename: "{app}\Hazel.exe"
Name: "{userdesktop}\Hazel"; Filename: "{app}\Hazel.exe"; Tasks: desktopicon

[Registry]
; hazel:// 邀请链接（点邀请页的「在 App 里打开」）唤起 Hazel；按用户装，写 HKCU
Root: HKCU; Subkey: "Software\Classes\hazel"; ValueType: string; ValueName: ""; ValueData: "URL:Hazel"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\hazel"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\hazel\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\Hazel.exe,0"
Root: HKCU; Subkey: "Software\Classes\hazel\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\Hazel.exe"" ""%1"""
; 用 Hazel 打开视频文件：登记成这些扩展名的「打开方式」之一，并出现在 设置 → 应用 → 默认应用 里（Windows 不许程序自己抢默认，得用户选）。
; 命令行给的是 file:<路径>：带了协议头，app_links 才会把它交给 Dart，已经开着时也才会转给那个窗口（lib/openfile.dart 处理）。扩展名列表和 openfile.dart 的 videoExts 一致
Root: HKCU; Subkey: "Software\Classes\Hazel.Video"; ValueType: string; ValueName: ""; ValueData: "视频文件"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\Hazel.Video\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\Hazel.exe,0"
Root: HKCU; Subkey: "Software\Classes\Hazel.Video\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\Hazel.exe"" ""file:%1"""
Root: HKCU; Subkey: "Software\Classes\Applications\Hazel.exe"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "Hazel 榛子"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\Applications\Hazel.exe\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\Hazel.exe"" ""file:%1"""
Root: HKCU; Subkey: "Software\Hazel\Capabilities"; ValueType: string; ValueName: "ApplicationName"; ValueData: "Hazel 榛子"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Hazel\Capabilities"; ValueType: string; ValueName: "ApplicationDescription"; ValueData: "私人片库播放器，也能直接播本机的视频"
Root: HKCU; Subkey: "Software\RegisteredApplications"; ValueType: string; ValueName: "Hazel"; ValueData: "Software\Hazel\Capabilities"; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.mkv\OpenWithProgids"; ValueType: string; ValueName: "Hazel.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\Applications\Hazel.exe\SupportedTypes"; ValueType: string; ValueName: ".mkv"; ValueData: ""
Root: HKCU; Subkey: "Software\Hazel\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mkv"; ValueData: "Hazel.Video"
Root: HKCU; Subkey: "Software\Classes\.mp4\OpenWithProgids"; ValueType: string; ValueName: "Hazel.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\Applications\Hazel.exe\SupportedTypes"; ValueType: string; ValueName: ".mp4"; ValueData: ""
Root: HKCU; Subkey: "Software\Hazel\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mp4"; ValueData: "Hazel.Video"
Root: HKCU; Subkey: "Software\Classes\.m4v\OpenWithProgids"; ValueType: string; ValueName: "Hazel.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\Applications\Hazel.exe\SupportedTypes"; ValueType: string; ValueName: ".m4v"; ValueData: ""
Root: HKCU; Subkey: "Software\Hazel\Capabilities\FileAssociations"; ValueType: string; ValueName: ".m4v"; ValueData: "Hazel.Video"
Root: HKCU; Subkey: "Software\Classes\.mov\OpenWithProgids"; ValueType: string; ValueName: "Hazel.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\Applications\Hazel.exe\SupportedTypes"; ValueType: string; ValueName: ".mov"; ValueData: ""
Root: HKCU; Subkey: "Software\Hazel\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mov"; ValueData: "Hazel.Video"
Root: HKCU; Subkey: "Software\Classes\.avi\OpenWithProgids"; ValueType: string; ValueName: "Hazel.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\Applications\Hazel.exe\SupportedTypes"; ValueType: string; ValueName: ".avi"; ValueData: ""
Root: HKCU; Subkey: "Software\Hazel\Capabilities\FileAssociations"; ValueType: string; ValueName: ".avi"; ValueData: "Hazel.Video"
Root: HKCU; Subkey: "Software\Classes\.wmv\OpenWithProgids"; ValueType: string; ValueName: "Hazel.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\Applications\Hazel.exe\SupportedTypes"; ValueType: string; ValueName: ".wmv"; ValueData: ""
Root: HKCU; Subkey: "Software\Hazel\Capabilities\FileAssociations"; ValueType: string; ValueName: ".wmv"; ValueData: "Hazel.Video"
Root: HKCU; Subkey: "Software\Classes\.flv\OpenWithProgids"; ValueType: string; ValueName: "Hazel.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\Applications\Hazel.exe\SupportedTypes"; ValueType: string; ValueName: ".flv"; ValueData: ""
Root: HKCU; Subkey: "Software\Hazel\Capabilities\FileAssociations"; ValueType: string; ValueName: ".flv"; ValueData: "Hazel.Video"
Root: HKCU; Subkey: "Software\Classes\.webm\OpenWithProgids"; ValueType: string; ValueName: "Hazel.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\Applications\Hazel.exe\SupportedTypes"; ValueType: string; ValueName: ".webm"; ValueData: ""
Root: HKCU; Subkey: "Software\Hazel\Capabilities\FileAssociations"; ValueType: string; ValueName: ".webm"; ValueData: "Hazel.Video"
Root: HKCU; Subkey: "Software\Classes\.ts\OpenWithProgids"; ValueType: string; ValueName: "Hazel.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\Applications\Hazel.exe\SupportedTypes"; ValueType: string; ValueName: ".ts"; ValueData: ""
Root: HKCU; Subkey: "Software\Hazel\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ts"; ValueData: "Hazel.Video"
Root: HKCU; Subkey: "Software\Classes\.m2ts\OpenWithProgids"; ValueType: string; ValueName: "Hazel.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\Applications\Hazel.exe\SupportedTypes"; ValueType: string; ValueName: ".m2ts"; ValueData: ""
Root: HKCU; Subkey: "Software\Hazel\Capabilities\FileAssociations"; ValueType: string; ValueName: ".m2ts"; ValueData: "Hazel.Video"
Root: HKCU; Subkey: "Software\Classes\.mts\OpenWithProgids"; ValueType: string; ValueName: "Hazel.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\Applications\Hazel.exe\SupportedTypes"; ValueType: string; ValueName: ".mts"; ValueData: ""
Root: HKCU; Subkey: "Software\Hazel\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mts"; ValueData: "Hazel.Video"
Root: HKCU; Subkey: "Software\Classes\.mpg\OpenWithProgids"; ValueType: string; ValueName: "Hazel.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\Applications\Hazel.exe\SupportedTypes"; ValueType: string; ValueName: ".mpg"; ValueData: ""
Root: HKCU; Subkey: "Software\Hazel\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mpg"; ValueData: "Hazel.Video"
Root: HKCU; Subkey: "Software\Classes\.mpeg\OpenWithProgids"; ValueType: string; ValueName: "Hazel.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\Applications\Hazel.exe\SupportedTypes"; ValueType: string; ValueName: ".mpeg"; ValueData: ""
Root: HKCU; Subkey: "Software\Hazel\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mpeg"; ValueData: "Hazel.Video"
Root: HKCU; Subkey: "Software\Classes\.vob\OpenWithProgids"; ValueType: string; ValueName: "Hazel.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\Applications\Hazel.exe\SupportedTypes"; ValueType: string; ValueName: ".vob"; ValueData: ""
Root: HKCU; Subkey: "Software\Hazel\Capabilities\FileAssociations"; ValueType: string; ValueName: ".vob"; ValueData: "Hazel.Video"
Root: HKCU; Subkey: "Software\Classes\.3gp\OpenWithProgids"; ValueType: string; ValueName: "Hazel.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\Applications\Hazel.exe\SupportedTypes"; ValueType: string; ValueName: ".3gp"; ValueData: ""
Root: HKCU; Subkey: "Software\Hazel\Capabilities\FileAssociations"; ValueType: string; ValueName: ".3gp"; ValueData: "Hazel.Video"
Root: HKCU; Subkey: "Software\Classes\.rmvb\OpenWithProgids"; ValueType: string; ValueName: "Hazel.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\Applications\Hazel.exe\SupportedTypes"; ValueType: string; ValueName: ".rmvb"; ValueData: ""
Root: HKCU; Subkey: "Software\Hazel\Capabilities\FileAssociations"; ValueType: string; ValueName: ".rmvb"; ValueData: "Hazel.Video"
Root: HKCU; Subkey: "Software\Classes\.rm\OpenWithProgids"; ValueType: string; ValueName: "Hazel.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\Applications\Hazel.exe\SupportedTypes"; ValueType: string; ValueName: ".rm"; ValueData: ""
Root: HKCU; Subkey: "Software\Hazel\Capabilities\FileAssociations"; ValueType: string; ValueName: ".rm"; ValueData: "Hazel.Video"
Root: HKCU; Subkey: "Software\Classes\.asf\OpenWithProgids"; ValueType: string; ValueName: "Hazel.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\Applications\Hazel.exe\SupportedTypes"; ValueType: string; ValueName: ".asf"; ValueData: ""
Root: HKCU; Subkey: "Software\Hazel\Capabilities\FileAssociations"; ValueType: string; ValueName: ".asf"; ValueData: "Hazel.Video"
Root: HKCU; Subkey: "Software\Classes\.ogv\OpenWithProgids"; ValueType: string; ValueName: "Hazel.Video"; ValueData: ""; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\Applications\Hazel.exe\SupportedTypes"; ValueType: string; ValueName: ".ogv"; ValueData: ""
Root: HKCU; Subkey: "Software\Hazel\Capabilities\FileAssociations"; ValueType: string; ValueName: ".ogv"; ValueData: "Hazel.Video"

[Run]
Filename: "{app}\Hazel.exe"; Description: "{cm:LaunchProgram,Hazel}"; Flags: nowait postinstall
