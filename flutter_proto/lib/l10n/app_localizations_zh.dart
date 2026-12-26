// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get cancel => '取消';

  @override
  String get save => '保存';

  @override
  String get nameServerTitle => '给这台服务器起个名字';

  @override
  String get nameServerHelp => '只在这台设备上显示；留空就显示地址';

  @override
  String get removeServerBody => '这台设备在它上面的连接、收藏和观看记录都会删掉。以后要再连，得重新输入连接码。';

  @override
  String get signOutAndRemove => '退出并移除';

  @override
  String get tabServers => '远端';

  @override
  String get settings => '设置';

  @override
  String get serversEmpty => '还没有连过服务器。点管理员发来的邀请链接会自动连上，也可以手动添加。';

  @override
  String get serversPick => '选一台服务器进去。每台服务器有自己的连接码，由那台服务器的管理员发给你。';

  @override
  String get needCodeAgain => '要重新输入连接码';

  @override
  String get admin => '管理员';

  @override
  String get rename => '起名字';

  @override
  String get addServer => '添加服务器';

  @override
  String get video => '视频';

  @override
  String get allFiles => '所有文件';

  @override
  String get pickerFailed => '打不开文件选择器';

  @override
  String get openFileOrUrl => '打开文件或网址';

  @override
  String get urlHint => '视频网址，或者别人分享的链接';

  @override
  String get chooseLocalFile => '选择本机文件…';

  @override
  String get play => '播放';

  @override
  String get urlMustHttp => '网址要以 http:// 或 https:// 开头';

  @override
  String get libraryEmpty => '片库里还没有视频';

  @override
  String get retry => '重试';

  @override
  String get switchToAnother => '换一台服务器';

  @override
  String get library => '片库';

  @override
  String get currentServer => '正在这台上';

  @override
  String get tapToSwitch => '点一下换过去';

  @override
  String get serverList => '服务器列表';

  @override
  String get serverListSub => '添加、改名、退出某台服务器';

  @override
  String get errTimeout => '连接服务器超时';

  @override
  String get errOffline => '连不上服务器，请检查网络';

  @override
  String get errCodeExpired => '这台设备的连接码已失效，请重新输入';

  @override
  String get errTooMany => '输错太多次了，请稍后再试';

  @override
  String get errBadResponse => '服务器返回异常';

  @override
  String get errNeedAdmin => '需要管理员权限';

  @override
  String get errFailed => '操作失败';

  @override
  String get errNoUrl => '没有拿到播放地址';

  @override
  String get updBadPackage => '安装包校验不通过，请重试';

  @override
  String get updNeedPermission => '需要允许「安装未知应用」：点下面的按钮去打开，再回来点安装。';

  @override
  String get later => '以后再说';

  @override
  String get openSettings => '去设置';

  @override
  String get install => '安装';

  @override
  String get update => '更新';

  @override
  String get localVideos => '本机视频';

  @override
  String get localPermTitle => '从这台设备上的视频看起';

  @override
  String get localStart => '打开一个视频，就开始看';

  @override
  String get serversEmptyTitle => '还没有连上片库';

  @override
  String get pickServerFirst => '先选一座片库';

  @override
  String get localPermBody =>
      '允许 Hazel 读取这台设备上的视频后，它们会列在这里。\n视频只在这台设备上播放，不会上传到任何地方。\n不允许也可以用「打开文件或网址」单独选一个来播。';

  @override
  String get allowVideos => '允许读取视频';

  @override
  String get localEmpty => '这台设备上还没有视频。';

  @override
  String get localPartial => '只列出了你选给 Hazel 的视频';

  @override
  String get localPhotosOff => '「照片」里的视频还没列出来';

  @override
  String get filesHint =>
      '「照片」里的视频在本机页直接就有。别的视频放进「文件」App 的 Hazel 文件夹，也会列在那里。\n选文件时点左上角的 ‹，能看到其他文件夹。';

  @override
  String get localPickMore => '再选几部';

  @override
  String get cloudFetching => '这部存在 iCloud，正在下载，下完就放';

  @override
  String get openVideoFile => '打开视频文件…';

  @override
  String get openWithDesktop => '也可以在文件上点右键，用 Hazel 打开';

  @override
  String get openWithMobile => '也可以在「文件」里选 Hazel 打开';

  @override
  String get recentlyPlayed => '最近播放';

  @override
  String get search => '搜索';

  @override
  String get tabMe => '我的';

  @override
  String get outsideSearch => '搜的是服务器上的片子。\n先在「远端」选一台服务器进去。';

  @override
  String get outsideMe => '收藏和观看历史是跟着服务器存的。\n先在「远端」选一台服务器进去。';

  @override
  String get goToServers => '去「远端」';

  @override
  String get enterServerFirst => '先填写服务器地址（点上面的「填写」）';

  @override
  String get codeFormat => '连接码是 12 位字母和数字';

  @override
  String get clipboardEmpty => '剪贴板里没有邀请链接或连接码';

  @override
  String get serverAddress => '服务器地址';

  @override
  String get serverAddrHint => '例如 http://192.168.1.10:17680';

  @override
  String get serverAddrHelp => '自己架的服务器：地址在服务器的设置页上';

  @override
  String get ok => '好';

  @override
  String get addrMustHttp => '地址不对：要以 http:// 或 https:// 开头';

  @override
  String get loginIntro => '点管理员发来的邀请链接会自动连上；也可以粘贴邀请链接，或手动输入连接码。';

  @override
  String get noServerYet => '还没有填写服务器';

  @override
  String get change => '更改';

  @override
  String get fillIn => '填写';

  @override
  String get accessCode => '连接码';

  @override
  String get pasteInvite => '粘贴邀请链接';

  @override
  String get connecting => '连接中…';

  @override
  String get connect => '连接';

  @override
  String get skipToLocal => '先不连，看本机的视频';

  @override
  String get backAgain => '再按一次返回键退出';

  @override
  String get tabLocal => '本机';

  @override
  String get updBadFile => '下载的文件校验不对，请重试';

  @override
  String get updUnzipFailed => '解压失败';

  @override
  String get updNoApp => '安装包里没有应用';

  @override
  String get updNoPath => '找不到当前应用的位置';

  @override
  String get updFound => '发现新版本';

  @override
  String get updInstalling => '正在安装，应用会自动重新打开…';

  @override
  String get updateNow => '立即更新';

  @override
  String get collapseQ => '收起（Q）';

  @override
  String get searchHint => '搜索片名或分类';

  @override
  String get all => '全部';

  @override
  String get notFound => '没有找到';

  @override
  String get nowPlaying => '正在播放';

  @override
  String get removeFromQueue => '移出待播';

  @override
  String get addToQueue => '加入待播';

  @override
  String get removedFromQueue => '已移出待播';

  @override
  String get queueEmpty => '待播队列是空的\n在片库里点影片右边的 ⊕ 加进来';

  @override
  String get tapAgainClear => '再点一次清空';

  @override
  String get clear => '清空';

  @override
  String get langAuto => '自动识别';

  @override
  String get langJa => '日语';

  @override
  String get langEs => '西班牙语';

  @override
  String get langEn => '英语';

  @override
  String get langKo => '韩语';

  @override
  String get langFr => '法语';

  @override
  String get langDe => '德语';

  @override
  String get langRu => '俄语';

  @override
  String get langPt => '葡萄牙语';

  @override
  String get langIt => '意大利语';

  @override
  String get stageQueued => '排队中';

  @override
  String get stageExtract => '提取音频';

  @override
  String get stageTranscribe => '识别语音';

  @override
  String get stageTranslate => '翻译成中文';

  @override
  String get subNoSpeech => '没有识别到对白（可能整段都是音乐或无人声）';

  @override
  String get subReady => '字幕已生成';

  @override
  String get subCancel => '取消生成';

  @override
  String get off => '关闭';

  @override
  String get subChinese => '中文';

  @override
  String get subOriginal => '原文';

  @override
  String get subBoth => '双语';

  @override
  String get subRegenEllipsis => '重新生成…';

  @override
  String get subDelete => '删除字幕';

  @override
  String get subUnavailable => '这部视频还没有字幕，服务器也暂时不能自动生成。';

  @override
  String get subSrtTip => '也可以把同名的 .srt 字幕文件（如「片名.zh.srt」）放在视频旁边，会自动加载。';

  @override
  String get subWhichLang => '视频说的是什么语言？';

  @override
  String get subLangTip => '开头是音乐或没人说话时自动识别可能判错，已知语言时建议直接选。';

  @override
  String get back => '返回';

  @override
  String get subRegen => '重新生成';

  @override
  String get subGenerate => '生成字幕';

  @override
  String get subtitles => '字幕';

  @override
  String get disconnectTitle => '断开连接？';

  @override
  String get disconnectBody =>
      '断开后要重新输入这台服务器的连接码。收藏和观看记录保留在本机。只是想换一台服务器的话，用「换服务器」就行，不用断开。';

  @override
  String get disconnect => '断开';

  @override
  String get thisDevice => '这台设备';

  @override
  String get switchServer => '换服务器';

  @override
  String get devices => '设备管理';

  @override
  String get devicesSub => '给新设备生成连接码、吊销旧设备';

  @override
  String get localVideosSub => '直接播这台设备上的视频，不经服务器';

  @override
  String get clearHistoryTitle => '清空观看历史？';

  @override
  String get clearHistoryBody => '续播位置也会一起清掉。';

  @override
  String get historyEmpty => '还没有看过的视频';

  @override
  String get favsEmpty => '还没有收藏\n在播放页右侧点「收藏」';

  @override
  String get watchHistory => '观看历史';

  @override
  String get myFavorites => '我的收藏';

  @override
  String get watched => '已看完';

  @override
  String get secAppearance => '外观';

  @override
  String get toDay => '切换到白天';

  @override
  String get toNight => '切换到黑夜';

  @override
  String get gallery => '光阴集';

  @override
  String get gallerySub => '三十幅画，各有晨光和月夜。点一幅全屏看：左右划换画，上下划换光线。';

  @override
  String get galleryCredit => 'AI 辅助创作，取意梵高原作';

  @override
  String get gallerySubDesktop => '三十幅画，各有晨光和月夜。点一幅全屏看：← → 换画，D 换光线，Esc 退出。';

  @override
  String get artStart => '全屏赏画';

  @override
  String get artPrev => '上一幅';

  @override
  String get artNext => '下一幅';

  @override
  String get artDay => '晨光';

  @override
  String get artNight => '月夜';

  @override
  String get artToDay => '换成晨光';

  @override
  String get artToNight => '换成月夜';

  @override
  String get artFill => '铺满全屏（会裁掉一点边）';

  @override
  String get artWhole => '看整幅';

  @override
  String get artClose => '退出赏画';

  @override
  String get idleArt => '闲时挂画';

  @override
  String get idleArtOff => '关闭';

  @override
  String idleArtAfter(int n) {
    return '$n 分钟没人碰，就挂上一幅';
  }

  @override
  String get darkMode => '深色外观';

  @override
  String get darkModeSub => '播放页始终是深色';

  @override
  String get muteOnStart => '启动时静音';

  @override
  String get muteOnStartOn => '每次打开都从静音开始';

  @override
  String get muteOnStartOff => '记住上次的声音开关';

  @override
  String get showStats => '显示播放信息';

  @override
  String get showStatsSub => '在播放页上显示起播、跳转用了多久，以及解码方式';

  @override
  String get secLocalData => '本地数据';

  @override
  String get favsAndHistory => '收藏和观看记录';

  @override
  String get clearCache => '清理缓存';

  @override
  String get clearCacheSub => '清掉封面图片缓存；收藏、历史和登录都保留';

  @override
  String get cacheCleared => '缓存已清理';

  @override
  String get secManage => '管理';

  @override
  String get server => '服务器';

  @override
  String get changeCode => '更换连接码';

  @override
  String get secOther => '其他';

  @override
  String get checkUpdates => '检查更新';

  @override
  String get updCheckFailed => '检查更新失败，请检查网络';

  @override
  String get updChecking => '正在检查更新，请稍候';

  @override
  String get about => '关于';

  @override
  String get android => '安卓';

  @override
  String get serverCopied => '已复制服务器地址';

  @override
  String get licenses => '开源许可';

  @override
  String get licensesLine => '播放内核 mpv、FFmpeg（LGPL）和其它用到的开源软件';

  @override
  String get changeCodeTitle => '更换连接码？';

  @override
  String get changeCodeBody => '会断开当前连接，回到输入连接码的页面。收藏和观看记录保留在本机。';

  @override
  String get changeCodeConfirm => '断开并重新输入';

  @override
  String get localhostWarn =>
      '注意：本机是用 localhost 连的，别的设备用这个地址连不上。请在别的设备上手动填服务器的局域网地址。';

  @override
  String get inviteKeyWarn => '这个链接和码相当于钥匙，只发给要邀请的人。';

  @override
  String get codeCopied => '已复制连接码';

  @override
  String get copyCode => '复制连接码';

  @override
  String get inviteCopied => '已复制邀请链接';

  @override
  String get copyInvite => '复制邀请链接';

  @override
  String get inviteNewDevice => '邀请新设备';

  @override
  String get deviceNameHint => '设备名，比如「客厅电视」';

  @override
  String get adminSub => '可以管理其他设备';

  @override
  String get deviceNameFirst => '先给设备起个名字';

  @override
  String get createInvite => '生成邀请';

  @override
  String get inviteCreated => '邀请已生成';

  @override
  String get inviteDevice => '邀请设备';

  @override
  String get invite => '邀请';

  @override
  String get tapAgainRevoke => '再点一次吊销';

  @override
  String get revoke => '吊销';

  @override
  String get searchHistory => '搜索历史';

  @override
  String get categories => '分类';

  @override
  String get categoriesFailed => '分类加载失败，点这里重试';

  @override
  String get newCodeTitle => '换一个连接码？';

  @override
  String get newCodeBody => '收到一个新的连接码。会断开当前连接，用新的码重新连接。收藏和观看记录保留在本机。';

  @override
  String get sidebarTip => '侧边栏（Ctrl/⌘+B）';

  @override
  String get searchTip => '搜索（/）';

  @override
  String get searchPrompt => '搜索你感兴趣的';

  @override
  String get home => '首页';

  @override
  String get connected => '已连接';

  @override
  String get endedDesktop => '播放完了 · 按空格重播';

  @override
  String get favorited => '已收藏';

  @override
  String get unfavorited => '已取消收藏';

  @override
  String get favorite => '收藏';

  @override
  String get mute => '静音';

  @override
  String get unlock => '解锁';

  @override
  String get prevTip => '上一部（PageUp）';

  @override
  String get nextTip => '下一部（PageDown）';

  @override
  String get inQueue => '已在待播';

  @override
  String get videoUnavailable => '视频暂时无法加载';

  @override
  String get netWaiting => '网络断了，恢复后自动接着放';

  @override
  String get pauseTip => '暂停（空格）';

  @override
  String get playTip => '播放（空格）';

  @override
  String get subtitlesTip => '字幕（V）';

  @override
  String get lockTip => '锁定（防误触）';

  @override
  String get theaterExitTip => '退出影院模式（T）';

  @override
  String get theaterTip => '影院模式（T）';

  @override
  String get fullExitTip => '退出全屏（F / Esc）';

  @override
  String get fullTip => '全屏（F）';

  @override
  String get speed => '倍速';

  @override
  String get normal => '正常';

  @override
  String get unmuteTip => '取消静音（M）';

  @override
  String get muteTip => '静音（M）';

  @override
  String get fileUnplayable => '这个文件放不了';

  @override
  String get endedMobile => '播放完了，点一下画面重播';

  @override
  String get lockedToast => '操作已锁定 · 点右侧的锁解除';

  @override
  String speedLockedToast(Object v) {
    return '已锁定 ${v}x 倍速 · 按住再下滑解除';
  }

  @override
  String releaseToLock(Object v) {
    return '松手锁定 ${v}x 倍速';
  }

  @override
  String get swipeDownLock => '下滑锁定';

  @override
  String get swipeDownUnlock => '下滑解除锁定';

  @override
  String get releaseToUnlock => '松手解除倍速锁定';

  @override
  String get speedUnlockedToast => '已解除倍速锁定';

  @override
  String get unmute => '打开声音';

  @override
  String get lockControls => '锁定操作';

  @override
  String get fullScreen => '全屏';

  @override
  String get landscape => '横屏';

  @override
  String get more => '更多';

  @override
  String get abLoop => 'AB 循环';

  @override
  String get abSetB => '设 B 点';

  @override
  String get abClear => '取消循环';

  @override
  String abAToast(Object t) {
    return 'A 点 $t · 再点一次设 B 点';
  }

  @override
  String abOnToast(Object a, Object b) {
    return '循环播放 $a – $b';
  }

  @override
  String get abOffToast => '已取消循环';

  @override
  String get abTooShort => 'B 点离 A 点太近，换个位置再点';

  @override
  String get segmented => '分段';

  @override
  String get originalFile => '原文件';

  @override
  String get watchLandscape => '⤢ 横屏观看';

  @override
  String get backToPortrait => '回到竖屏';

  @override
  String get previous => '上一部';

  @override
  String get next => '下一部';

  @override
  String get hintDoubleTap => '双击左 / 右半边：退 / 进 10 秒';

  @override
  String get hintDrag => '按住左右拖：拖得越远跳得越多，松手才跳';

  @override
  String get hintHold => '按住不动：2 倍速；左滑 1.5 倍，右滑 3 倍，下滑锁定';

  @override
  String get hintPinch => '双指：放大画面';

  @override
  String get gotIt => '知道了';

  @override
  String get unlockControls => '解除锁定';

  @override
  String get related => '相关';

  @override
  String get relatedFilms => '相关推荐';

  @override
  String get noRelated => '没有同类的片子';

  @override
  String get decSoft => '软解';

  @override
  String get brandName => 'Hazel 榛子';

  @override
  String get secPlayback => '播放';

  @override
  String get secConnection => '连接';

  @override
  String get language => '语言';

  @override
  String get langSystem => '跟随系统';

  @override
  String signOutOf(Object name) {
    return '退出 $name？';
  }

  @override
  String queueNextToast(Object title) {
    return '接着播放待播：$title';
  }

  @override
  String libraryUpdated(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '片库已更新 · 共 $n 个视频',
    );
    return '$_temp0';
  }

  @override
  String libraryWithQueue(int n) {
    return '片库 · 待播 $n';
  }

  @override
  String errHttp(Object code) {
    return '服务器返回异常（HTTP $code）';
  }

  @override
  String updDownloadHttp(Object code) {
    return '下载失败（HTTP $code）';
  }

  @override
  String updDownloadErr(Object e) {
    return '下载失败：$e';
  }

  @override
  String updNewVersion(Object v) {
    return '有新版本 $v';
  }

  @override
  String updSize(Object mb) {
    return '大小 $mb MB';
  }

  @override
  String updDownloading(Object pct) {
    return '正在下载 $pct%';
  }

  @override
  String watchedTo(Object t) {
    return '看到 $t';
  }

  @override
  String get queueTab => '队列';

  @override
  String totalCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '共 $n 部',
    );
    return '$_temp0';
  }

  @override
  String addedToQueueNth(int n) {
    return '已加入待播 · 第 $n 部';
  }

  @override
  String queueSummary(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '共 $n 部，按顺序接着播 · 按住右边 ≡ 拖动排序',
    );
    return '$_temp0';
  }

  @override
  String subAhead(int n) {
    return '（前面还有 $n 个）';
  }

  @override
  String subDetected(Object lang) {
    return '识别语言：$lang · ';
  }

  @override
  String get subKeepWatching => '可以继续观看，完成后自动显示';

  @override
  String subLines(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '共 $n 条',
    );
    return '$_temp0';
  }

  @override
  String get subOrigOnly => '· 仅原文（未翻译）';

  @override
  String subLastFailed(Object msg) {
    return '上次生成失败：$msg';
  }

  @override
  String connectedTo(Object name) {
    return '已连接 $name';
  }

  @override
  String dataSummary(Object f, Object h, Object q) {
    return '$f 部收藏 · $h 条观看记录 · 待播 $q 部';
  }

  @override
  String currentVersion(Object v) {
    return '当前版本 $v';
  }

  @override
  String upToDate(Object v) {
    return '已经是最新版本（$v）';
  }

  @override
  String aboutLine(Object platform, Object v) {
    return 'Hazel 榛子 $platform 版 $v';
  }

  @override
  String inviteHow(Object name) {
    return '邀请「$name」：用那台手机的相机扫码，或者把链接发给它。';
  }

  @override
  String get thisDeviceMark => '（本机）';

  @override
  String codeEnding(Object last4) {
    return '连接码尾号 $last4';
  }

  @override
  String revoked(Object name) {
    return '已吊销「$name」';
  }

  @override
  String noResultsFor(Object q) {
    return '没有找到「$q」相关的视频';
  }

  @override
  String searchTitle(Object q) {
    return '搜索：$q';
  }

  @override
  String connectToQ(Object name) {
    return '连接到 $name？';
  }

  @override
  String inviteSwitchBody(Object name) {
    return '收到一个邀请。会从现在连着的 $name 换到这台服务器；原来那台留在「远端」的列表里，随时可以换回去。';
  }

  @override
  String volumePct(int n) {
    return '音量 $n%';
  }

  @override
  String subtitlesIs(Object mode) {
    return '字幕：$mode';
  }

  @override
  String speedLockedAt(Object v) {
    return '已锁定 ${v}x · 点此解除';
  }

  @override
  String speedAt(Object v) {
    return '${v}x 倍速';
  }

  @override
  String get secUnit => '秒';

  @override
  String statsLine(Object start, Object api, Object first, Object seek) {
    return '起播 $start（要地址 $api + 首帧 $first）\n跳转 $seek';
  }

  @override
  String resetZoom(Object z) {
    return '还原 $z×';
  }

  @override
  String rating(Object s) {
    return '评分 $s';
  }

  @override
  String decHard(Object hw) {
    return '硬解 $hw';
  }

  @override
  String get remoteTitle => '远程访问';

  @override
  String get remoteReady => '已就绪：出门在外可以直接连回这台服务器，不经过任何中转。';

  @override
  String get remoteHard =>
      '已开启，但这台服务器所在的路由器每次连接都换端口：大多数网络下能连，少数网络（对方也这样时）连不上。把服务器接到主路由器下，或在路由器上打开 UPnP，通常能解决。';

  @override
  String get remoteNoUdp =>
      '已开启，但这台服务器发不出 UDP：只能走较慢的 TCP 直连，部分网络下连不上。检查防火墙是否拦了 UDP。';

  @override
  String get remoteOffline => '暂时连不上牵线服务，出门在外的设备现在连不回来；同一局域网里不受影响。会自动重试。';

  @override
  String get remoteOff =>
      '没有开启。开启后出门在外也能直接连回这台服务器（服务器设置 HAZEL_REMOTE=on，并放行端口）。';

  @override
  String get remoteMapped => '路由器已开好入口';

  @override
  String remoteId(Object fp, Object port) {
    return '服务器身份 $fp… · 端口 $port';
  }

  @override
  String get tracks => '音轨·字幕';

  @override
  String get audioTracks => '音轨';

  @override
  String get embeddedSubs => '字幕轨';

  @override
  String get trackOff => '关闭';

  @override
  String get trackDefault => '默认';

  @override
  String get trackImageSub => '图片字幕';

  @override
  String get loadSubFile => '加载字幕文件…';

  @override
  String get subLoadFailed => '字幕加载失败';

  @override
  String get share => '分享';

  @override
  String get shareHow => '对方在浏览器里点开就能看，不用装 App。只看得到这一部。';

  @override
  String get shareDays => '链接多久有效';

  @override
  String nDays(int n) {
    return '$n 天';
  }

  @override
  String shareFrom(String time) {
    return '从 $time 开始放';
  }

  @override
  String get shareSend => '发送链接';

  @override
  String get shareMake => '生成链接';

  @override
  String get shareCopy => '复制链接';

  @override
  String get shareCopied => '已复制分享链接';

  @override
  String get watchTogetherWeb => '在网页里一起看';

  @override
  String get openBrowserFailed => '打不开浏览器';

  @override
  String get sharedFilm => '分享给你的一部片';

  @override
  String get shareWhySignal => '连不上牵线服务。检查一下网络，再试一次。';

  @override
  String get shareWhyOffline => '对方家里的服务器现在不在线，晚点再试。';

  @override
  String get shareWhyOld => '对方的服务器版本太旧，还不能用 App 直接放。请对方更新服务器，或者在浏览器里打开链接。';

  @override
  String get shareWhyExpired => '这个分享已经到期，或者被停掉了。请对方再发一次。';

  @override
  String get shareWhyDenied => '链接不完整，或者已经失效。请对方重新复制一次完整的链接。';

  @override
  String get shareWhyBusy => '这条链接现在看的人满了，等一位看完再来。';

  @override
  String get shareWhySlow => '试得太频繁了，过一分钟再来。';

  @override
  String get shareWhyUnreachable => '这个网络连不过去。换成手机流量或另一个 Wi‑Fi 再试。';

  @override
  String get shareWhyLost => '网络断了一下，请再试一次。';

  @override
  String get shareWhyFull => '这条链接打开过的设备已经满了。请对方再发一条给你。';

  @override
  String shareWhyFullBy(String by) {
    return '这条链接打开过的设备已经满了。请 $by 再发一条给你。';
  }

  @override
  String get shareWhyGone => '这部片已经不在对方的片库里了。';

  @override
  String get shareWhyApp => '这个版本的 App 放不了分享链接，请在浏览器里打开。';

  @override
  String get shareWhyOther => '出错了，请再试一次。';

  @override
  String get delete => '删除';

  @override
  String get deleted => '已删除';

  @override
  String get deleteFailed => '删不了这个视频';

  @override
  String get deleteOneTitle => '删除这个视频？';

  @override
  String deleteManyTitle(int n) {
    return '删除这 $n 部视频？';
  }

  @override
  String get deleteForever => '会从这台设备上彻底删除，找不回来。';

  @override
  String get deleteToTrash => '会移到废纸篓。';

  @override
  String get deleteToBin => '会移到回收站。';

  @override
  String get selectVideos => '选择';

  @override
  String get selectAll => '全选';

  @override
  String selectedVideos(int n) {
    return '已选 $n 部';
  }

  @override
  String get renameVideo => '重命名';

  @override
  String get renameBadChars => '名字里不能有 \\ / : * ? \" < > |';

  @override
  String get renameDot => '名字不能用点开头';

  @override
  String get renameTaken => '这个文件夹里已经有同名的了';

  @override
  String get renameFailed => '没改成。文件可能已经移走，或者不让修改。';

  @override
  String get renamePhoto => '「照片」里的文件名苹果不让别的 App 改，新名字只在 Hazel 里显示。';

  @override
  String get renamePhotoAgain => '只在 Hazel 里显示；清空就变回原来的名字。';

  @override
  String get removeFromList => '从列表中移除';

  @override
  String get moveToTrash => '移到废纸篓';

  @override
  String get moveToBin => '移到回收站';

  @override
  String get coverName => '榛子';

  @override
  String get coverLine => '一眨眼，已入戏。';

  @override
  String coverResume(String title) {
    return '继续看《$title》';
  }

  @override
  String get coverOpen => '收起画，进入本机视频';

  @override
  String get coverSetting => '开场画';

  @override
  String get coverSettingSub => '隔几小时再打开时，先看一整幅画，点一下收起';
}
