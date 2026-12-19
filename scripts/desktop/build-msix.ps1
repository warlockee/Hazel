# 出 Microsoft Store 用的包（.msix）：应用商店版——不查更新、不带内置服务器地址。商店自己会给包签名，这里不用证书。
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\desktop\build-msix.ps1 -Version 1.2.3 -Out D:\dev\hazel-out\1.2.3-store `
#       -IdentityName <Partner Center 的 Package/Identity/Name> -Publisher "<CN=…>" -PublisherDisplayName "<发布者显示名>"
# 三个身份参数在 Partner Center → 产品 → 产品标识 里，要一字不差；不给就用测试值（只能本机测，不能上传）。
# -Test：用临时的自签名证书签一份装到本机，放一段视频（和 build-win.ps1 的冒烟测试一样），测完卸掉、证书删掉。要管理员权限。
# 需要：和 build-win.ps1 一样的工具，加 Windows SDK（makeappx / makepri / signtool）。
param([Parameter(Mandatory = $true)][string]$Version, [Parameter(Mandatory = $true)][string]$Out,
  [string]$IdentityName = 'AIMesh.Hazel', [string]$Publisher = 'CN=Hazel Test', [string]$PublisherDisplayName = 'AIMesh LLC', [switch]$Test)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
$env:PUB_CACHE = 'D:\dev\pub-cache'; $env:GOPATH = 'D:\dev\go'
function Run($exe) { & $exe @args; if ($LASTEXITCODE -ne 0) { throw "$exe $args -> exit $LASTEXITCODE" } }
function Fail($msg) { Write-Host "失败：$msg"; exit 1 }

$root = Split-Path (Split-Path $PSScriptRoot)
$proj = Join-Path $root 'flutter_proto'; Set-Location $proj
$ver = (Select-String -Path pubspec.yaml -Pattern '^version:\s*([0-9.]+)').Matches[0].Groups[1].Value
if ($ver -ne $Version) { Fail "pubspec 里是 $ver，要出的是 $Version" }
$kit = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin" -Directory | Where-Object { Test-Path "$($_.FullName)\x64\makeappx.exe" } | Sort-Object Name | Select-Object -Last 1
if (!$kit) { Fail '找不到 Windows SDK（makeappx.exe）' }
$bin = "$($kit.FullName)\x64"

Write-Host "== 构建 $Version（应用商店版）"
Run flutter pub get
Run flutter build windows --release --dart-define=HAZEL_STORE=true --dart-define=HAZEL_SERVER=
$rel = Join-Path $proj 'build\windows\x64\runner\Release'

Write-Host "== 网络核心（hazelnet.dll）"
Push-Location (Join-Path $root 'net')
$env:CGO_ENABLED = '1'; $env:CC = 'gcc'
Run go build -buildmode=c-shared -trimpath -ldflags '-s -w -extldflags "-static"' -o "$rel\hazelnet.dll" ./mobile
Remove-Item "$rel\hazelnet.h" -ErrorAction SilentlyContinue
Pop-Location

Write-Host "== 打包"
$stage = Join-Path $proj 'build\msix'
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
Copy-Item $rel $stage -Recurse
Copy-Item windows\msix\Assets "$stage\Assets" -Recurse
$exts = (Select-String -Path lib\openfile.dart -Pattern "^const videoExts = \[(.*)\];").Matches[0].Groups[1].Value -split ',' | ForEach-Object { $_.Trim().Trim("'") }
$types = ($exts | ForEach-Object { "              <uap:FileType>.$_</uap:FileType>" }) -join "`r`n"
$m = [IO.File]::ReadAllText("$proj\windows\msix\AppxManifest.xml")
$m = $m.Replace('{{NAME}}', $IdentityName).Replace('{{PUBLISHER}}', $Publisher).Replace('{{PUBLISHER_NAME}}', $PublisherDisplayName).Replace('{{VERSION}}', "$Version.0").Replace('{{FILETYPES}}', $types)
[IO.File]::WriteAllText("$stage\AppxManifest.xml", $m, (New-Object Text.UTF8Encoding $false))
# 资源索引：图标按缩放比例 / 尺寸取对应的那张
Push-Location $stage
& "$bin\makepri.exe" createconfig /cf "$proj\build\priconfig.xml" /dq en-US /o | Out-Null
& "$bin\makepri.exe" new /pr $stage /cf "$proj\build\priconfig.xml" /mn "$stage\AppxManifest.xml" /of "$stage\resources.pri" /o | Out-Null
if ($LASTEXITCODE -ne 0) { Fail 'makepri 失败' }
Pop-Location
New-Item -ItemType Directory -Force $Out | Out-Null
$msix = "$Out\Hazel-$Version-store.msix"
& "$bin\makeappx.exe" pack /o /d $stage /p $msix | Select-Object -Last 1
if ($LASTEXITCODE -ne 0) { Fail 'makeappx 失败' }

if ($Test) {
  Write-Host "== 冒烟测试：自签名 → 安装 → 放视频"
  New-Item -ItemType Directory -Force smoke | Out-Null
  Remove-Item smoke\* -Force -Recurse -ErrorAction SilentlyContinue
  $cert = New-SelfSignedCertificate -Type Custom -Subject $Publisher -KeyUsage DigitalSignature -FriendlyName 'Hazel MSIX test' `
    -CertStoreLocation Cert:\CurrentUser\My -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.3', '2.5.29.19={text}')
  $signed = "$proj\smoke\test.msix"; Copy-Item $msix $signed
  $pkg = $null; $srv = $null
  try {
    Export-Certificate -Cert $cert -FilePath "$proj\smoke\test.cer" | Out-Null
    Import-Certificate -FilePath "$proj\smoke\test.cer" -CertStoreLocation Cert:\LocalMachine\TrustedPeople | Out-Null
    & "$bin\signtool.exe" sign /fd SHA256 /sha1 $cert.Thumbprint $signed | Select-Object -Last 1
    if ($LASTEXITCODE -ne 0) { Fail 'signtool 失败' }
    Get-AppxPackage -Name $IdentityName | Remove-AppxPackage
    Add-AppxPackage -Path $signed
    $pkg = Get-AppxPackage -Name $IdentityName
    if (!$pkg) { Fail '没装上' }
    Write-Host "装上了：$($pkg.PackageFullName)"
    $info = "$proj\smoke\server.json"
    $srv = Start-Process node -ArgumentList "..\scripts\android\test-server.mjs", "--port", "18080", "--quick", "--info", $info -RedirectStandardOutput smoke\server.log -RedirectStandardError smoke\server.err -PassThru
    for ($i = 0; $i -lt 180 -and !(Test-Path $info); $i++) { Start-Sleep 1 }
    if (!(Test-Path $info)) { Fail '测试服务器没起来' }
    $code = (Get-Content $info | ConvertFrom-Json).userCode
    Stop-Process -Name Hazel -Force -ErrorAction SilentlyContinue
    # 在包的身份下启动（和从开始菜单点开一样受包的限制）
    # （Invoke-CommandInDesktopPackage 不带当前的环境变量，所以写成一个启动脚本）
    Set-Content "$proj\smoke\launch.cmd" -Encoding ASCII -Value "set HAZEL_SMOKE_SERVER=http://127.0.0.1:18080`r`nset HAZEL_SMOKE_CODE=$code`r`nset HAZEL_SMOKE_OUT=$proj\smoke\play.txt`r`nstart `"`" `"$($pkg.InstallLocation)\Hazel.exe`""
    Invoke-CommandInDesktopPackage -PackageFamilyName $pkg.PackageFamilyName -AppId Hazel -Command cmd.exe -Args "/c $proj\smoke\launch.cmd" -PreventBreakaway
    for ($i = 0; $i -lt 90 -and !((Test-Path smoke\play.txt) -and (Select-String -Path smoke\play.txt -Pattern '^playing' -Quiet)); $i++) { Start-Sleep 1 }
    Start-Sleep 2
    $alive = [bool](Get-Process Hazel -ErrorAction SilentlyContinue)
    $lines = if (Test-Path smoke\play.txt) { Get-Content smoke\play.txt } else { @() }
    $lines | Where-Object { $_ -notmatch '^open ' } | ForEach-Object { Write-Host $_ }
    $inPkg = [bool](Get-Process Hazel -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$($pkg.InstallLocation)*" })
    if (!($lines -match '^playing')) { Fail "视频没放起来（应用还在运行：$alive）" }
    if (!($lines -match '^net ok 52')) { Fail '网络核心（hazelnet.dll）没加载' }
    if (!($lines -match '^core ffmpeg n?7\.')) { Fail '播放内核不是 FFmpeg 7' }
    if (!$inPkg) { Fail '跑起来的不是包里的那个 Hazel.exe' }
    Write-Host "冒烟测试通过（MSIX：安装、在包的身份下放视频、网络核心、FFmpeg 7）"
  } finally {
    Stop-Process -Name Hazel -Force -ErrorAction SilentlyContinue
    if ($srv) { Stop-Process -Id $srv.Id -Force -ErrorAction SilentlyContinue }
    Get-AppxPackage -Name $IdentityName | Remove-AppxPackage -ErrorAction SilentlyContinue
    Get-ChildItem Cert:\LocalMachine\TrustedPeople | Where-Object Thumbprint -eq $cert.Thumbprint | Remove-Item -ErrorAction SilentlyContinue
    Remove-Item "Cert:\CurrentUser\My\$($cert.Thumbprint)" -ErrorAction SilentlyContinue
    Remove-Item $signed, "$proj\smoke\test.cer" -ErrorAction SilentlyContinue
  }
}
Write-Host "MSIX_OK $msix $((Get-FileHash $msix -Algorithm SHA256).Hash.ToLower()) $([int]((Get-Item $msix).Length / 1MB)) MB"
