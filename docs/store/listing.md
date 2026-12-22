# 上架资料（四个商店共用）

提交前逐项核对；带「待定」的要先定下来。审核员用的连接码不写在这里（仓库是公开的），
提交时在 alien-hub 上取：`docker exec hazel-demo node codes.mjs show "App Review"`。

## 安装包

| 商店 | 怎么出 | 产物 |
|---|---|---|
| Google Play | `scripts/android/store-bundle.sh`（alien-hub） | `release-out/Hazel-<版本>-play.aab` |
| App Store（iPhone / iPad） | mbp：`node scripts/ios/asc.mjs store com.aimesh.player ~/.appstoreconnect/hazel-appstore.mobileprovision`（描述文件过期才要重做），再 `scripts/ios/build-ipa.sh <版本> <输出目录> ~/.appstoreconnect/hazel-appstore.mobileprovision` | `Hazel-<版本>-appstore.ipa` |
| Mac App Store | mbp：`HAZEL_STORE=1 scripts/desktop/build-mac.sh <版本> <输出目录>`（开沙盒，冒烟测试也在沙盒里跑） | `Hazel-<版本>-macstore.pkg` |
| Microsoft Store | win：`scripts\desktop\build-msix.ps1 -Version <版本> -Out <目录> -IdentityName … -Publisher "CN=…" -PublisherDisplayName …`（三个值抄 Partner Center 的「产品标识」） | `Hazel-<版本>-store.msix` |

四个包都是应用商店版：不查更新。哪个版本都不内置服务器地址：第一次打开要点邀请链接，或者填服务器地址和连接码。
苹果两个包用 `xcrun altool --upload-package`（或 Transporter）上传，要先在 App Store Connect 里建好 App 记录。

## 名称

- 名称：**Hazel**（待定：App Store 的名称不能和别的 App 重名，被占了就用「Hazel – Private Media Library」/「Hazel 榛子 – 私人影音库」）
- 副标题（30 字以内）：`Your private media library` / `你自己的私人影音库`
- 分类：照片与视频（App Store）/ 视频播放器和编辑器（Google Play）/ 娱乐（Microsoft Store）
- 包名 / Bundle ID：`com.aimesh.player`

## 简短描述（Google Play，80 字以内）

- EN: `Stream the videos on your own home server or NAS — fast, private, ad-free.`
- 中文：`把家里服务器、NAS 上的视频流畅地放到手机、平板和电脑上，私密、无广告。`

## 详细描述

**English**

Hazel is a player for the media library you host yourself. Run the free Hazel server on your own computer or NAS, enter its address and a connection code in the app, and your videos are ready on every device you own.

• Your library, your server — Hazel has no catalog of its own and provides no content. It only plays what is on a server you (or someone you trust) run.
• Starts fast, seeks fast — playback is tuned for large files and slow links; most formats play directly without conversion.
• Works away from home — devices connect straight to your server; your video never passes through our servers.
• Picks up where you left off — the app remembers your position in each video.
• Subtitles and multiple audio tracks, playback speed, a volume control of its own, and picture-in-picture on phones and tablets.
• Private by design — no account with us, no ads, no analytics, no tracking.

Hazel needs a Hazel server to connect to. Setup instructions: https://get.hazel.direct/

**中文**

榛子（Hazel）是给自己搭的影音库用的播放器。在自己的电脑或 NAS 上运行免费的 Hazel 服务端，在 App 里填上地址和连接码，家里的视频就能在你所有的设备上看。

• 片库是你自己的——Hazel 不提供任何内容，也没有自己的片库，只播放你（或你信任的人）的服务器上的文件。
• 开得快、拖得快——为大文件和慢网络调过；大多数格式直接播放，不用转码。
• 出门也能看——设备直接连你的服务器，视频不经过我们的服务器。
• 接着上次看——每部片看到哪儿，App 都记着。
• 字幕、多音轨、倍速、App 自己的音量；手机和平板上还有画中画。
• 私密——不用注册我们的账号，没有广告、没有统计、不跟踪。

使用前需要先有一台 Hazel 服务器，安装说明：https://get.hazel.direct/

## 关键词（App Store，100 字符以内）

- EN: `media,player,nas,video,library,self-hosted,stream,home server,mkv,private`
- 中文：`影音,播放器,NAS,视频,私人影库,自建,串流,家庭服务器,mkv`

## 链接

