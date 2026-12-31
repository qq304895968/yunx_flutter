#requires -version 5.1
<#
  云析 YunX —— Windows 安装包（setup.exe）一键构建。

  双击 installer\build-setup.cmd 即可，不需要手动敲命令：
    1. 检查 Flutter SDK；
    2. flutter build windows --release；
    3. 找 Inno Setup（没装就打开官网下载页）；
    4. 编译 installer\yunx.iss，产物在 installer\Output\；
    5. 完成后自动打开产物目录并选中安装包。

  仅维护者打包用。最终用户拿到的只有 installer\Output 里的 setup.exe。
#>

$ErrorActionPreference = 'Stop'

function Pause-Exit([int]$code, [string]$message) {
    if ($message) { Write-Host $message -ForegroundColor Red }
    Read-Host '按回车键关闭窗口'
    exit $code
}

try {
    $scriptDir = $PSScriptRoot
    $repoRoot = Split-Path -Parent $scriptDir
    Set-Location $repoRoot

    Write-Host '=== 云析 YunX Windows 安装包 ===' -ForegroundColor Cyan

    # 1) Flutter SDK
    $flutter = Get-Command flutter.bat -ErrorAction SilentlyContinue
    if (-not $flutter) { $flutter = Get-Command flutter -ErrorAction SilentlyContinue }
    if (-not $flutter) {
        Write-Host '未检测到 Flutter SDK（需要 3.50 或更高）。' -ForegroundColor Yellow
        Write-Host '即将打开官方安装页面，装好后重新双击本脚本。' -ForegroundColor Yellow
        Start-Process 'https://docs.flutter.dev/get-started/install/windows'
        return Pause-Exit 1 ''
    }

    # 2) 构建桌面版
    Write-Host '[1/3] 依赖解析...' -ForegroundColor Cyan
    & $flutter.Source pub get
    if ($LASTEXITCODE -ne 0) { return Pause-Exit 1 'flutter pub get 失败' }

    Write-Host '[2/3] 构建 Windows release（首次会下载引擎，可能需要几分钟）...' -ForegroundColor Cyan
    & $flutter.Source build windows --release
    if ($LASTEXITCODE -ne 0) { return Pause-Exit 1 'flutter build windows 失败' }

    $releaseDir = Join-Path $repoRoot 'build\windows\x64\runner\Release'
    if (-not (Test-Path (Join-Path $releaseDir 'yunx.exe'))) {
        return Pause-Exit 1 "构建产物不完整：$releaseDir"
    }

    # 3) Inno Setup
    $iscc = @(
        "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
        "$env:ProgramFiles\Inno Setup 6\ISCC.exe"
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $iscc) {
        $cmd = Get-Command ISCC.exe -ErrorAction SilentlyContinue
        if ($cmd) { $iscc = $cmd.Source }
    }
    if (-not $iscc) {
        Write-Host '未检测到 Inno Setup 6。' -ForegroundColor Yellow
        Write-Host '即将打开下载页，安装后重新双击本脚本（安装时保持默认路径即可）。' -ForegroundColor Yellow
        Start-Process 'https://jrsoftware.org/isdl.php'
        return Pause-Exit 1 ''
    }

    # 4) 简体中文向导（可选，缺了退回英文）
    $islDir = Join-Path $scriptDir 'Languages'
    $isl = Join-Path $islDir 'ChineseSimplified.isl'
    New-Item -ItemType Directory -Force $islDir | Out-Null
    if (-not (Test-Path $isl)) {
        try {
            $url = 'https://github.com/jrsoftware/issrc/raw/main/Files/Languages/ChineseSimplified.isl'
            Invoke-WebRequest -Uri $url -OutFile $isl -UseBasicParsing -TimeoutSec 90
            $bytes = [IO.File]::ReadAllBytes($isl)
            if ($bytes.Length -lt 3 -or $bytes[0] -ne 0xEF -or $bytes[1] -ne 0xBB -or $bytes[2] -ne 0xBF) {
                [IO.File]::WriteAllBytes($isl, [byte[]](0xEF, 0xBB, 0xBF) + $bytes)
            }
            Write-Host '已获取简体中文语言文件。'
        } catch {
            Remove-Item $isl -ErrorAction SilentlyContinue
            Write-Warning '未能获取简体中文语言文件，安装包将使用英文向导。'
        }
    }

    # 5) 版本号取自 pubspec.yaml，避免与 pubspec / Android versionName 脱节
    $pubspec = Get-Content (Join-Path $repoRoot 'pubspec.yaml') -Raw
    $raw = [regex]::Match($pubspec, '(?m)^version:\s*(\S+)').Groups[1].Value
    if (-not $raw) { return Pause-Exit 1 '无法从 pubspec.yaml 读取版本号' }
    $parts = $raw -split '\+'
    $appVersion = $parts[0]
    $build = if ($parts.Count -gt 1) { $parts[1] } else { '1' }
    $numeric = ($appVersion -split '-')[0]
    $versionNumber = "$numeric.$build"

    Write-Host "[3/3] 编译安装包 $appVersion ($versionNumber)..." -ForegroundColor Cyan
    $iss = Join-Path $scriptDir 'yunx.iss'
    $defines = @(
        "/DAppVersion=$appVersion",
        "/DVersionNumber=$versionNumber",
        "/DBuildNumber=$build"
    )
    & $iscc @defines $iss
    if ($LASTEXITCODE -ne 0) {
        # 多半是下载的简体中文语言文件与本机 Inno Setup 版本不匹配：退回内置英文向导重试。
        Write-Warning '安装包编译失败，去掉下载的中文语言文件后重试'
        Remove-Item $isl -ErrorAction SilentlyContinue
        & $iscc @defines $iss
    }
    if ($LASTEXITCODE -ne 0) { return Pause-Exit 1 "ISCC 编译失败（退出码 $LASTEXITCODE）" }

    $outputDir = Join-Path $scriptDir 'Output'
    $exe = Get-ChildItem (Join-Path $outputDir '*.exe') | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $exe) { return Pause-Exit 1 '未找到生成的安装包' }

    Write-Host ''
    Write-Host "完成：$($exe.FullName)  ($([math]::Round($exe.Length / 1MB, 1)) MB)" -ForegroundColor Green
    Write-Host '把这个 setup.exe 发给用户即可，双击安装，不需要命令行。'
    Start-Process explorer.exe -ArgumentList "/select,`"$($exe.FullName)`""
    Pause-Exit 0 ''
} catch {
    return Pause-Exit 1 "构建中断：$_"
}
