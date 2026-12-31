; 云析 YunX —— Windows x64 安装脚本（Inno Setup 6）
;
; 面向最终用户：双击 setup.exe，向导点「下一步」即可，全程不需要命令行、
; 不需要管理员权限（默认按当前用户安装到 %LOCALAPPDATA%\Programs\YunX）。
;
; 构建方式（任选其一，产物 installer\Output\yunx-setup-<版本>-x64.exe）：
;   1) GitHub Actions：手动运行 build.yml（推荐，见 .github/workflows/build.yml）
;   2) 本机双击 installer\build-setup.cmd
;
; ISPP 参数：
;   /DAppVersion=1.0.0-beta     显示用的版本号（来自 pubspec.yaml 的 versionName）
;   /DVersionNumber=1.0.0.1     文件属性里的数字版本（major.minor.build.revision）
;   /DBuildNumber=1             pubspec 的 build 号
;   /DReleaseDir=<路径>          flutter build windows --release 的输出目录

#ifndef AppVersion
  #define AppVersion "1.0.0-beta"
#endif
#ifndef VersionNumber
  #define VersionNumber "1.0.0.0"
#endif
#ifndef ReleaseDir
  #define ReleaseDir AddBackslash(SourcePath) + "..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir AddBackslash(SourcePath) + "Output"
#endif

#define MyAppName "云析 YunX"
#define MyAppExeName "yunx.exe"
#define ChineseIsl AddBackslash(SourcePath) + "Languages\ChineseSimplified.isl"

; Inno Setup 官方发行包不带简体中文语言文件（属于 unofficial translation），
; CI 会先把它下载到 installer\Languages\。没有时退回英文默认文案。
#if FileExists(ChineseIsl)
  #define MessagesFile ChineseIsl
#else
  #define MessagesFile "compiler:Default.isl"
#endif

#if !FileExists(ReleaseDir + "\" + MyAppExeName)
  #error 未找到 ReleaseDir 下的 yunx.exe：请先运行 flutter build windows --release，或用 /DReleaseDir= 指定输出目录
#endif

[Setup]
; AppId 一经发布不可更改：改了会导致老用户卸载/升级对不上号。
AppId={{55DAD4FE-310B-459E-B916-579EB41B2525}
AppName={#MyAppName}
AppVersion={#AppVersion}
AppPublisher=CYQawa
AppPublisherURL=https://github.com/CYQawa/YunX
AppSupportURL=https://github.com/qq304895968/yunx_flutter/issues
AppUpdatesURL=https://github.com/qq304895968/yunx_flutter/releases
AppCopyright=Copyright (C) 2026 CYQawa · AGPL-3.0
DefaultDirName={autopf}\YunX
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
DisableWelcomePage=no
UninstallDisplayName={#MyAppName}
UninstallDisplayIcon={app}\{#MyAppExeName}
LicenseFile=..\LICENSE
SetupIconFile=..\windows\runner\resources\app_icon.ico
OutputDir={#OutputDir}
OutputBaseFilename=yunx-setup-{#AppVersion}-x64
SetupLogging=yes
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
CloseApplications=yes
CloseApplicationsFilter=*.exe,*.dll
RestartApplications=no
MinVersion=10.0.17763
VersionInfoVersion={#VersionNumber}
VersionInfoProductVersion={#VersionNumber}
VersionInfoProductTextVersion={#AppVersion}
LanguageDetectionMethod=none
ShowLanguageDialog=no

[Languages]
Name: "yunx"; MessagesFile: "{#MessagesFile}"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
; 整个 Release 目录随包分发：flutter_windows.dll、data\、ANGLE、libmpv、
; libgopeed.dll 以及插件自带的运行库都在里面，逐个列举容易漏。
Source: "{#ReleaseDir}\*"; DestDir: "{app}"; Excludes: "*.exp,*.lib,*.pdb,*.ilk"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#MyAppName}}"; WorkingDir: "{app}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
Type: dirifempty; Name: "{app}"

[Code]
const
  // WebView2 Runtime 的注册表位置（机器级安装在 WOW6432Node，用户级在 HKCU）。
  WebView2ClientKey =
    'SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}';
  WebView2DownloadUrl =
    'https://developer.microsoft.com/zh-cn/microsoft-edge/webview2/';

function WebView2RuntimeInstalled: Boolean;
var
  version: string;
begin
  if RegQueryStringValue(HKLM64, WebView2ClientKey, 'pv', version) then
    Result := version <> ''
  else if RegQueryStringValue(HKLM, WebView2ClientKey, 'pv', version) then
    Result := version <> ''
  else
    Result := RegQueryStringValue(HKCU, WebView2ClientKey, 'pv', version) and
      (version <> '');
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  resultCode: Integer;
begin
  if CurStep <> ssPostInstall then Exit;
  if WebView2RuntimeInstalled then Exit;
  if WizardSilent then Exit;
  // 网页登录用到 WebView2；缺运行时时给一次引导，应用内也会再次提示，
  // 并且始终可以用 Cookie / Token 登录，所以不阻断安装。
  if MsgBox('未检测到 Microsoft Edge WebView2 运行时。' + #13#10 +
    '缺少它时网页登录不可用（可改用 Cookie / Token 登录），' + #13#10 +
    '其余功能不受影响。' + #13#10 + #13#10 +
    '现在打开官方下载页面吗？', mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
    ShellExec('open', WebView2DownloadUrl, '', '', SW_SHOWNORMAL, ewNoWait, resultCode);
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  roamingDir: string;
  localDir: string;
begin
  if CurUninstallStep <> usPostUninstall then Exit;
  if UninstallSilent then Exit;
  // 账号凭证、下载记录与日志都在用户目录：默认保留，升级或重装后仍在。
  roamingDir := ExpandConstant('{userappdata}\CYQawa\云析 YunX');
  localDir := ExpandConstant('{localappdata}\YunX');
  if (not DirExists(roamingDir)) and (not DirExists(localDir)) then Exit;
  if MsgBox('是否同时删除账号数据、解析历史与日志？' + #13#10 + #13#10 +
    '删除后无法恢复。仅想重装的话请选择「否」。', mbConfirmation,
    MB_YESNO or MB_DEFBUTTON2) = IDYES then
  begin
    DelTree(roamingDir, True, True, True);
    DelTree(localDir, True, True, True);
  end;
end;
