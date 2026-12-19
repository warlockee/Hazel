# 在 Windows 机器上出 Hazel Server 的安装程序并测试（静默安装 → 自检 selftest.mjs → 停止 → 卸载）。
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\server\build-win.ps1 -Version 1.2.3 -Zip D:\dev\hazel-out\server\hazel-server-1.2.3-win-x64.zip -Out D:\dev\hazel-out\server
# -Zip 是 scripts/server/package.sh win-x64 的产物（在 alien-hub 上打，传过来）。需要 Inno Setup 6；测试要管理员权限。
param([Parameter(Mandatory = $true)][string]$Version, [Parameter(Mandatory = $true)][string]$Zip, [Parameter(Mandatory = $true)][string]$Out, [switch]$NoTest)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
function Fail($msg) { Write-Host "失败：$msg"; exit 1 }
$root = Split-Path (Split-Path $PSScriptRoot)
$work = Join-Path $Out 'work'
if (Test-Path $work) { Remove-Item $work -Recurse -Force }
New-Item -ItemType Directory -Force $work | Out-Null
Write-Host "== 解包"
Expand-Archive $Zip "$work\src"
if (!(Test-Path "$work\src\HazelServer.exe") -or !(Test-Path "$work\src\hazel-server\app\server.mjs")) { Fail '包里的东西不全' }
Write-Host "== 安装程序"
$iscc = @("${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if (!$iscc) { Fail '找不到 Inno Setup 6' }
& $iscc /Q "/DAppVersion=$Version" "/DSrcDir=$work\src" "/DIcon=$root\flutter_proto\windows\runner\resources\app_icon.ico" "/O$Out" "$root\deploy\server\windows\installer.iss"
if ($LASTEXITCODE -ne 0) { Fail 'ISCC 失败' }
$setup = "$Out\HazelServer-$Version-setup.exe"
Remove-Item $work -Recurse -Force

if (!$NoTest) {
  Write-Host "== 测试：静默安装"
  $port = 18997
  $media = "$Out\test-media"; New-Item -ItemType Directory -Force "$media\Test" | Out-Null
  $data = "$env:LOCALAPPDATA\HazelServer"
  $hadData = Test-Path $data
  if ($hadData) { Fail "这台机器上已经有 $data（真的装着 Hazel Server？），不在上面测" }
  $app = "$env:ProgramFiles\Hazel Server"
  try {
    $p = Start-Process $setup -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/MEDIA=$media", "/PORT=$port", '/NOOPEN=1' -PassThru
    if (!$p.WaitForExit(300000)) { Fail '安装程序 5 分钟没结束' }
    if ($p.ExitCode -ne 0) { Fail "安装失败（退出码 $($p.ExitCode)）" }
    $ok = $false
    for ($i = 0; $i -lt 60; $i++) { try { if ((Invoke-WebRequest "http://127.0.0.1:$port/health" -UseBasicParsing -TimeoutSec 2).StatusCode -eq 200) { $ok = $true; break } } catch {}; Start-Sleep 1 }
    if (!$ok) { Get-Content "$data\server.log" -Tail 20 -ErrorAction SilentlyContinue; Fail '服务没起来' }
    Write-Host "服务起来了（端口 $port）"
    # 像一台新设备那样走一遍：设置页 → 登录 → 片库 → 封面 → 直接播 → 转码 → 远程访问（用包里自带的 node 和 ffmpeg）
    & "$app\hazel-server\node.exe" "$root\scripts\server\selftest.mjs" "http://127.0.0.1:$port" $media "$app\hazel-server\ffmpeg.exe"
    if ($LASTEXITCODE -ne 0) { Get-Content "$data\server.log" -Tail 30 -Encoding UTF8 -ErrorAction SilentlyContinue; Fail '自检没过' }
    $fw = @(Get-NetFirewallRule -DisplayName 'Hazel Server' -ErrorAction SilentlyContinue).Count
    Write-Host "防火墙规则：$fw 条"
    if ($fw -lt 2) { Fail '防火墙规则没加上' }
    $run = (Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run' -ErrorAction SilentlyContinue).HazelServer
    if (!$run) { Fail '没登记开机启动' }
    Get-Content "$data\server.log" -Encoding UTF8 | Where-Object { $_ -match '^\[net\]' } | Select-Object -First 6 | ForEach-Object { Write-Host ($_ -replace '(\d{1,3}\.){3}\d{1,3}', 'IP') }
    $procs = @(Get-Process HazelServer, node, hazel-net -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$app\*" }).Name -join ' '
    Write-Host "进程：$procs"
    if ($procs -notmatch 'hazel-net') { Fail '远程直连组件没跑起来' }
    # 「停止」：启动器、服务器、远程直连组件都要退掉
    $st = Start-Process "$app\HazelServer.exe" -ArgumentList '--stop' -PassThru; $st.WaitForExit(30000) | Out-Null
    Start-Sleep 2
    $after = @(Get-Process HazelServer, node, hazel-net, ffmpeg -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$app\*" }).Count
    if ($after) { Fail "停止后还有 $after 个进程留着" }
    Write-Host "停止：都退干净了"
  } finally {
    Write-Host "== 测试：卸载"
    $un = "$app\unins000.exe"
    if (Test-Path $un) { $u = Start-Process $un -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART' -PassThru; $u.WaitForExit(120000) | Out-Null; Start-Sleep 3 }
    Remove-Item $data -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item $media -Recurse -Force -ErrorAction SilentlyContinue
  }
  $left = @(Get-Process HazelServer, node, hazel-net -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$app\*" }).Count
  $fwLeft = @(Get-NetFirewallRule -DisplayName 'Hazel Server' -ErrorAction SilentlyContinue).Count
  Write-Host "卸载后：程序目录还在=$(Test-Path "$app\HazelServer.exe") 残留进程=$left 防火墙规则=$fwLeft"
  if ((Test-Path "$app\HazelServer.exe") -or $left -or $fwLeft) { Fail '卸载不干净' }
  Write-Host "测试通过（Windows：安装、自检、防火墙、开机启动、停止、卸载）"
}
Write-Host "SERVER_OK $setup $((Get-FileHash $setup -Algorithm SHA256).Hash.ToLower()) $([int]((Get-Item $setup).Length / 1MB)) MB"
