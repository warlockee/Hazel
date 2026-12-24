# 在自己的 Windows 机器上出安装包并做冒烟测试（和 .github/workflows/desktop.yml 的 windows 任务同样的步骤）。
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\desktop\build-win.ps1 -Version 1.2.3 -Out D:\dev\hazel-out\1.2.3
# 需要：Flutter、VS 2022 Build Tools（C++）、Go + gcc（cgo 编 hazelnet.dll）、Inno Setup 6、node、ffmpeg（测试服务器合成视频用）。
# 由 scripts/desktop/release.mjs 经 ssh 调用；ssh 进来的会话没有桌面，应用照样能起来放片（实测）。
param([Parameter(Mandatory = $true)][string]$Version, [Parameter(Mandatory = $true)][string]$Out)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8  # 输出里有中文，发版脚本要认「冒烟测试通过」那一行
# ssh 会话的 PATH 是服务启动时的旧值：按注册表里现在的来
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
$env:PUB_CACHE = 'D:\dev\pub-cache'; $env:GOPATH = 'D:\dev\go'
function Run($exe) { & $exe @args; if ($LASTEXITCODE -ne 0) { throw "$exe $args -> exit $LASTEXITCODE" } }
function Fail($msg) { Write-Host "失败：$msg"; exit 1 }

$root = Split-Path (Split-Path $PSScriptRoot)
$proj = Join-Path $root 'flutter_proto'; Set-Location $proj
$ver = (Select-String -Path pubspec.yaml -Pattern '^version:\s*([0-9.]+)').Matches[0].Groups[1].Value
if ($ver -ne $Version) { Fail "pubspec 里是 $ver，要发的是 $Version" }

Write-Host "== 构建 $Version"
Run flutter pub get
Run flutter build windows --release
$rel = Join-Path $proj 'build\windows\x64\runner\Release'

Write-Host "== 网络核心（hazelnet.dll）"
Push-Location (Join-Path $root 'net')
$env:CGO_ENABLED = '1'; $env:CC = 'gcc'
Run go build -tags app -buildmode=c-shared -trimpath -ldflags '-s -w -extldflags "-static"' -o "$rel\hazelnet.dll" ./mobile
Remove-Item "$rel\hazelnet.h" -ErrorAction SilentlyContinue
Pop-Location

Write-Host "== 安装包"
$iscc = @("${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if (!$iscc) { Fail '找不到 Inno Setup 6' }
New-Item -ItemType Directory -Force dist | Out-Null
Run $iscc -Q "-DAppVersion=$Version" "-DSrcDir=$rel" "-O$proj\dist" windows\installer.iss
$setup = "$proj\dist\Hazel-$Version-setup.exe"

Write-Host "== 冒烟测试：静默安装（和应用内更新同样的参数）"
New-Item -ItemType Directory -Force smoke | Out-Null
Remove-Item smoke\* -Force -Recurse -ErrorAction SilentlyContinue
Stop-Process -Name Hazel -Force -ErrorAction SilentlyContinue
# 不能用 -Wait：它连子进程一起等，而安装程序装完会把应用打开
$p = Start-Process $setup -ArgumentList '/SILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=$proj\smoke\install.log" -PassThru
if (!$p.WaitForExit(300000)) { Fail '安装程序 5 分钟没结束' }
if ($p.ExitCode -ne 0) { Fail "安装失败（退出码 $($p.ExitCode)）" }
$exe = "$env:LOCALAPPDATA\Programs\Hazel\Hazel.exe"
if (!(Test-Path $exe)) { Fail "没装上：$exe" }

Write-Host "== 冒烟测试：放视频"
$info = "$proj\smoke\server.json"
# 带上网络组件，服务器才肯分享（牵线地址指到不存在的地方：测试里不往外连）
$env:CGO_ENABLED = '0'; go -C ..\net\cmd\hazel-net build -o "$proj\smoke\hazel-net.exe" .; if ($LASTEXITCODE) { Fail 'hazel-net 没编出来' }; $env:CGO_ENABLED = '1'
$env:HAZEL_NET_BIN = "$proj\smoke\hazel-net.exe"; $env:HAZEL_NET_BROKER = '127.0.0.1:9'; $env:HAZEL_NET_STUN = ''; $env:HAZEL_NET_MAP = 'off'; $env:HAZEL_NET_PORT = '18097'
$srv = Start-Process node -ArgumentList "..\scripts\android\test-server.mjs", "--port", "18080", "--quick", "--info", $info -RedirectStandardOutput smoke\server.log -RedirectStandardError smoke\server.err -PassThru
try {
  for ($i = 0; $i -lt 180 -and !(Test-Path $info); $i++) { Start-Sleep 1 }
  if (!(Test-Path $info)) { Get-Content smoke\server.log, smoke\server.err -ErrorAction SilentlyContinue; Fail '测试服务器没起来' }
  $code = (Get-Content $info | ConvertFrom-Json).userCode
  Stop-Process -Name Hazel -Force -ErrorAction SilentlyContinue
  Start-Sleep 2
  $env:HAZEL_SMOKE_SERVER = 'http://127.0.0.1:18080'
  $env:HAZEL_SMOKE_CODE = $code
  $env:HAZEL_SMOKE_OUT = "$proj\smoke\play.txt"
  Start-Process $exe
  for ($i = 0; $i -lt 90 -and !((Test-Path smoke\play.txt) -and (Select-String -Path smoke\play.txt -Pattern '^playing' -Quiet)); $i++) { Start-Sleep 1 }
  for ($i = 0; $i -lt 25 -and !((Test-Path smoke\play.txt) -and (Select-String -Path smoke\play.txt -Pattern '^share' -Quiet)); $i++) { Start-Sleep 1 }
  Start-Sleep 2
  $alive = [bool](Get-Process Hazel -ErrorAction SilentlyContinue)
  $lines = if (Test-Path smoke\play.txt) { Get-Content smoke\play.txt } else { @() }
  $lines | Where-Object { $_ -notmatch '^open ' } | ForEach-Object { Write-Host $_ }
  if (!($lines -match '^playing')) { Fail "视频没放起来（应用还在运行：$alive）" }
  if (!($lines -match '^net ok 52')) { Fail '网络核心（hazelnet.dll）没加载' }
  if (!($lines -match '^share ok')) { Fail '分享没成（点「分享 → 生成链接 → 复制」以后剪贴板里不是一条链接）' }
  if (!($lines -match '^core ffmpeg n?7\.')) { Fail '播放内核不是 FFmpeg 7（libmpv-2.dll 没换成自己编的？）' }
} finally {
  Stop-Process -Name Hazel -Force -ErrorAction SilentlyContinue
  Stop-Process -Id $srv.Id -Force -ErrorAction SilentlyContinue
}

New-Item -ItemType Directory -Force $Out | Out-Null
Copy-Item $setup $Out -Force
Write-Host "冒烟测试通过（Windows：安装、放视频、网络核心、FFmpeg 7、分享）"
Write-Host "BUILD_OK $Out\Hazel-$Version-setup.exe $((Get-FileHash $setup -Algorithm SHA256).Hash.ToLower())"