- 隐私政策：https://get.hazel.direct/privacy.html
- 支持：https://get.hazel.direct/support.html
- 官网：https://get.hazel.direct/
- 速度实测（对比数字只放这里）：https://get.hazel.direct/speed
- 联系邮箱：待定（三个商店都要一个公开邮箱；有了以后隐私页、支持页一起换上）

## 对外宣称（商店资料、官网、发帖都照这个）

- **商店资料里不写别家的名字，也不写对比数字。** Google Play 的元数据政策把「和其它 App / 品牌比数据」列为违规示例；
  苹果不让在名称、副标题、关键词里放别的 App 名字，也不让写没法验证的宣称。商店里只说自己（现在的「Starts fast, seeks fast」这种），
  对比放在自己的网站上：https://get.hazel.direct/speed 。
- **「世界第一」「最快」不当事实写。** 只比过 VLC、mpv、Jellyfin 三家（默认设置，加上替它们往快里调的几组，一共九种配置）；局域网不领先（多数读数比对手调过的配置慢几到几十毫秒）；外网 / 跨洋的 300 格里没有输的，但那是测速机上的 10 个样片；数字来自测速机不是真机。
  可以写成目标，不能写成结论。（国内的《广告法》另外禁止「最佳」「第一」这类绝对化用语。）
- **引用数字就带上条件**：什么网络、配不配 Hazel 服务器、和谁比、哪天量的。数字只从速度页上取（那一页的数字由 `scripts/bench/speedpage.py` 从原始结果生成），不手写。
- **提到别家只为说明比的是谁**：不用它们的图标，不暗示它们认可；说法要客观、能复现（测速工具和原始结果都在仓库里）。

## 给审核员的说明（三家通用，英文）

```
Hazel is a client for a media server that users host themselves; the app ships with no content.
For review we run a demo server that only contains open-licensed short films
(Big Buck Bunny, Sintel, Tears of Steel, Caminandes — CC BY, Blender Foundation).

On first launch enter:
  Server:           https://demo.hazel.direct
  Connection code:  <取自演示服务器，见本页开头>

No account, sign-up or purchase is involved. The connection code is the only credential.
The app does not collect any data; diagnostics a user chooses to send go to the server they connected to.
```

## 各家问卷怎么答

- **数据收集 / 数据安全（App Store 隐私标签、Google Play 数据安全表）**：没有广告和第三方统计 SDK，不卖不共享；崩溃报告和诊断只发给用户自己连的那台服务器。
  **别直接勾「不收集任何数据」**：远程直连时牵线服务（broker.hazel.direct）会临时处理设备标识和 IP，网络探测会用 Cloudflare、Google 的 STUN。
  各家对「临时处理、不留存」算不算收集规则不同，照问卷的定义逐项答，并且和隐私政策保持一致。
- **加密（苹果出口合规）**：只用系统自带的 HTTPS 和标准加密，属于豁免（Info.plist 里已声明 `ITSAppUsesNonExemptEncryption = false`）。
- **年龄分级**：App 本身没有内容；选「无限制的网络访问：否」、各项内容「无」。用户自己的片库不算 App 提供的内容。
  （苹果可能按「能播放用户自有的任意视频」给 4+ / 12+，以问卷结果为准。）
- **广告**：无。**应用内购买**：无。**价格**：免费。
- **Google Play 目标受众**：18 岁及以上（最省事，不触发家庭政策）。
- **安卓权限说明**：读取视频（`READ_MEDIA_VIDEO`）——用 Hazel 打开手机里的视频文件；没有后台定位、没有「安装未知应用」。
- **Microsoft Store 受限功能 `runFullTrust`**：说明填 `Hazel is a packaged Win32 (Flutter) desktop app; full trust is required to run the desktop executable.`

## 截图和成套材料

2026-12-22 按 1.9.44 的界面整套重做：三个商店的截图（手机、平板、电脑，中英各一套）、文案、图标、置顶图、横幅、审核说明、问卷答案、字段清单。
在 alien-hub 的 `/data/chrome/config/hazel-store-kit/`（chrome-box 里是 `~/hazel-store-kit/`），以那一套为准；本页的文案是早一版的草稿。
播放页、片库、「我的」这些界面改了以后要重拍，工具在 alien-hub 的 `~/.hazel/store-kit-rig/`。

## 还没做的

- 苹果、微软两边的 App 记录建好以后：把包传上去跑各家自己的校验（现在只做到本机签名、安装、播放）。
