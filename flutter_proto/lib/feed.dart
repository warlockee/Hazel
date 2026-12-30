// 竖滑信息流 + 原生播放器（安卓 ExoPlayer）。首页和「从搜索 / 历史 / 相关推荐点进来」的播放页共用。
//
// 播放器池：只给「当前」和「下一部」建播放器（下一部停稳 2.5 秒后才建：/play 会让服务端预热转码，快速划过的片不要去叫醒它），
// 其余一律释放。只有当前这一屏有进度条、手势和字幕。
import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' show AudioTrack, NativePlayer, Player, SubtitleTrack, Tracks;
import 'package:video_player/video_player.dart';

import 'api.dart';
import 'brand.dart';
import 'native.dart';
import 'rename.dart';
import 'picked.dart';
import 'netproxy.dart';
import 'openfile.dart' show OpenFile;
import 'delete.dart';
import 'details.dart';
import 'desktop/mpv_ask.dart';
import 'desktop/mpv_backend.dart' show MediaKitVideoPlayer, PlayStat, exactSeekNext, openAt, playStatFor, playStatsOn;
import 'desktop/player.dart';
import 'desktop/bench.dart';
import 'desktop/smoke.dart';
import 'desktop/theme.dart';
import 'diag.dart';
import 'share.dart';
import 'sharelink.dart';
import 'store.dart';
import 'tunnel.dart';
import 'subtitles.dart';
import 'tracks.dart';
import 'ui.dart';
import 'lang.dart';

/// 全屏中：外壳据此隐藏底部标签栏
final fullscreenOn = ValueNotifier<bool>(false);

/// 画中画小窗里放的那一部（安卓）
final pipSlot = ValueNotifier<Slot?>(null);

/// 小窗里只有画面：盖在整个界面上面
class PipVideo extends StatelessWidget {
  const PipVideo({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Slot?>(
        valueListenable: pipSlot,
        builder: (_, s, _) => ColoredBox(
          color: Colors.black,
          child: s == null ? const SizedBox.expand() : _Video(slot: s, zoom: 1, pan: Offset.zero, fit: BoxFit.contain),
        ),
      );
}

/// 返回键已经被播放页用掉了（退出全屏 / 锁定中）：同一次按键外壳就别再处理。
/// 同一页面上的几个 PopScope 都会收到同一次返回，顺序不定，所以用时间戳判断。
DateTime backConsumedAt = DateTime(0);
bool get backJustConsumed => DateTime.now().difference(backConsumedAt) < const Duration(milliseconds: 300);

/* ───────────── 一部片的播放器 ───────────── */

class Slot extends ChangeNotifier {
  Slot(this.api, this.film, {this.startTime, this.startPaused = false}) {
    _start();
  }
  final Api api;
  final Film film;
  final double? startTime;
  bool startPaused;

  /// 分享链接来的（没有服务器登录这回事，地址要现问）
  ShareFilm? get shared => film is ShareFilm ? film as ShareFilm : null;

  /// 正在看的这部打开多久没回应算失败；失败后隔多久自动重试（测试里调小）
  static int openTimeoutMs = 20000, retryMs = 5000;
  final int ep = 1;

  VideoPlayerController? ctl;
  bool ready = false, ended = false;
  String? error;
  double durHint = 0;
  bool _active = false, _disposed = false;
  bool _wasPlaying = false;
  int _retries = 0;
  Timer? _retryTimer;
  DateTime _lastSave = DateTime(0);
  Duration _lastPos = Duration.zero;
  DateTime _stuckSince = DateTime.now();
  /// 最近一次拖动的目标（还没真正播起来）；断网重试时从这里接着放，而不是退回老位置
  double? _lastSeek;
  /// 重新打开时从第几秒接：出错 / 重试的那一刻记下，打开成功就清掉（留着的话，以后再出一次错会被它带回这个老位置）。
  /// 没有它时（头一回打开）才看 startTime 和观看历史
  double? _resumeAt;
  /// 最后一次看到的播放位置。控制器一出错位置就清零，那时候靠它知道人看到哪了
  double _seenAt = 0;

  /// 网络断了：本机代理正拿着播放器的连接等它回来（见 MediaProxy.broke），而画面已经停住（缓冲放完了）。
  /// 界面上说一句（NetWaitHint），不然看起来像卡死了。缓冲还够放的那一阵不算；一两秒就接上的也不算
  bool netWait = false;
  Timer? _netTimer;
  var _netHits = 0;

  /// 画面停住等数据已经有一小会儿了：界面上转圈看这个，不直接看播放器的「缓冲中」。
  /// 一是那个状态变了没人通知界面——桌面版的画面区只听这里的通知，放本机文件时又没有别的东西顺带让它重画，
  /// 跳转那一下亮起来的转圈会一直挂着（画面早就在放了，转圈还转十来秒）；二是跳转时它只亮几十毫秒，一闪就灭的不值得转圈
  bool waiting = false;
  Timer? _waitTimer;
  /// 停住多久才转圈（测试里调小）
  static int waitShowMs = 300;
  String? _playUrl; // 这一回打开用的地址

  /// 这个地址的数据眼下是不是断着；多久看一次（连着两次都断着才提示）。测试里换掉
  static bool Function(String url) brokeProbe = (u) => MediaProxy.i.broke(u);
  static int netWaitMs = 1000;
  /// 重开时原地接，不套「快看完了就从头放」——出错后的重开都这样（人正看着的地方，离结尾再近也不该从头来）
  var _exactResume = false;
  /// 数据中途断了、内核当成播完的那一回（见 _onTick）：断在第几秒、同一处连着第几回；连着几回重开都没接上
  double? _cutAt;
  var _cutSame = 0, _cutMiss = 0;
  /// 第几回打开。每回 _start 记下自己是第几回：等完回来发现已经不是最新的（期间又重试过）就收手——
  /// 不然旧的那回 20 秒后按「打开超时」处理，会把新的那回正放着的播放器关掉、还把代理重开一遍
  var _opens = 0, _openAtBy = 0;
  String? _openAtKey;
  /// 这一回打开是从第几秒接着放的（续播、断流后重开）；真的从那儿放起来了（放过半秒）、或者人自己拖走了，就清掉。
  /// 清掉之前播放器报的位置不作数：它要是没取到那里的数据，放的会是手里留着的片头（实测断着网重开就是这样）——
  /// 这阵子记观看历史用这个位置（见 _at）；这阵子又报断了，是这回根本没接上（见 _onTick）
  double? _cutFrom;
  double get _at => _cutFrom ?? position;
  bool _askServer = false, _noProxy = false;
  /// 设置里打开「显示播放信息」时才有
  PlayStat? stat;

  double get duration {
    final d = ctl?.value.duration.inMilliseconds ?? 0;
    return math.max(d / 1000, durHint);
  }

  double get position => (ctl?.value.position.inMilliseconds ?? 0) / 1000;

  /// 这部已经从本机删了：别再记它看到哪
  bool gone = false;
  void _save(double t, double dur) {
    if (gone) return;
    final u = film.localUri;
    u != null ? Store.i.saveLocal(u, film.title, t, dur) : Store.i.addHistory(film.id, ep, t, dur);
  }

  String _tunnelBrief() {
    try {
      final st = Tunnel.status(Store.i.server);
      return st == null ? 'off' : (st.entries.where((e) => e.value is! List && e.value is! Map).map((e) => '${e.key}:${e.value}').join(','));
    } catch (e) {
      return 'err $e';
    }
  }

  /// 相邻的片子（上一部 / 下一部）先把数据取回来，不建播放器：片头和续播落点到了本机代理手里，
  /// 划过去时播放器一建好就有数据，不用再等网络。只管列表里带了播放地址的（不用问服务端，也就不会叫醒它转码）
  static void warm(Api api, Film f) {
    final path = f.playPath;
    if (f.localUri != null || path == null || path.contains('.m3u8')) return;
    final h = Store.i.histOf(f.id);
    final t = (h != null && h.ep == 1 ? h.t : 0).toDouble();
    MediaProxy.i.prefetch('${api.keyed}$path', at: f.playDuration > 0 ? resumeFrom(t, f.playDuration) : 0);
  }

  /// 「照片」、Hazel 文件夹里的一部换成文件地址。只存在 iCloud 的，划到它了才下载：预先备着的下一部不偷跑流量
  Future<String> _photo(String uri, bool Function() stale) async {
    while (!stale()) {
      if (_active) Native.onCloudFetch = () => toast(L.cloudFetching, d: const Duration(seconds: 4));
      final f = await Native.videoFile(uri, net: _active);
      if (f == null) throw Exception('photo unreadable');
      if (f != 'cloud') return f;
      while (!_active && !stale()) {
        await Future.delayed(const Duration(milliseconds: 200));
      }
    }
    return uri;
  }

  Future<void> _start() async {
    final mine = ++_opens;
    bool stale() => _disposed || mine != _opens;
    var usedDirect = false;
    var usedProxy = false;
    try {
      final sw = Stopwatch()..start();
      // 列表里已经带了播放地址的片子不用再问服务端（省一个来回）；用它播不起来（片库刚变过）就老老实实问一次
      final direct = !_askServer && ep == 1 ? film.playPath : null;
      usedDirect = direct != null;
      final local = film.localUri;
      // 分享链接：地址每次打开都现问（见 sharelink.dart）；记进度、记「最近播放」用的还是链接本身
      final shared = this.shared != null ? await this.shared!.resolve() : null;
      final info = shared != null
          ? PlayInfo(shared.url, shared.duration)
          : local != null
          ? PlayInfo(OpenFile.isHeld(local) ? await _photo(local, stale) : local, 0)
          : direct != null ? PlayInfo('${api.keyed}$direct', film.playDuration) : await api.play(film.id, ep: ep);
      if (stale()) return;
      // 手机上本机代理的监听会被系统悄悄收走（应用被挂起过；系统在后台预先启动过应用也算），
      // 连上去不报错、只是没回应。用之前先确认它还在（本机连一下，1 毫秒的事），不在就重开
      if ((local == null || shared != null) && !_noProxy && !isDesktop) await MediaProxy.i.ensureAlive(notify: false);
      if (stale()) return;
      // 经本机代理播（连接常热、片头可能已经取回来了）；代理出了问题就直连
      final url = _noProxy ? info.url : MediaProxy.i.wrap(info.url);
      usedProxy = url != info.url;
      _playUrl = url;
      Diag.add('open film=${film.id} kind=${shared != null ? 'shared' : local != null ? 'local' : direct != null ? 'listed' : 'asked'} proxy=$usedProxy api=${sw.elapsedMilliseconds}ms active=$_active '
          'tunnel=${local != null ? '-' : _tunnelBrief()}');
      if (playStatsOn) stat = playStatFor(url)..apiMs = sw.elapsedMilliseconds;
      durHint = info.duration;
      // 续播：显式指定的起点优先，否则看观看历史（快看完的从头放，见 resumeFrom）
      final h = Store.i.histOf(film.id);
      final kept = local != null ? Store.i.localAt(local) : 0.0;
      // 分享的人指定了从哪儿看、自己又还没看过：就从那儿放，离片尾再近也不改成从头
      final pointed = shared != null && _resumeAt == null && startTime == null && kept <= 0 && shared.from > 0;
      final t = (_resumeAt ?? startTime ?? (pointed ? shared.from : local != null ? kept : h != null && h.ep == ep ? h.t : 0)).toDouble();
      // 时长事先知道的（片库里的都知道）：打开时就让播放器直接从那里放，不先出片头的画面再跳一次。
      // 按需转码的（HLS，播放列表越播越长）照旧打开后再跳
      final uri = Uri.parse(url);
      // 中途断流后重开的：就从断的地方接，离结尾再近也不从头放
      double startAt(double d) => _exactResume || pointed && (d <= 0 || t < d - 1) ? t : resumeFrom(t, d);
      final openFrom = info.duration > 0 && !info.url.contains('.m3u8') ? startAt(info.duration) : 0.0;
      // 登记给播放器后端（它打开这个地址时取走）。从头放的也要清一下：同一个地址上一回登记了没用上的，别带偏这一回
      _openAtBy = mine;
      _openAtKey = '$uri';
      if (openFrom > 0) {
        openAt['$uri'] = openFrom;
        // 同时告诉本机代理：它不等播放器来要，现在就去取续播落点那一段（手指按下时没来得及取完的，这里接上）
        if (usedProxy) MediaProxy.i.prefetch(info.url, at: openFrom);
      } else {
        openAt.remove('$uri');
      }
      final c = VideoPlayerController.networkUrl(
        uri,
        formatHint: info.url.contains('.m3u8') ? VideoFormat.hls : null,
        // 离开应用时停不停由我们自己定（见 FeedView 的前后台处理）：播放器自带的「一进后台就停」会把刚缩成小窗的片子停掉
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: false, allowBackgroundPlayback: true),
      );
      ctl = c;
      // 打开一直没回应（本机代理没了、连接半死）也要有个头：超时按失败走，下面会换条路重开
      // 只对正在看的这部计时：预先备着的那部在前一部停着时本来就要等（桌面版一启动是停着的），那不算失败
      final init = c.initialize();
      var done = false, waited = 0;
      unawaited(init.then((_) => done = true, onError: (_) => done = true));
      try {
        while (!done) {
          await Future.any([init.catchError((_) {}), Future.delayed(const Duration(milliseconds: 500))]);
          if (done || stale()) break;
          waited = _active ? waited + 500 : 0;
          if (waited == Diag.slowOpenMs) Diag.trouble('SLOW open film=${film.id} still waiting after ${sw.elapsedMilliseconds}ms proxy=$usedProxy');
          if (waited >= openTimeoutMs) throw TimeoutException('open took over ${openTimeoutMs ~/ 1000}s');
        }
        if (done) await init;
      } finally {
        // 没用上的（打开失败 / 超时）别留着：下回同一个地址要从头放时会被它带偏。
        // 同一个地址上更新的一回已经登记过的（重试赶上了这一回还没收手），那是它的，不动
        if (_openAtBy == mine || _openAtKey != '$uri') openAt.remove('$uri');
      }
      if (stale()) {
        c.dispose();
        return;
      }
      Diag.add('opened film=${film.id} ${sw.elapsedMilliseconds}ms');
      if (benchFilms > 0) smokeReport('bench opened film=${film.id} ${sw.elapsedMilliseconds}ms active=$_active proxy=$usedProxy');
      await c.setVolume(Store.i.playVolume);
      // 打开时没能从续播的位置放的（时长事先不知道；或者真实时长和事先说的不一样，该不该从头放的结论变了）：现在跳过去
      final from = startAt(duration);
      if ((from - openFrom).abs() > 0.5) {
        await c.seekTo(Duration(milliseconds: (from * 1000).round()));
      } else if (from > 0) {
        // 已经在那里了：把位置告诉控制器（它要等开始放了才自己去问），进度条、续播点从一开始就是对的
        c.value = c.value.copyWith(position: Duration(milliseconds: (from * 1000).round()));
      }
      c.addListener(_onTick);
      _watchTracks();
      ready = true;
      error = null;
      _retries = 0;
      _cutFrom = from > 0 ? from : null;
      _seenAt = from;
      _resumeAt = null;
      _exactResume = false;
      // 预加载的下一部还没真正看，不记历史；成为当前这部时再记
      if (_active) _save(from, duration);
      if (_active && !startPaused) c.play();
      notifyListeners();
    } catch (e) {
      if (benchFilms > 0) smokeReport('bench open FAILED film=${film.id} active=$_active proxy=$usedProxy e=$e');
      Diag.add('open failed film=${film.id} proxy=$usedProxy direct=$usedDirect disposed=$_disposed tunnelErr=${Tunnel.lastError()} e=${film.localUri != null && shared == null ? '(local file) ${e.runtimeType}' : e}');
      if (stale()) return;
      Diag.trouble('open given up film=${film.id}');
      if (usedProxy) {
        _noProxy = true;
        unawaited(MediaProxy.i.restart());
        final old = ctl;
        ctl = null;
        old?.dispose();
        return _start();
      }
      if (usedDirect) {
        _askServer = true;
        final old = ctl;
        ctl = null;
        old?.dispose();
        return _start();
      }
      debugPrint(hideKeys('play ${film.id} failed: $e'));
      smokeReport('play ${film.id} failed: $e');
      error = e is ApiError ? e.msg : film.local && shared == null ? L.fileUnplayable : L.videoUnavailable;
      notifyListeners();
      // 本地文件放不了，再试也一样
      if (e is ShareError ? e.again : !film.local || film.localUri!.startsWith('http')) _scheduleRetry();
    }
  }

  /// 失败后每 5 秒自动重试，最多 6 次；重试会重新拿播放地址
  void _scheduleRetry() {
    if (_retries >= 6 || _disposed) return;
    _retries++;
    _retryTimer?.cancel();
    _retryTimer = Timer(Duration(milliseconds: retryMs), retry);
  }

  void retry() {
    if (_disposed) return;
    _retryTimer?.cancel();
    final old = ctl;
    if (ready) {
      _resumeAt = _lastSeek ?? _at;
      _exactResume = true;
    }
    ctl = null;
    ready = false;
    error = null;
    _netOff(tell: false);
    notifyListeners();
    old?.removeListener(_onTick);
    old?.dispose();
    _start();
  }

  /// 画面停住等数据的时候，定时看一眼是不是网络断了（见 netWait）
  void _netWatch(bool buffering) {
    if (buffering) {
      _netTimer ??= Timer.periodic(Duration(milliseconds: netWaitMs), (_) => _netCheck());
      if (!waiting) {
        _waitTimer ??= Timer(Duration(milliseconds: waitShowMs), () {
          _waitTimer = null;
          waiting = true;
          notifyListeners();
        });
      }
    } else if (_netTimer != null || netWait || waiting) {
      _netOff();
    }
  }

  void _netCheck() {
    final c = ctl, u = _playUrl;
    final down = c != null && u != null && ready && error == null && c.value.isBuffering && brokeProbe(u);
    _netHits = down ? _netHits + 1 : 0;
    final on = _netHits >= 2;
    if (on) _askShared();
    if (on == netWait) return;
    netWait = on;
    notifyListeners();
  }

  /// 分享的片子看着看着断了：可能不是网络，是分享被停掉 / 到期了（对面直接把连接掐了，看起来和断网一样）。
  /// 问一声，真是这样就重开——重开会把原因说出来；别的情况（真断网）接着等，隔 10 秒再问
  DateTime _askedAt = DateTime(0);
  Future<void> _askShared() async {
    final f = shared, mine = _opens, now = DateTime.now();
    if (f == null || now.difference(_askedAt) < const Duration(seconds: 10)) return;
    _askedAt = now;
    try {
      await f.resolve();
    } on ShareError catch (e) {
      if (!_disposed && mine == _opens && netWait && !e.again && e.why != 'slow') retry();
    }
  }

  void _netOff({bool tell = true}) {
    _netTimer?.cancel();
    _netTimer = null;
    _netHits = 0;
    _waitTimer?.cancel();
    _waitTimer = null;
    if (!netWait && !waiting) return;
    netWait = waiting = false;
    if (tell) notifyListeners();
  }

  void _onTick() {
    final c = ctl;
    if (c == null) return;
    final v = c.value;
    // 桌面（mpv）：没有声音输出设备（蓝牙耳机断开等）只是没声音，画面照放，不算失败
    final fatal = v.hasError && !(v.errorDescription ?? '').contains('audio device');
    if (fatal && error == null) {
      _netOff(tell: false);
      debugPrint(hideKeys('player ${film.id} error: ${v.errorDescription}'));
      Diag.trouble('player error: ${film.local && shared == null ? '(local file)' : v.errorDescription}');
      smokeReport('player ${film.id} error: ${v.errorDescription}');
      // 数据中途断了、内核当成播完的（mpv_backend 的 _cutShortAt 把它改报成出错）：这部片没看完，不记成看完、不换下一部。
      // 记住断在哪，马上从那儿重新打开——网络通着就接上了；不通，打开失败后照常提示、定时重试，续播点都在
      final cut = double.tryParse(RegExp(r'^cut short at ([\d.]+)').firstMatch(v.errorDescription ?? '')?.group(1) ?? '');
      final from = _cutFrom;
      if (cut != null && from != null && cut < from - 3) {
        // 上一回的重开没接上：内核没取到续播点那里的数据，放的是手里留着的片头，然后又「到头」了。
        // 报上来的这个位置不是人看到的地方，续播点还是原来那个（实测：不拦的话续播点被冲成 2 秒）。换个办法——
        // 重新问服务器要地址（原来的可能过期了），照常提示、定时重试；连着三回都这样就不再自己试了，等人来点
        //（每回「打开成功」都会把重试次数清零，不另数的话会没完没了：放两秒片头、提示、再放两秒片头）
        _resumeAt = _lastSeek ?? from;
        _exactResume = true;
        _askServer = true;
        error = L.videoUnavailable;
        ready = false;
        notifyListeners();
        if (++_cutMiss <= 3) _scheduleRetry();
        return;
      }
      if (cut != null) {
        _cutSame = _cutAt != null && (cut - _cutAt!).abs() < 2 ? _cutSame + 1 : 1;
        _cutAt = cut;
        final at = _resumeAt = _lastSeek ?? cut;
        _exactResume = true;
        ready = false;
        // 先把自己的状态定下来（重开，或者挂上出错），最后才记历史：记历史会让所有播放器同步一遍音量，控制器跟着再通知一次，
        // 那时出错还挂在它身上——状态没定就会重进到这里，把同一回断流数成「同一处又断了」（实测：本该立刻重开的多等了 5 秒）
        if (_cutSame == 1) {
          retry();
        } else {
          // 同一处又断了（重开接上了，放到这儿又不行）：别一遍遍马上重来。照常提示；第二回还自动重试一次
          //（重新问服务器要地址），再不行就等人来点
          _askServer = true;
          error = L.videoUnavailable;
          notifyListeners();
          if (_cutSame == 2) _scheduleRetry();
        }
        if (_active && durHint > 0) _save(at, durHint);
        return;
      }
      // 别的出错：从出错前最后看到的地方接（控制器的位置这时已经清零；人刚拖过还没放起来的，用拖到的地方）。
      // 一个位置都没见过（刚打开就出错）：_resumeAt 不动，重开时和这一回从同一个地方起
      final seen = _lastSeek ?? (_seenAt > 0 ? _seenAt : null);
      if (seen != null) {
        _resumeAt = seen;
        _exactResume = true;
      }
      error = L.videoUnavailable;
      ready = false;
      notifyListeners();
      _scheduleRetry();
      return;
    }
    if (!fatal) _seenAt = _at;
    _netWatch(!fatal && ready && v.isBuffering);
    if (v.isPlaying != _wasPlaying) {
      _wasPlaying = v.isPlaying;
      if (_active) Diag.add('playing=${v.isPlaying} pos=${position.toStringAsFixed(1)} buffering=${v.isBuffering} size=${v.size.width.round()}x${v.size.height.round()}');
      notifyListeners(); // 画中画的按钮和「离开时要不要缩成小窗」跟着它变
    }
    final now = DateTime.now();
    // A-B 循环：过了 B 点（或者已经播完）就回 A 点；刚跳过的 1 秒内不重复跳。
    // 只看 B 点：跳转落在关键帧上，可能比 A 早好几秒，拿「比 A 早」当条件会在 A 前面原地打转
    final lb = loopB;
    if (_loopPending && lb != null && position < lb) _loopPending = false;
    // 精确跳转要从关键帧解码到 A 点，慢的机器上可能超过 1 秒：位置回到 B 之前才算跳完，最多等 5 秒
    final waited = now.difference(_loopJumpAt).inMilliseconds;
    if (loopA != null && lb != null && (v.isPlaying || ended) && waited > (_loopPending ? 5000 : 1000) && position >= lb) {
      _loopJumpAt = now;
      _loopPending = true;
      seekTo(loopA!, exact: true).then((_) => _active ? ctl?.play() : null);
      return;
    }
    if (v.isPlaying && !v.isBuffering && _lastSeek != null && (position - _lastSeek!).abs() < 3) _lastSeek = null;
    if (_cutFrom != null && v.isPlaying && !v.isBuffering && position > _cutFrom! + 0.5) {
      _cutFrom = null;
      _cutMiss = 0;
    }
    // 断过的那个地方已经放过去了（或者人去了别处）：下回再断算头一回，马上重开
    if (_cutAt != null && v.isPlaying && !v.isBuffering && (position - _cutAt!).abs() > 10) {
      _cutAt = null;
      _cutSame = 0;
    }
    if (v.isPlaying && now.difference(_lastSave).inSeconds >= 5) {
      _lastSave = now;
      _save(_at, duration);
    }
    // 播完：到结尾、或者在离结尾 2 秒内卡住超过 3 秒（有的片结尾时间戳不齐，播放器会停在那儿不报完成）
    final dur = duration;
    final leaving = _leavingEnd;
    if (leaving != null && (position < dur - 2 || now.difference(leaving).inSeconds >= 5)) {
      _leavingEnd = null;
      _stuckSince = now;
    }
    if (_leavingEnd != null) return;
    if (!ended && dur > 0 && !v.hasError && error == null) {
      final pos = position;
      // isCompleted 在播完后往回跳时还会保持 true，所以也要看位置
      final atEnd = (v.isCompleted && pos >= dur - 1) || (pos >= dur - 0.3 && !v.isPlaying && !v.isBuffering);
      if (v.position != _lastPos) {
        _lastPos = v.position;
        _stuckSince = now;
      }
      final stuck = pos >= dur - 2 && now.difference(_stuckSince).inSeconds >= 3 && _active;
      if (atEnd || stuck) {
        Diag.add('ended film=${film.id} pos=${pos.toStringAsFixed(1)} dur=${dur.toStringAsFixed(1)} completed=${v.isCompleted} playing=${v.isPlaying} stuck=$stuck');
        ended = true;
        c.pause();
        _save(dur, dur);
        notifyListeners();
      }
    } else if (ended && v.isPlaying) {
      ended = false;
      notifyListeners();
    }
  }

  /// 放完了、又离开过这一部（自动切到下一部之后再划回来）：退回开头，当成还没放过。
  /// 不退的话它一直记着「放完了」，划回来播放器稍有动静就被当成又放完一次，马上又切走——人就回不去了
  void rewindIfEnded() {
    if (!ended) return;
    ended = false;
    _cutFrom = null;
    _leaveEnd();
    unawaited(ctl?.seekTo(Duration.zero));
  }

  /// 放完以后正往回跳：播放器报的位置还停在结尾，这时候不算「又放完了」。跳到位、或者等了 5 秒就照常判断
  DateTime? _leavingEnd;
  void _leaveEnd() => _leavingEnd = DateTime.now();

  bool get active => _active;
  void setActive(bool on) {
    if (_active == on) return;
    _active = on;
    _stallWatch(on);
    final c = ctl;
    if (c == null || !ready) return;
    if (on) {
      _save(_at, duration);
      if (!startPaused && !ended) c.play();
    } else {
      c.pause();
      _save(_at, duration);
    }
  }

  Future<void> play() async {
    final c = ctl;
    if (c == null || !ready) return;
    startPaused = false;
    if (ended) {
      ended = false;
      // 播完后又往回跳了：从跳到的位置接着放；还停在结尾才从头重播
      if (position >= duration - 1) {
        _cutFrom = null; // 从头重播：之后的位置就是播放器说的
        _leaveEnd();
        await c.seekTo(Duration.zero);
      }
    }
    await c.play();
    notifyListeners();
  }

  Future<void> pause() async {
    await ctl?.pause();
    notifyListeners();
  }

  /// 放开这个文件（电脑上正放着的删不掉）；没删成的话 retry() 从原处接着放
  Future<void> letGo() async {
    final old = ctl;
    if (old == null) return;
    if (ready) {
      _resumeAt = _lastSeek ?? _at;
      _exactResume = true;
    }
    ctl = null;
    ready = false;
    _netOff(tell: false);
    notifyListeners();
    old.removeListener(_onTick);
    await old.dispose();
  }

  /// 「在网页里一起看」（只有分享来的片子有）：一起看只有网页会。这边停下，切回来也不自己接着放——不然两边一起出声
  Future<void> toWeb() async {
    final f = shared;
    if (f == null) return;
    startPaused = true;
    await pause();
    if (!await Native.openUrl(f.link.webUri)) toast(L.openBrowserFailed);
  }

  /* ── 音轨 / 内嵌字幕（文件里自带的）── */
  List<AudioTrack> audioTracks = const [];
  List<SubtitleTrack> subTracks = const [];
  /// 现在选中的（内核的编号；没选是 no）
  String aid = '', sid = '';
  String? _wantAid, _wantSid;
  /// 用户在这部片里亲手选了内嵌字幕：它优先于服务端生成的字幕（两套不叠着放）
  bool preferEmb = false;
  /// 内嵌字幕当前这一句（文字类字幕由界面自己画；图片类的由内核直接画进画面）
  final embSub = ValueNotifier<String>('');
  final _trackSubs = <StreamSubscription>[];
  bool get hasTrackChoice => audioTracks.length > 1 || subTracks.isNotEmpty;
  static const _bitmapSubs = {'hdmv_pgs_subtitle', 'dvd_subtitle', 'dvb_subtitle', 'xsub', 'dvb_teletext'};
  static bool isBitmapSub(SubtitleTrack t) => _bitmapSubs.contains(t.codec);

  // 诊断：在放却不往前走（卡住）超过 2 秒，把播放器当时的状态记下来
  Timer? _stallTimer;
  double _stallPos = -1;
  /// 放着的时候每分钟记一笔：这一分钟用了几成 CPU、系统说热不热、掉没掉电、是不是在用 CPU 画（发烫时拿来找原因）
  static num _cpu0 = 0, _up0 = 0;
  static DateTime _heatAt = DateTime(0);
  void _heat() {
    final now = DateTime.now();
    if (now.difference(_heatAt).inSeconds < 60) return;
    _heatAt = now;
    unawaited(() async {
      final m = await Native.vitals(), np = core;
      if (m.isEmpty || np == null) return;
      final cpu = m['cpu'] as num, up = m['up'] as num, span = up - _up0;
      final used = _up0 > 0 && span > 0 && span < 90 ? '${(100 * (cpu - _cpu0) / span).round()}%' : '-';
      _cpu0 = cpu;
      _up0 = up;
      Diag.add('heat=${m['heat']} cpu=$used cpuDraw=${m['cpuDraw']} battery=${m['battery']} charging=${m['charging']} saver=${m['saver']} hw=${await ask(np, 'hwdec-current')} '
          '${await ask(np, 'video-codec')} ${await ask(np, 'width')}x${await ask(np, 'height')} fps=${await ask(np, 'container-fps')} cache=${await ask(np, 'demuxer-cache-duration')} drop=${await ask(np, 'frame-drop-count')}');
    }());
  }

  int _stallN = 0;
  void _stallWatch(bool on) {
    _stallTimer?.cancel();
    _stallTimer = null;
    if (!on || !Diag.on) return;
    _stallN = 0;
    _stallTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      final c = ctl;
      if (c == null || !ready || !c.value.isPlaying) { _stallN = 0; return; }
      if (Platform.isIOS) _heat();
      final pos = c.value.position.inMilliseconds / 1000;
      if ((pos - _stallPos).abs() > 0.05) { _stallPos = pos; if (_stallN >= 2) Diag.add('stall over at ${pos.toStringAsFixed(1)} after ${_stallN}s'); _stallN = 0; return; }
      _stallN++;
      if (_stallN != 2 && _stallN != 6) return;
      final np = _mk?.platform;
      if (np is! NativePlayer) return;
      // 是跳转还没落定：那归后端报（mpv_backend 的 _watchSeek），这里只管放着放着停住的
      if (!Platform.isIOS && await ask(np, 'seeking') == 'yes') return;
      // 内核说它正走着（刚跳完、进度还没报过来）：再看几秒，真停住了 6 秒那一下会记
      if (!Platform.isIOS && _stallN == 2 && await ask(np, 'core-idle') == 'no') return;
      final out = <String>[];
      for (final k in const ['time-pos', 'audio-pts', 'core-idle', 'paused-for-cache', 'seeking', 'pause', 'eof-reached', 'demuxer-cache-duration', 'demuxer-cache-idle',
        'cache-buffering-state', 'hwdec-current', 'video-codec', 'audio-codec', 'current-ao', 'audio-params/samplerate', 'audio-params/channel-count', 'avsync',
        'frame-drop-count', 'decoder-frame-drop-count', 'vo-delayed-frame-count', 'estimated-vf-fps', 'container-fps', 'file-format', 'video-params/pixelformat', 'video-bitrate']) {
        try { out.add('$k=${await ask(np, k)}'); } catch (_) {}
      }
      Diag.trouble('STALL ${_stallN}s film=${film.id} ${out.join(' ')}');
      // 内核说自己在放、缓冲也够，可声音和画面都不走：声音输出停了（画面是跟着声音走的）。把声音输出重开一次
      if (_stallN == 2 && Platform.isIOS) {
        try {
          if (await ask(np, 'core-idle') == 'no' && await ask(np, 'paused-for-cache') == 'no') {
            await np.command(['ao-reload']);
            Diag.add('ao-reload');
          }
        } catch (e) {
          Diag.add('ao-reload failed $e');
        }
      }
    });
  }

  /// 实测用（见 desktop/bench.dart）
  NativePlayer? get core => _mk?.platform as NativePlayer?;

  /// 播放内核的一个属性（实测用，当场等回音，平时别用——见 desktop/mpv_ask.dart）；拿不到是空串
  Future<String> prop(String k) async {
    final np = _mk?.platform;
    if (np is! NativePlayer) return '';
    try {
      return await np.getProperty(k);
    } catch (_) {
      return '';
    }
  }

  Player? get _mk {
    final c = ctl;
    // ignore: invalid_use_of_visible_for_testing_member
    return c == null ? null : MediaKitVideoPlayer.playerOf(c.playerId);
  }

  void _watchTracks() {
    for (final x in _trackSubs) {
      x.cancel();
    }
    _trackSubs.clear();
    final p = _mk;
    if (p == null) return;
    void take(Tracks t) {
      // 内核到头时会报一份空的（连画面那一路都没有）：不是这部片没有音轨、字幕了，别把菜单清空——
      // 播完停在最后一帧时还能拖回去接着看，菜单得在
      if (t.video.every((a) => a.id == 'auto' || a.id == 'no') && t.audio.every((a) => a.id == 'auto' || a.id == 'no')) return;
      audioTracks = [for (final a in t.audio) if (a.id != 'auto' && a.id != 'no') a];
      subTracks = [for (final a in t.subtitle) if (a.id != 'auto' && a.id != 'no') a];
      _syncTracks();
    }

    _trackSubs
      ..add(p.stream.tracks.listen(take))
      ..add(p.stream.subtitle.listen((l) {
        if (!_disposed) embSub.value = l.isEmpty ? '' : l.first.trim();
      }));
    take(p.state.tracks);
  }

  /// 读回内核实际选中的；断线重开播放器后把用户选过的重新选上
  Future<void> _syncTracks() async {
    final np = _mk?.platform;
    if (np is! NativePlayer) return;
    try {
      if (_wantAid != null && audioTracks.any((t) => t.id == _wantAid)) await tell(np, 'aid', _wantAid!);
      if (_wantSid != null && (_wantSid == 'no' || subTracks.any((t) => t.id == _wantSid))) await tell(np, 'sid', _wantSid!);
      final a = await ask(np, 'aid'), b = await ask(np, 'sid');
      if (_disposed) return;
      aid = a;
      sid = b;
      // 图片类字幕（蓝光 PGS、DVD）没有文字可取，交给内核画；文字类的内核不画，免得和界面画的重了
      final cur = subTracks.where((t) => t.id == sid).firstOrNull;
      await tell(np, 'sub-visibility', cur != null && isBitmapSub(cur) ? 'yes' : 'no');
    } catch (_) {}
    if (!_disposed) notifyListeners();
  }

  /// 菜单要不要露出来：有得选，或者是本机文件（可以加载外挂字幕）
  bool get showTracks => hasTrackChoice || film.local;

  /// 加载一个外挂字幕文件并选中它
  Future<bool> addSubFile(String path) async {
    final np = _mk?.platform;
    if (np is! NativePlayer) return false;
    try {
      await np.command(['sub-add', path, 'select']);
      _wantSid = await ask(np, 'sid');
      preferEmb = true;
      await _syncTracks();
      return subTracks.any((t) => t.id == sid);
    } catch (_) {
      return false;
    }
  }

  Future<void> setAudioTrack(String id) {
    _wantAid = id;
    return _syncTracks();
  }

  /// id 传 no 是关掉
  Future<void> setSubTrack(String id) {
    _wantSid = id;
    preferEmb = id != 'no';
    if (id == 'no') embSub.value = '';
    return _syncTracks();
  }

  /* ── A-B 循环：放到 B 点就跳回 A 点 ── */
  double? loopA, loopB;
  DateTime _loopJumpAt = DateTime(0);
  bool _loopPending = false;

  /// 「AB 循环」按钮上的字：再按一下会发生什么
  String get loopLabel => loopA == null ? L.abLoop : loopB == null ? L.abSetB : L.abClear;

  /// 按一下设 A，再按设 B（开始循环），第三下取消。返回给界面的提示
  String cycleLoop() {
    String msg;
    if (loopA == null) {
      loopA = position;
      msg = L.abAToast(fmtSec(loopA!));
    } else if (loopB == null) {
      var a = loopA!, b = position;
      if (b < a) (a, b) = (b, a);
      if (b - a < 1) {
        msg = L.abTooShort;
      } else {
        loopA = a;
        loopB = b;
        msg = L.abOnToast(fmtSec(a), fmtSec(b));
        seekTo(a, exact: true);
      }
    } else {
      loopA = loopB = null;
      msg = L.abOffToast;
    }
    notifyListeners();
    return msg;
  }

  double _stepTo = 0;
  DateTime _stepAt = DateTime(0);

  /// 快进 / 快退 d 秒（方向键、双击）。返回跳到的位置。
  /// 两个坑都实测到了：一是「当前位置」更新得慢，连着按的时候每次都从同一个旧位置算，等于原地踏步——
  /// 所以连着按（1.2 秒内）从上一次的目标接着算；二是不要求精确时内核落在目标之前的关键帧上，
  /// 关键帧隔得远的片子（十来秒一个）前进 5 秒会落回原处甚至更靠前，看起来就是在同一段来回跳——
  /// 所以单次按下用精确跳转；按住不放连发的那些只求快，目标一直在往前累加，不会倒回去
  double stepBy(double d, {bool repeat = false}) {
    final now = DateTime.now(), dur = duration;
    final base = now.difference(_stepAt) < const Duration(milliseconds: 1200) ? _stepTo : position;
    _stepTo = (base + d).clamp(0.0, dur > 1 ? dur - 1 : double.infinity).toDouble();
    _stepAt = now;
    seekTo(_stepTo, exact: !repeat);
    return _stepTo;
  }

  Future<void> seekTo(double s, {bool exact = false}) async {
    if (_active) Native.pipBreak();
    final c = ctl;
    if (c == null || !ready) return;
    final d = duration;
    final t = s.clamp(0.0, d > 0 ? d : s).toDouble();
    _lastSeek = t;
    _cutFrom = null;
    final replay = ended && t < d - 1;
    if (replay) {
      ended = false;
      _leaveEnd();
    }
    exactSeekNext = exact;
    await c.seekTo(Duration(milliseconds: (t * 1000).round()));
    exactSeekNext = false;
    // 播完后拖进度条：从拖到的地方接着放
    if (replay && _active) await c.play();
    notifyListeners();
  }

  void syncVolume() => ctl?.setVolume(Store.i.playVolume);

  @override
  void dispose() {
    _disposed = true;
    _stallTimer?.cancel();
    _retryTimer?.cancel();
    _netTimer?.cancel();
    _waitTimer?.cancel();
    for (final x in _trackSubs) {
      x.cancel();
    }
    embSub.dispose();
    final c = ctl;
    if (c != null && ready && _active) _save(_at, duration);
    c?.removeListener(_onTick);
    c?.dispose();
    super.dispose();
  }
}

/* ───────────── 信息流 ───────────── */

/// 切片的几个时间（毫秒；测试里可调）：下一部停稳多久建播放器（要先问服务端的另算）、相邻两部停稳多久先取数据
class FeedViewTiming {
  static int nextMs = 600, nextAskMs = 2500, warmMs = 250;
}

class FeedController {
  void Function(int id, {bool animate})? _jump;
  void Function(int index, {bool animate})? _jumpIndex;
  /// 跳到这部（在列表里时，取第一次出现的位置）
  void jumpTo(int id, {bool animate = false}) => _jump?.call(id, animate: animate);
  /// 跳到第 index 格
  void jumpToIndex(int index, {bool animate = false}) => _jumpIndex?.call(index, animate: animate);
  /// 桌面版播放器（desktop/player.dart）挂接用
  void attach({required void Function(int id, {bool animate}) jump, required void Function(int index, {bool animate}) jumpIndex}) {
    _jump = jump;
    _jumpIndex = jumpIndex;
  }
}

class FeedView extends StatefulWidget {
  const FeedView({
    super.key,
    required this.api,
    required this.films,
    this.initialIndex = 0,
    required this.active,
    this.controller,
    this.onIndex,
    this.onNeedMore,
    this.onEnded,
    this.startPaused = false,
    this.startTime,
    this.header,
    this.bottomInset = 0,
    this.autoNext = false,
    this.onSearch,
    this.onPick,
    this.onGone,
  });
  final Api api;
  final List<Film> films;
  final int initialIndex;
  /// 这个信息流是否在前台（标签页可见、上面没压着别的页面）
  final bool active;
  final FeedController? controller;
  final void Function(int index, Film film)? onIndex;
  final VoidCallback? onNeedMore;
  /// 播完时先问外面（首页：有待播队列就接着播）；返回 true 表示已处理
  final bool Function(int index)? onEnded;
  /// 第一部：停在续播位置的第一帧、不自动播
  final bool startPaused;
  final double? startTime;
  final Widget Function(BuildContext context, int index)? header;
  final double bottomInset;
  /// 播完自动下一部（从搜索 / 历史等点进来的播放页）
  final bool autoNext;
  final VoidCallback? onSearch;
  /// 详情面板里点了一部推荐：外面把它插到当前这部后面并切过去（就地换片，面板和全屏都不动）
  final void Function(Film film)? onPick;
  /// 正放着的这部从本机删掉了：外面把它从列表里拿走，后面一部接上来
  final void Function(Film film)? onGone;

  /// 桌面上换成桌面版播放器（同样的参数和回调，外面的首页 / 播放页逻辑不用变）
  @override
  State<FeedView> createState() => isDesktop ? DeskFeedState() : _FeedViewState();
}

class _FeedViewState extends State<FeedView> with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late PageController pages = PageController(initialPage: widget.initialIndex);
  int _pagesGen = 0;
  late int index = widget.initialIndex;
  final slots = <int, Slot>{}; // 按片子 id
  Timer? _nextTimer, _warmTimer;
  bool _appVisible = true;
  late int _firstId = widget.films.isNotEmpty ? widget.films[widget.initialIndex].id : -1;

  // 全屏 / 锁定 / 缩放
  bool fullscreen = false, _autoFull = false, locked = false;
  double zoom = 1;
  Offset pan = Offset.zero;
  bool _pinching = false;
  StreamSubscription<String>? _physSub;
  StreamSubscription<void>? _pipSub;
  String _pipKey = '';
  Timer? _hideTimer;
  Timer? _smokeTimer;

  /* ── 边看边挑：详情面板推出来多少（0 收着，1 全出来），画面跟着让。竖着从下面推，横着从右边推 ── */
  late final split = AnimationController(vsync: this, duration: const Duration(milliseconds: 280));
  bool detailsOn = false;
  Size _size = Size.zero;
  EdgeInsets _pad = EdgeInsets.zero;
  bool get _side => _size.width > _size.height;

  /// 面板全出来时占多少：竖屏是高，横屏是宽。竖屏给画面留 16:9（竖着拍的片留四成高），换片时不跳
  double get _panelExtent {
    if (_side) return (_size.width * 0.4).clamp(280.0, 380.0) + _pad.right;
    final ar = slot?.ready == true ? slot!.ctl!.value.aspectRatio : 16 / 9;
    final most = _size.height * 0.42;
    return _size.height - _pad.top - (ar < 1 ? most : math.min(_size.width * 9 / 16, most));
  }

  /// 画面让出来的边
  EdgeInsets get videoInset {
    final t = split.value;
    if (t == 0) return EdgeInsets.zero;
    return _side ? EdgeInsets.only(right: _panelExtent * t) : EdgeInsets.only(top: _pad.top * t, bottom: _panelExtent * t);
  }

  void openDetails() {
    if (current == null || current!.local) return;
    setState(() {
      detailsOn = true;
      zoom = 1;
      pan = Offset.zero;
    });
    split.animateTo(1, curve: Curves.easeOutCubic);
  }

  void closeDetails() {
    setState(() => detailsOn = false);
    split.animateTo(0, curve: Curves.easeOutCubic).whenComplete(() => mounted && !detailsOn ? setState(() {}) : null);
  }

  void _dragDetails(double dy) => split.value -= dy / _panelExtent;
  void _dragDetailsEnd(double v) => v > 500 || (v > -300 && split.value < 0.75) ? closeDetails() : openDetails();

  Widget _panel(Film f) => AnimatedBuilder(
        animation: split,
        child: RepaintBoundary(child: DetailsPanel(
          api: widget.api,
          film: f,
          onPick: (x) => widget.onPick?.call(x),
          onClose: closeDetails,
          onDrag: _side ? null : _dragDetails,
          onDragEnd: _side ? null : _dragDetailsEnd,
          padding: EdgeInsets.only(top: _side ? _pad.top : 0, right: _side ? _pad.right : 0, bottom: _pad.bottom + (fullscreen ? 0 : widget.bottomInset)),
        )),
        builder: (_, child) {
          final off = _panelExtent * (split.value - 1);
          return _side
              ? Positioned(top: 0, bottom: 0, right: off, width: _panelExtent, child: child!)
              : Positioned(left: 0, right: 0, bottom: off, height: _panelExtent, child: child!);
        },
      );

  Film? get current => index < widget.films.length ? widget.films[index] : null;
  Slot? get slot => current == null ? null : slots[current!.id];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller?._jump = _jumpTo;
    widget.controller?._jumpIndex = _jumpToIndex;
    Store.i.addListener(_onStore);
    _physSub = Native.physical.listen(_onPhysical);
    _pipSub = Native.pipToggle.listen((_) {
      final s = slot;
      if (!_live || s == null) return;
      s.ctl?.value.isPlaying == true ? s.pause() : s.play();
    });
    _pipSkipSub = Native.pipSkip.listen((d) {
      final s = slot;
      if (!_live || s == null || !s.ready) return;
      final dur = s.duration;
      s.seekTo((s.position + d).clamp(0.0, dur > 1 ? dur - 1 : double.infinity).toDouble());
      _pipTimeAt = DateTime(0);
    });
    if (Platform.isIOS) _pipTimer = Timer.periodic(const Duration(seconds: 1), (_) => _reportPipTime());
    Native.pipOn.addListener(_onPip);
    MediaProxy.i.generation.addListener(_onProxyRestart);
    // 流畅度实测（手机 / 平板上用 --dart-define=HAZEL_BENCH=<几部片> 开）
    unawaited(runBench(slot: () => slot, next: () => _step(1), prev: () => _step(-1), alive: () => mounted));
    if (swipeProbe) unawaited(autoSwipe(() => slot, () => pages.animateToPage(index + 1, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic), () => mounted));
    // 冒烟测试（iOS 模拟器靠环境变量开；安卓设不了环境变量，等于不开）
    if (smokeWatch) {
      _smokeTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        final s = slot;
        if (s != null && s.ready && s.ctl?.value.isPlaying == true) smokePlaying(s.film, s.position);
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  @override
  void didUpdateWidget(FeedView old) {
    super.didUpdateWidget(old);
    widget.controller?._jump = _jumpTo;
    widget.controller?._jumpIndex = _jumpToIndex;
    // 列表变了（队列插队、片库更新）：按 id 保住当前这部的位置
    final cur = old.films.length > index ? old.films[index].id : null;
    if (cur != null && (index >= widget.films.length || widget.films[index].id != cur)) {
      final ni = widget.films.indexWhere((f) => f.id == cur);
      if (ni >= 0) {
        index = ni;
        final g = _navGen;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          // 同一帧里已经有人要跳到别的片（片库「播放」），别再把它拉回来
          if (g != _navGen) return;
          if (pages.hasClients && pages.page?.round() != ni) pages.jumpToPage(ni);
        });
      } else {
        index = index.clamp(0, math.max(0, widget.films.length - 1));
      }
    }
    if (old.active != widget.active || !identical(old.films, widget.films)) _sync();
  }

  int _navGen = 0;
  void _jumpTo(int id, {bool animate = false}) => _jumpToIndex(widget.films.indexWhere((f) => f.id == id), animate: animate);

  void _jumpToIndex(int i, {bool animate = false}) {
    _navGen++;
    if (i < 0 || i >= widget.films.length) return;
    // 全屏时竖滑的那一列不参与布局，翻页指令不生效：直接换片
    if (fullscreen) return i == index ? slot?.play() : _onPage(i);
    if (!pages.hasClients) return;
    final at = pages.page?.round();
    if (at == i) {
      // 屏幕已经停在这一格（列表刚变过时可能这样）：PageView 不会再报翻页，手动切过去
      if (i != index) {
        _onPage(i);
      } else {
        slot?.play();
      }
      return;
    }
    if (i == index) {
      // 列表变过，index 已经跟着改了，但画面还停在旧位置：把画面挪过去
      pages.jumpToPage(i);
      slot?.play();
      return;
    }
    // 只有相邻一格才做动画：跨很多格的动画会一路触发中间每一页
    animate && at != null && (i - at).abs() == 1 ? pages.animateToPage(i, duration: const Duration(milliseconds: 320), curve: Curves.easeOut) : pages.jumpToPage(i);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    Diag.add('lifecycle ${s.name} live=$_live pip=${Native.pipOn.value} key=$_pipKey');
    _resumed = s == AppLifecycleState.resumed;
    if (_resumed) {
      _hideTimer?.cancel();
      _hideTimer = null;
      _applyVisible();
      return;
    }
    // 正在放片时离开应用，系统会把它缩成小窗（画中画）：「不在前台」的通知比「进了小窗」的早到，
    // 这时候先停一下的话小窗反而起不来（系统只给正在放的开小窗）。等一会儿，小窗没出来再停
    if (_appVisible && _pipKey.startsWith('true/true')) {
      _hideTimer ??= Timer(const Duration(milliseconds: 1500), () {
        _hideTimer = null;
        _applyVisible();
      });
      return;
    }
    _applyVisible();
  }

  bool _resumed = true;
  void _applyVisible() {
    final vis = _resumed || Native.pipOn.value;
    if (vis == _appVisible) return;
    _appVisible = vis;
    _sync();
  }

  // 本机代理重开了（换了端口）：还没放起来的片子手里是旧地址，重新打开
  void _onProxyRestart() {
    Diag.add('proxy restarted, reopening ${slots.values.where((s) => !s.ready && (!s.film.local || s.shared != null)).length}');
    for (final s in slots.values.toList()) {
      if (!s.ready && (!s.film.local || s.shared != null)) s.retry();
    }
  }

  void _onPip() {
    Diag.add('pipOn=${Native.pipOn.value}');
    _hideTimer?.cancel();
    _hideTimer = null;
    _applyVisible();
    _updatePip();
  }

  /// 告诉系统：现在离开应用要不要缩成小窗、小窗什么比例、按钮显示播放还是暂停
  StreamSubscription<double>? _pipSkipSub;
  Timer? _pipTimer;
  DateTime _pipTimeAt = DateTime(0);
  String _pipTimeKey = '';
  // 小窗的进度条：状态变了马上报，平时 5 秒对一次表（两次之间那边自己按速度走）
  void _reportPipTime() {
    final s = slot, c = s?.ctl;
    if (!_live || s == null || c == null || !s.ready) return;
    final rate = c.value.isPlaying && !c.value.isBuffering ? c.value.playbackSpeed : 0.0;
    final key = '${s.film.id}/$rate/${s.duration.round()}';
    final now = DateTime.now();
    if (key == _pipTimeKey && now.difference(_pipTimeAt) < const Duration(seconds: 5)) return;
    _pipTimeKey = key;
    _pipTimeAt = now;
    Native.pipTime(s.position, s.duration, rate);
  }

  void _updatePip() {
    if (!Native.android && !Platform.isIOS) return;
    final s = slot, c = s?.ctl;
    final armed = _live && s != null && c != null && s.ready && s.error == null;
    final playing = armed && c.value.isPlaying;
    final sz = armed ? c.value.size : Size.zero;
    final key = '$armed/$playing/${sz.width.round()}x${sz.height.round()}';
    if (armed) {
      pipSlot.value = s;
    } else if (slots.containsValue(pipSlot.value)) {
      pipSlot.value = null;
    }
    if (key == _pipKey) return;
    _pipKey = key;
    Diag.add('setPip $key');
    Native.setPip(armed: armed, playing: playing, w: sz.width > 0 ? sz.width.round() : 16, h: sz.height > 0 ? sz.height.round() : 9);
  }

  void _onStore() {
    for (final s in slots.values) {
      s.syncVolume();
    }
  }

  bool get _live => widget.active && _appVisible;

  void _onPage(int i) {
    if (i == index) return;
    Diag.add('page $index -> $i ended=${slot?.ended} full=$fullscreen');
    setState(() {
      index = i;
      zoom = 1;
      pan = Offset.zero;
    });
    _setSpeed(1, lock: false);
    widget.onIndex?.call(i, widget.films[i]);
    if (i >= widget.films.length - 3) widget.onNeedMore?.call();
    _sync();
    if (swipeProbe) {
      unawaited(probeSwipe(() => slot, () => mounted));
    } else if (Diag.on) {
      unawaited(swipeDiag(() => slot, () => mounted));
    }
  }

  /// 下一部停稳多久再建播放器；相邻两部停稳多久先把数据取回来（测试里调）
  static int get nextMs => FeedViewTiming.nextMs;
  static int get nextAskMs => FeedViewTiming.nextAskMs;
  static int get warmMs => FeedViewTiming.warmMs;

  /// 保留上一部 + 当前 + 下一部，上下划都是现成的：当前这部马上建；下一部停稳 0.6 秒后建
  /// （要先问服务端才知道地址的还是等 2.5 秒：那一问会叫醒它转码，快速划过的片不去叫）；
  /// 上一部不另建，只是划走时不拆（停着，往回划接着放）。相邻两部的数据停稳 0.25 秒就先取（不建播放器）
  void _sync() {
    if (!mounted) return;
    final cur = current;
    final keep = <int>{if (cur != null) cur.id};
    final next = index + 1 < widget.films.length ? widget.films[index + 1] : null;
    final prev = index > 0 ? widget.films[index - 1] : null;
    if (next != null && slots.containsKey(next.id)) keep.add(next.id);
    if (prev != null && slots.containsKey(prev.id)) keep.add(prev.id);
    final gone = [for (final e in slots.entries) if (!keep.contains(e.key)) e.value];
    slots.removeWhere((k, _) => !keep.contains(k));
    if (cur != null && !slots.containsKey(cur.id)) {
      final first = cur.id == _firstId;
      slots[cur.id] = Slot(widget.api, cur, startPaused: first && widget.startPaused, startTime: first ? widget.startTime : null)
        ..addListener(_onSlot);
      _firstId = -1;
    }
    for (final s in gone) {
      s.removeListener(_onSlot);
      s.setActive(false);
    }
    // 等这一帧画完、界面不再引用它们了再释放
    if (gone.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final s in gone) {
          s.dispose();
        }
      });
    }
    _back(cur);
    for (final e in slots.entries) {
      e.value.setActive(_live && e.key == cur?.id);
    }
    _nextTimer?.cancel();
    if (next != null && !slots.containsKey(next.id)) {
      _nextTimer = Timer(Duration(milliseconds: next.localUri != null || next.playPath != null ? nextMs : nextAskMs), () {
        if (!mounted || current?.id != cur?.id || slots.containsKey(next.id)) return;
        slots[next.id] = Slot(widget.api, next)..addListener(_onSlot);
      });
    }
    _warmTimer?.cancel();
    _warmTimer = Timer(Duration(milliseconds: warmMs), () {
      if (!mounted || current?.id != cur?.id) return;
      for (final f in [next, prev]) {
        if (f == null) continue;
        // 放完自动切走的那部：画面已经离开屏幕，悄悄退回开头，划回来第一帧就在
        slots.containsKey(f.id) ? slots[f.id]!.rewindIfEnded() : Slot.warm(widget.api, f);
      }
    });
    _updatePip();
    setState(() {});
  }

  /// 换到了另一部：它要是以前放完过的，从头放（切走后还没来得及退回开头就划回来的，靠这里）
  int? _shownId;
  void _back(Film? cur) {
    if (cur?.id == _shownId) return;
    _shownId = cur?.id;
    if (cur != null) slots[cur.id]?.rewindIfEnded();
  }

  bool _endHandled = false;
  void _onSlot() {
    _updatePip();
    final s = slot;
    if (s == null) return;
    if (_pendingLand && s.ready && _live && mounted && !fullscreen) {
      _pendingLand = false;
      _enterFull(auto: true);
    }
    if (s.ended && !_endHandled) {
      _endHandled = true;
      _handleEnd();
    } else if (!s.ended) {
      _endHandled = false;
    }
  }

  /// 全屏时的「上一部 / 下一部」（按钮和上下滑都走这里）
  bool _canStep(int d) => index + d >= 0 && index + d < widget.films.length;
  void _step(int d) {
    if (!_canStep(d)) return;
    // 全屏时竖滑的那一列不参与布局，翻页指令不生效：直接换片，退出全屏时再把那一列挪到位
    fullscreen ? _onPage(index + d) : pages.jumpToPage(index + d);
  }

  void _handleEnd() {
    if (widget.onEnded?.call(index) == true) return;
    if (widget.autoNext && index + 1 < widget.films.length) {
      fullscreen ? _step(1) : pages.animateToPage(index + 1, duration: const Duration(milliseconds: 320), curve: Curves.easeOut);
      return;
    }
    toast(L.endedMobile);
  }

  /* ── 倍速：长按 2 倍（左 1.5 / 右 3），下滑锁定 ── */
  double speed = 1;
  bool speedLocked = false;
  /// 正按着调倍速：页面自己的顶栏（返回、标题、服务器按钮）先让开
  bool _holding = false;
  void _setHolding(bool v) {
    if (_holding != v && mounted) setState(() => _holding = v);
  }
  void _setSpeed(double s, {required bool lock}) {
    speed = s;
    speedLocked = lock;
    slot?.ctl?.setPlaybackSpeed(s);
    if (mounted) setState(() {});
  }

  /* ── 全屏：横过手机自动进入，竖回来退出；按钮进入的要按退出 ── */
  bool _pendingLand = false;
  void _onPhysical(String o) {
    Diag.add('physical $o live=$_live fullscreen=$fullscreen ready=${slot?.ready}');
    // 横过来的时候片子还没准备好：记着，等它好了再进全屏（不然会一直停在竖屏界面上）
    // 平板常年横着架：只有放着的时候转过来才进全屏，一打开就是横的不算
    _pendingLand = !Native.tablet && o == 'landscape' && !fullscreen && slot?.ready != true;
    if (!_live || !mounted) return;
    if (o == 'landscape' && !fullscreen && slot?.ready == true) {
      _enterFull(auto: true);
    } else if (o == 'portrait' && fullscreen && _autoFull && !locked) {
      _exitFull();
    }
  }

  void _enterFull({bool auto = false}) {
    Diag.add('enterFull auto=$auto');
    setState(() {
      fullscreen = true;
      _autoFull = auto;
      zoom = 1;
      pan = Offset.zero;
    });
    fullscreenOn.value = true;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    Native.orientation('landscape');
  }

  void _exitFull() {
    // 全屏里换过片，藏着的那一列还停在原来那一格，隐藏状态下再叫它跳也不可靠（跳不到位就是黑屏）：
    // 直接换一列新的，从当前这部开始
    final old = pages;
    setState(() {
      fullscreen = false;
      pages = PageController(initialPage: index);
      _pagesGen++;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    fullscreenOn.value = false;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    Native.orientation('portrait');
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    Store.i.removeListener(_onStore);
    _physSub?.cancel();
    _pipSub?.cancel();
    _hideTimer?.cancel();
    Native.pipOn.removeListener(_onPip);
    _pipSkipSub?.cancel();
    _pipTimer?.cancel();
    MediaProxy.i.generation.removeListener(_onProxyRestart);
    if (slots.containsValue(pipSlot.value)) pipSlot.value = null;
    if (_pipKey.startsWith('true')) Native.setPip(armed: false, playing: false);
    _smokeTimer?.cancel();
    _nextTimer?.cancel();
    _warmTimer?.cancel();
    if (fullscreen) {
      fullscreenOn.value = false;
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      Native.orientation('portrait');
    }
    for (final s in slots.values) {
      s.removeListener(_onSlot);
      s.dispose();
    }
    pages.dispose();
    split.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final films = widget.films;
    final scrollLocked = locked || zoom > 1.01 || _pinching || fullscreen || detailsOn;
    return LayoutBuilder(builder: (context, box) {
    _size = box.biggest;
    _pad = MediaQuery.paddingOf(context);
    return PopScope(
      // 不在屏幕上（切到别的标签或上面盖了页面）时不拦返回键
      canPop: !widget.active || (!fullscreen && !locked && !detailsOn),
      onPopInvokedWithResult: (did, _) {
        if (did || !widget.active) return;
        // 锁定时返回键什么都不做（全屏里也一样），免得锁着退回竖屏还滑不动
        if (locked) {
          toast(L.lockedToast);
          backConsumedAt = DateTime.now();
        } else if (detailsOn) {
          closeDetails();
          backConsumedAt = DateTime.now();
        } else if (fullscreen) {
          _exitFull();
          backConsumedAt = DateTime.now();
        }
      },
      // 播放页一直是深色：状态栏的字用浅色，和外面选的昼夜无关
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: ColoredBox(
        color: fullscreen ? Colors.black : Brand.night,
        child: Stack(fit: StackFit.expand, children: [
          Offstage(
            offstage: fullscreen,
            child: PageView.builder(
              key: ValueKey(_pagesGen),
              controller: pages,
              scrollDirection: Axis.vertical,
              physics: scrollLocked ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
              itemCount: films.length,
              onPageChanged: _onPage,
              itemBuilder: (_, i) {
                final f = films[i];
                final on = i == index;
                return _Page(
                  key: ValueKey(f.id),
                  film: f,
                  slot: slots[f.id],
                  active: on,
                  zoom: on ? zoom : 1,
                  pan: on ? pan : Offset.zero,
                  feed: this,
                  overlay: on ? _overlay(f) : _Caption(film: f, bottom: widget.bottomInset),
                );
              },
            ),
          ),
          if (fullscreen && slot != null) _fullscreen(current!, slot!),
          if (!fullscreen && !_holding && widget.header != null)
            _FadeOut(split, child: Stack(fit: StackFit.expand, children: [widget.header!(context, index)])),
          if (current != null && !current!.local && (detailsOn || split.value > 0)) _panel(current!),
        ]),
        ),
      ),
    );
    });
  }

  /* ── 当前这一屏上面的一层：手势、按钮、进度条、字幕 ── */
  Widget _overlay(Film f) {
    final s = slots[f.id];
    if (s == null) return _Caption(film: f, bottom: widget.bottomInset);
    return _Overlay(
      key: ValueKey('ov${f.id}'),
      api: widget.api,
      film: f,
      slot: s,
      state: this,
      fullscreen: false,
    );
  }

  Widget _fullscreen(Film f, Slot s) => Positioned.fill(
        child: Stack(fit: StackFit.expand, children: [
          _Video(slot: s, zoom: zoom, pan: pan, fit: BoxFit.contain, feed: this),
          _Overlay(key: ValueKey('fs${f.id}'), api: widget.api, film: f, slot: s, state: this, fullscreen: true),
        ]),
      );

  void _setZoom(double z, Offset p) => setState(() {
        zoom = z;
        pan = p;
      });
}

/// 一屏：封面垫底，播放器就绪后盖上视频
class _Page extends StatelessWidget {
  const _Page({super.key, required this.film, required this.slot, required this.active, required this.zoom, required this.pan, required this.feed, required this.overlay});
  final _FeedViewState feed;
  final Film film;
  final Slot? slot;
  final bool active;
  final double zoom;
  final Offset pan;
  final Widget overlay;

  @override
  Widget build(BuildContext context) {
    final s = slot;
    final amb = _Ambient(film.cover);
    return Stack(fit: StackFit.expand, children: [
      amb,
      _Yield(feed, child: Center(child: AspectRatio(aspectRatio: 16 / 9, child: Cover(film.cover, width: 420, fit: BoxFit.contain)))),
      if (s != null) _Video(slot: s, zoom: zoom, pan: pan, fit: BoxFit.contain, feed: feed, backdrop: amb),
      overlay,
    ]);
  }
}

/// 给详情面板让地方：跟着它推出来的多少往里收
class _Yield extends StatelessWidget {
  const _Yield(this.feed, {required this.child});
  final _FeedViewState feed;
  final Widget child;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: feed.split, child: child, builder: (_, c) => Padding(padding: feed.videoInset, child: c));
}

/// 面板一推出来就淡掉、点不到的那些（竖屏的标题、按钮、顶栏）
class _FadeOut extends StatelessWidget {
  const _FadeOut(this.by, {required this.child});
  final Animation<double> by;
  final Widget child;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: by,
        child: child,
        builder: (_, c) => IgnorePointer(ignoring: by.value > 0, child: Opacity(opacity: (1 - by.value * 3).clamp(0.0, 1.0), child: c)),
      );
}

class _Video extends StatelessWidget {
  const _Video({required this.slot, required this.zoom, required this.pan, required this.fit, this.feed, this.backdrop});
  /// 画中画没有面板，不给
  final _FeedViewState? feed;
  /// 画面没占到的地方垫什么：竖屏播放页是环境光，全屏 / 画中画是纯黑
  final Widget? backdrop;
  final Slot slot;
  final double zoom;
  final Offset pan;
  final BoxFit fit;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: slot,
        builder: (_, _) {
          final c = slot.ctl;
          if (!slot.ready || c == null) return const SizedBox();
          Widget v = Center(child: AspectRatio(aspectRatio: c.value.aspectRatio, child: VideoPlayer(c)));
          if (zoom != 1 || pan != Offset.zero) {
            v = Transform(transform: Matrix4.identity()..translateByDouble(pan.dx, pan.dy, 0, 1)..scaleByDouble(zoom, zoom, 1, 1), alignment: Alignment.center, child: v);
          }
          return Stack(fit: StackFit.expand, children: [backdrop ?? const ColoredBox(color: Colors.black), feed == null ? ClipRect(child: v) : _Yield(feed!, child: ClipRect(child: v))]);
        },
      );
}

/// 竖屏播放页的底：「夜」色，上面淡淡一层封面的颜色（环境光）。
/// 封面按 24 像素宽解码再放大，自然就是糊的——不用实时模糊，不占播放时的绘制时间。
class _Ambient extends StatelessWidget {
  const _Ambient(this.cover);
  final String cover;
  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        const ColoredBox(color: Brand.night),
        if (cover.isNotEmpty)
          Opacity(
            opacity: 0.4,
            child: Image.network(cover, fit: BoxFit.cover, cacheWidth: 24, filterQuality: FilterQuality.high, gaplessPlayback: true, excludeFromSemantics: true, errorBuilder: (_, _, _) => const SizedBox()),
          ),
        // 下半截收回到「夜」色，标题和按钮压在上面看得清
        const DecoratedBox(
          decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment(0, 0.1), end: Alignment(0, 0.75), colors: [Color(0x0016110D), Brand.night])),
        ),
      ]);
}

/// 非当前屏：只有标题
class _Caption extends StatelessWidget {
  const _Caption({required this.film, required this.bottom});
  final Film film;
  final double bottom;
  @override
  Widget build(BuildContext context) => Positioned(
        left: 16,
        right: 80,
        bottom: bottom + MediaQuery.paddingOf(context).bottom + 44,
        child: Text(film.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: _titleStyle),
      );
}

const _titleStyle = TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600, height: 1.3, shadows: [Shadow(blurRadius: 6)]);
const _shadowIcon = [Shadow(blurRadius: 8)];

class _Overlay extends StatefulWidget {
  const _Overlay({super.key, required this.api, required this.film, required this.slot, required this.state, required this.fullscreen});
  final Api api;
  final Film film;
  final Slot slot;
  final _FeedViewState state;
  final bool fullscreen;
  @override
  State<_Overlay> createState() => _OverlayState();
}

class _OverlayState extends State<_Overlay> {
  /// 双击（及连点）一次跳 10 秒；左右滑按滑的距离算，见 swipeSeconds
  static const seekStep = 10.0;
  Subs? subs;
  String? flash;
  Timer? flashTimer;
  double? dragFrac;
  bool controlsShown = true; // 全屏时：单击显示 / 隐藏
  Timer? hideTimer;

  // 点击：自己判断单击 / 连击（双击后 650ms 内同侧再点继续 ±10 秒），单击不用等双击超时以外的时间
  DateTime _lastTap = DateTime(0);
  Timer? _pendingTap;
  bool _seekMode = false;

  // 横滑：按住往左右拖，拖得越远跳得越多（和 VLC 一样松手才真的跳），拖的时候屏幕上显示会跳到哪
  double _hdx = 0;
  bool get _canSwipeSeek => s.ready && feed.zoom <= 1.01 && !feed._pinching;

  /// 滑过屏幕宽度的 frac（带正负）→ 跳多少秒：轻轻一划约 5 秒，四分之一屏约 30 秒，半屏约 2 分钟，整屏 10 分钟
  static double swipeSeconds(double frac) {
    final f = frac.abs().clamp(0.0, 1.0);
    if (f < 0.022) return 0; // 手抖
    return frac.sign * (90 * f + 510 * f * f * f);
  }

  /// 这次横滑会跳到的位置（秒）；没滑够返回 null
  double? _swipeTarget() {
    final w = context.size?.width ?? 0;
    if (w <= 0) return null;
    final d = swipeSeconds(_hdx / w);
    if (d == 0) return null;
    final dur = s.duration;
    return (s.position + d).clamp(0.0, dur > 0 ? dur : double.infinity).toDouble();
  }

  static String _hms(double sec) {
    final t = sec.round(), h = t ~/ 3600, m = (t % 3600) ~/ 60, x = t % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(x)}' : '${two(m)}:${two(x)}';
  }

  void _swipeUpdate() {
    final t = _canSwipeSeek ? _swipeTarget() : null;
    flashTimer?.cancel();
    if (t == null) return setState(() => flash = null);
    final d = (t - s.position).round();
    setState(() => flash = '${d < 0 ? '−' : '+'}${_hms(d.abs().toDouble())}  →  ${_hms(t)}');
  }

  void _swipeEnd({bool cancel = false}) {
    final t = !cancel && _canSwipeSeek ? _swipeTarget() : null;
    _hdx = 0;
    if (t == null) return setState(() => flash = null);
    s.seekTo(t);
    flashTimer?.cancel();
    flashTimer = Timer(const Duration(milliseconds: 700), () => mounted ? setState(() => flash = null) : null);
  }
  // 长按
  bool _longPress = false, _lockArmed = false;
  double _lpStartY = 0, _lpStartX = 0, _vdy = 0;
  double _lpSpeed = 2;
  bool _lpWasLocked = false;
  int _lpFrom = 1, _lpStep = 0;
  // 双指缩放
  final _pointers = <int, Offset>{};
  double _pinchStartDist = 0, _pinchStartZoom = 1;
  Offset _panStart = Offset.zero, _panFinger = Offset.zero;

  Slot get s => widget.slot;
  _FeedViewState get feed => widget.state;

  @override
  void initState() {
    super.initState();
    if (!widget.film.local) subs = Subs(widget.api, widget.film.id, s.ep, onToast: toast);
    if (!widget.film.local) Share.ask(widget.api, () { if (mounted) setState(() {}); });
    if (widget.fullscreen) _autoHide();
  }

  @override
  void dispose() {
    flashTimer?.cancel();
    hideTimer?.cancel();
    _pendingTap?.cancel();
    subs?.dispose();
    super.dispose();
  }

  void show(String text) {
    flashTimer?.cancel();
    setState(() => flash = text);
    flashTimer = Timer(const Duration(milliseconds: 700), () => mounted ? setState(() => flash = null) : null);
  }

  void _autoHide() {
    hideTimer?.cancel();
    hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && s.ctl?.value.isPlaying == true) setState(() => controlsShown = false);
    });
  }

  void seekBy(double d) {
    if (!s.ready) return;
    s.stepBy(d);
    show(d < 0 ? '« ${d.abs().toInt()}s' : '${d.toInt()}s »');
  }

  void _single() {
    if (!s.ready) return;
    if (widget.fullscreen) {
      if (s.ctl?.value.isPlaying != true) {
        s.play();
      } else {
        setState(() => controlsShown = !controlsShown);
      }
      if (controlsShown) _autoHide();
      return;
    }
    if (s.ended || s.ctl?.value.isPlaying != true) {
      s.play();
    } else {
      s.pause();
    }
  }

  void _onTapUp(TapUpDetails d) {
    final now = DateTime.now();
    final w = (context.size?.width ?? 400) - feed.videoInset.horizontal;
    final dir = d.localPosition.dx > w / 2 ? seekStep : -seekStep;
    final since = now.difference(_lastTap).inMilliseconds;
    _lastTap = now;
    if (_seekMode && since < 650) {
      seekBy(dir);
      return;
    }
    if (_pendingTap != null && since < 300) {
      _pendingTap!.cancel();
      _pendingTap = null;
      _seekMode = true;
      seekBy(dir);
      return;
    }
    _seekMode = false;
    _pendingTap = Timer(const Duration(milliseconds: 300), () {
      _pendingTap = null;
      _single();
    });
  }

  /// 按住倍速：按住 2 倍，往左拖 1.5 倍、往右拖 3 倍；不松手往下拖再松开 = 锁定这个倍速。
  /// 已经锁定时再按住：倍速不变，往下拖再松开 = 解除锁定
  void _onLongStart(LongPressStartDetails d) {
    if (!s.ready || s.ctl?.value.isPlaying != true) return;
    _longPress = true;
    _lockArmed = false;
    _lpStartY = d.globalPosition.dy;
    _lpStartX = d.globalPosition.dx;
    _lpWasLocked = feed.speedLocked;
    _lpSpeed = _lpWasLocked ? feed.speed : 2;
    // 从哪一格出发：没锁定是中间的 2 倍；锁定着就从锁定的那一格（不在三格里的倍速当作中间）
    _lpFrom = _holdSpeeds.indexOf(_lpSpeed);
    if (_lpFrom < 0) _lpFrom = 1;
    _lpStep = 0;
    Native.vibrate(15);
    if (!_lpWasLocked) feed._setSpeed(2, lock: false);
    feed._setHolding(true);
    setState(() {});
  }

  void _onLongMove(LongPressMoveUpdateDetails d) {
    if (!_longPress) return;
    // 每拖 64 换一格；换回去要多拖回 20，手抖不会来回跳
    final dx = d.globalPosition.dx - _lpStartX;
    var step = _lpStep;
    while (dx > step * 64 + 52) {
      step++;
    }
    while (dx < step * 64 - 52) {
      step--;
    }
    step = step.clamp(-_lpFrom, _holdSpeeds.length - 1 - _lpFrom);
    if (step != _lpStep) {
      _lpStep = step;
      _lpSpeed = _holdSpeeds[_lpFrom + step];
      Native.vibrate(10);
      feed._setSpeed(_lpSpeed, lock: _lpWasLocked);
      setState(() {});
    }
    final armed = d.globalPosition.dy - _lpStartY > 64;
    if (armed != _lockArmed) {
      setState(() => _lockArmed = armed);
      if (armed) Native.vibrate(10);
    }
  }

  void _onLongEnd() {
    if (!_longPress) return;
    _longPress = false;
    feed._setHolding(false);
    if (_lpWasLocked) {
      // 锁定着：换了倍速就按新的继续锁；往下拖过才解除
      if (_lockArmed) {
        feed._setSpeed(1, lock: false);
        toast(L.speedUnlockedToast);
      }
    } else if (_lockArmed) {
      feed._setSpeed(_lpSpeed, lock: true);
      toast(L.speedLockedToast(_speedText(_lpSpeed)));
    } else {
      feed._setSpeed(1, lock: false);
    }
    setState(() => _lockArmed = false);
  }

  static const _holdSpeeds = [1.5, 2.0, 3.0];
  static String _speedText(double v) => v == v.roundToDouble() ? '${v.round()}' : '$v';

  /// 按住倍速时的界面：上面一排三个倍速（左 1.5 · 中 2 · 右 3，手指往哪边拖哪个亮），
  /// 下面一个锁的落点（往下拖到亮起再松手 = 锁定；已锁定时是解除）
  List<Widget> _holdOverlay(EdgeInsets pad, double bottom, bool fs) {
    final accent = Theme.of(context).colorScheme.primary;
    Widget pill(double v) {
      final on = v == _lpSpeed;
      return Expanded(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          margin: const EdgeInsets.symmetric(horizontal: 3),
          padding: const EdgeInsets.symmetric(vertical: 7),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: on ? accent.withValues(alpha: 0.62) : Colors.black.withValues(alpha: 0.22),
            borderRadius: BorderRadius.circular(Brand.r2),
            border: Border.all(color: on ? accent.withValues(alpha: 0.8) : Colors.white24),
          ),
          child: Text('${_speedText(v)}x',
              style: TextStyle(color: on ? Colors.white : Colors.white70, fontSize: on ? 16 : 14, fontWeight: on ? FontWeight.w700 : FontWeight.w500, shadows: _shadowIcon)),
        ),
      );
    }

    final unlock = _lpWasLocked;
    final icon = unlock ? (_lockArmed ? Icons.lock_open_rounded : Icons.lock_rounded) : (_lockArmed ? Icons.lock_rounded : Icons.lock_open_rounded);
    final label = unlock
        ? (_lockArmed ? L.releaseToUnlock : L.swipeDownUnlock)
        : (_lockArmed ? L.releaseToLock(_speedText(_lpSpeed)) : L.swipeDownLock);
    final w = MediaQuery.sizeOf(context).width;
    final domeW = math.min(w * 0.44, 260.0), domeH = fs ? 64.0 : 72.0;
    return [
      Positioned(
        top: pad.top + 10,
        left: math.max(w * 0.16, pad.left + 16),
        right: math.max(w * 0.16, pad.right + 16),
        child: IgnorePointer(child: Row(children: [pill(1.5), pill(2), pill(3)])),
      ),
      // 贴着底边的半圆：往下拖就是朝它去
      Positioned(
        left: 0,
        right: 0,
        // 全屏时底栏不在，直接贴屏幕底边
        bottom: fs ? 0 : feed.widget.bottomInset,
        child: IgnorePointer(
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: domeW,
              height: domeH + (fs ? 0 : pad.bottom),
              padding: EdgeInsets.only(top: 12, bottom: fs ? 0 : pad.bottom),
              decoration: BoxDecoration(
                color: _lockArmed ? accent.withValues(alpha: 0.62) : Colors.black.withValues(alpha: 0.22),
                borderRadius: BorderRadius.vertical(top: Radius.elliptical(domeW / 2, domeH)),
                border: Border.all(color: _lockArmed ? accent.withValues(alpha: 0.8) : Colors.white24),
              ),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(icon, size: 22, color: Colors.white, shadows: _shadowIcon),
                const SizedBox(height: 3),
                Text(label, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600, shadows: _shadowIcon)),
              ]),
            ),
          ),
        ),
      ),
    ];
  }

  /* ── 双指缩放（不进手势竞技场：用原始触点自己算，免得抢走上下划） ── */
  void _down(PointerDownEvent e) {
    _pointers[e.pointer] = e.localPosition;
    if (_pointers.length == 2) {
      final p = _pointers.values.toList();
      _pinchStartDist = (p[0] - p[1]).distance;
      _pinchStartZoom = feed.zoom;
      _panStart = feed.pan;
      _panFinger = (p[0] + p[1]) / 2;
      feed.setState(() => feed._pinching = true);
    } else if (_pointers.length == 1 && feed.zoom > 1.01) {
      _panStart = feed.pan;
      _panFinger = e.localPosition;
    }
  }

  void _move(PointerMoveEvent e) {
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.localPosition;
    if (_pointers.length >= 2 && _pinchStartDist > 0) {
      final p = _pointers.values.toList();
      final z = (_pinchStartZoom * (p[0] - p[1]).distance / _pinchStartDist).clamp(1.0, 4.0);
      final mid = (p[0] + p[1]) / 2;
      feed._setZoom(z, _panStart + (mid - _panFinger));
    } else if (_pointers.length == 1 && feed.zoom > 1.01 && !_longPress) {
      feed._setZoom(feed.zoom, _panStart + (e.localPosition - _panFinger));
    }
  }

  void _up(PointerEvent e) {
    _pointers.remove(e.pointer);
    if (_pointers.length < 2 && feed._pinching) {
      feed.setState(() => feed._pinching = false);
      if (feed.zoom < 1.05) feed._setZoom(1, Offset.zero);
      if (_pointers.length == 1) {
        _panStart = feed.pan;
        _panFinger = _pointers.values.first;
      }
    }
  }

  Map<Type, GestureRecognizerFactory> get _gestures => {
        TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
          TapGestureRecognizer.new,
          (r) => r.onTapUp = _onTapUp,
        ),
        LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
          () => LongPressGestureRecognizer(duration: const Duration(milliseconds: 380)),
          (r) => r
            ..onLongPressStart = _onLongStart
            ..onLongPressMoveUpdate = _onLongMove
            ..onLongPressEnd = ((_) => _onLongEnd())
            ..onLongPressCancel = _onLongEnd,
        ),
        HorizontalDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<HorizontalDragGestureRecognizer>(
          HorizontalDragGestureRecognizer.new,
          (r) => r
            ..onStart = ((_) {
              _hdx = 0;
            })
            ..onUpdate = ((d) {
              _hdx += d.delta.dx;
              _swipeUpdate();
            })
            // 往右拖快进、往左拖快退；放大时单指是拖动画面，不快进
            ..onEnd = ((_) => _swipeEnd())
            ..onCancel = (() => _swipeEnd(cancel: true)),
        ),
        // 竖屏、详情开着：画面上往下划也能把它收回去
        if (!widget.fullscreen && feed.detailsOn && !feed._side)
          VerticalDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<VerticalDragGestureRecognizer>(
            VerticalDragGestureRecognizer.new,
            (r) => r
              ..onUpdate = ((d) => feed._dragDetails(d.delta.dy))
              ..onEnd = ((d) => feed._dragDetailsEnd(d.primaryVelocity ?? 0)),
          ),
        // 全屏（横屏）时也能上下滑换片：竖屏那一列此时不在屏幕上，这里自己认手势
        if (widget.fullscreen)
          VerticalDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<VerticalDragGestureRecognizer>(
            VerticalDragGestureRecognizer.new,
            (r) => r
              ..onStart = ((_) {
                _vdy = 0;
              })
              ..onUpdate = ((d) {
                _vdy += d.delta.dy;
              })
              ..onEnd = ((d) {
                if (feed.locked || feed.zoom > 1.01) return;
                final v = d.primaryVelocity ?? 0;
                final up = _vdy < -70 || (v < -600 && _vdy < -20), down = _vdy > 70 || (v > 600 && _vdy > 20);
                if (up) feed._step(1);
                if (down) feed._step(-1);
              }),
          ),
      };

  @override
  Widget build(BuildContext context) {
    final fs = widget.fullscreen;
    final screen = MediaQuery.paddingOf(context);
    final below = fs ? screen.bottom + 8 : feed.widget.bottomInset + screen.bottom + 8;
    return ListenableBuilder(
      listenable: Listenable.merge([s, Store.i, ?subs, feed.split]),
      builder: (context, _) {
        final playing = s.ctl?.value.isPlaying == true;
        final show = !fs || controlsShown || !playing;
        // 详情面板推出来了：画面上的东西都跟着画面走（t = 推出来多少），竖屏那一排按钮和标题淡掉
        final t = feed.split.value, side = feed._side, split = t > 0;
        final pad = side ? screen.copyWith(right: screen.right * (1 - t)) : screen.copyWith(top: screen.top * (1 - t), bottom: screen.bottom * (1 - t));
        final bottom = side ? below : below * (1 - t);
        final subBottom = fs ? null : side ? bottom + 196 * (1 - t) : (below + 196) * (1 - t) + (playing ? 10 : 44) * t;
        return Stack(fit: StackFit.expand, children: [
          Padding(padding: feed.videoInset, child: Stack(fit: StackFit.expand, children: [
          // 手势层
          Listener(
            onPointerDown: _down,
            onPointerMove: _move,
            onPointerUp: _up,
            onPointerCancel: _up,
            behavior: HitTestBehavior.translucent,
            child: RawGestureDetector(behavior: HitTestBehavior.opaque, gestures: _gestures),
          ),
          // 状态：加载中 / 出错 / 暂停
          if (s.error != null)
            Center(child: _ErrorCard(msg: s.error!, onRetry: s.retry))
          else if (!s.ready)
            const Center(child: CircularProgressIndicator())
          else if (s.netWait)
            const IgnorePointer(child: Center(child: NetWaitHint()))
          else if (!playing && !_longPress && flash == null)
            IgnorePointer(child: Center(child: Icon(s.ended ? Icons.replay_rounded : Icons.play_arrow_rounded, size: 72, color: Colors.white.withValues(alpha: 0.75), shadows: _shadowIcon))),
          // 字幕
          if (subs?.ready == true && !(s.subTracks.isNotEmpty && (s.preferEmb || Store.i.subMode == SubMode.off)))
            Positioned(
              left: 0,
              right: 0,
              bottom: fs ? math.max(MediaQuery.sizeOf(context).height * 0.12, show ? 96.0 : 24.0) : subBottom!,
              child: _SubtitleLine(slot: s, subs: subs!, big: fs),
            )
          else if (s.subTracks.isNotEmpty)
            Positioned(
              left: 0,
              right: 0,
              bottom: fs ? math.max(MediaQuery.sizeOf(context).height * 0.12, show ? 96.0 : 24.0) : subBottom!,
              child: EmbeddedSubLine(slot: s, big: fs),
            ),
          if (flash != null) IgnorePointer(child: Center(child: _bubble(flash!, 20))),
          if (_longPress) ..._holdOverlay(pad, bottom, fs || split),
          if (feed.speed != 1 && !_longPress)
            Positioned(
              top: pad.top + (fs ? 64 : split ? 10 : 58),
              left: 0,
              right: 0,
              child: Center(
                child: GestureDetector(
                  onTap: () => feed._setSpeed(1, lock: false),
                  child: _bubble(feed.speedLocked ? L.speedLockedAt('${feed.speed}') : L.speedAt('${feed.speed}'), 13),
                ),
              ),
            ),
          if (fs && show && !_longPress) ..._fullscreenChrome(pad),
          // 边看边挑时点一下画面 = 暂停，这时给出进度条
          if (!fs && t == 1 && s.ready && !playing) Positioned(left: 12, right: 12, bottom: side ? bottom : 0, child: _bar()),
          ])),
          // 按住倍速时别的按钮先收起来，画面上只留倍速和锁定区
          if (!fs && !_longPress) _FadeOut(feed.split, child: Stack(fit: StackFit.expand, children: _portraitChrome(below, screen))),
          if (feed.locked) _lockShield(),
          if (!isDesktop && !smoke && !Store.i.gestureHintSeen && s.ready && !feed.locked) _gestureHint(),
        ]);
      },
    );
  }

  Widget _bubble(String text, double size) => DecoratedBox(
        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(Brand.r2)),
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8), child: Text(text, style: TextStyle(color: Colors.white, fontSize: size))),
      );

  List<Widget> _portraitChrome(double bottom, EdgeInsets pad) {
    final st = Store.i;
    final f = widget.film;
    final fav = st.isFav(f.id);
    final c = s.ctl;
    final wide = c != null && s.ready && c.value.aspectRatio > 1.2;
    return [
      // 右上：音量、搜索（锁定在「更多」里）
      Positioned(
        top: pad.top + 6,
        right: 6,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const _VolumeButton(),
          if (feed.widget.onSearch != null)
            IconButton(onPressed: feed.widget.onSearch, icon: const Icon(Icons.search_rounded, color: Colors.white, shadows: _shadowIcon), tooltip: L.search),
        ]),
      ),
      if (st.showStats && s.stat != null)
        Positioned(
          top: pad.top + 100,
          left: 10,
          child: IgnorePointer(
            child: ListenableBuilder(
              listenable: s.stat!,
              builder: (_, _) {
                final x = s.stat!;
                String sec(int? ms) => ms == null ? '—' : '${(ms / 1000).toStringAsFixed(2)} ${L.secUnit}';
                final start = x.firstMs == null ? '—' : '${(((x.apiMs ?? 0) + x.firstMs!) / 1000).toStringAsFixed(2)} ${L.secUnit}';
                return _bubble('${L.statsLine(start, sec(x.apiMs), sec(x.firstMs), sec(x.seekMs))}\n${x.decoder}  ${x.video}  ${c != null && c.dataSource.contains('.m3u8') ? L.segmented : L.originalFile}', 11);
              },
            ),
          ),
        ),
      // 横向视频：画面右下角一个「横屏」小按钮
      if (wide && feed.zoom <= 1.01)
        Positioned(
          right: 10,
          // 平板横着时画面可能顶到上下边：别压到底下那排按钮
          top: math.min(feed._size.height / 2 + feed._size.width / c.value.aspectRatio / 2 - 42, feed._size.height - bottom - 190),
          child: GestureDetector(
            onTap: () => feed._enterFull(),
            behavior: HitTestBehavior.opaque,
            child: DecoratedBox(
              decoration: BoxDecoration(color: Brand.night.withValues(alpha: 0.66), borderRadius: BorderRadius.circular(Brand.r2)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Native.tablet ? Icons.fullscreen_rounded : Icons.screen_rotation_rounded, size: 16, color: Brand.paper),
                  const SizedBox(width: 6),
                  Text(Native.tablet ? L.fullScreen : L.landscape, style: const TextStyle(color: Brand.paper, fontSize: 12)),
                ]),
              ),
            ),
          ),
        ),
      if (feed.zoom > 1.01)
        Positioned(
          top: pad.top + 56,
          left: 0,
          right: 0,
          child: Center(child: GestureDetector(onTap: () => feed._setZoom(1, Offset.zero), child: _bubble(L.resetZoom(feed.zoom.toStringAsFixed(1)), 13))),
        ),
      // 平板横着时画面一直铺到按钮底下：垫一层暗，亮的画面上也看得清
      if (feed._side)
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: bottom + 210,
          child: const IgnorePointer(child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black54])))),
        ),
      // 底部：标题、详情、进度条
      Positioned(
        left: 0,
        right: 0,
        bottom: bottom,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            // 本地文件的名字已经在左上角了
            if (!f.local) Text(f.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Brand.film(Colors.white).copyWith(shadows: const [Shadow(blurRadius: 8)])),
            if (!f.local && f.category.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(f.category, style: const TextStyle(color: Colors.white70, fontSize: 13, shadows: _shadowIcon)),
              ),
            _bar(),
            const SizedBox(height: 6),
            // 一排操作，放在画面外面：收藏、相关、分享（服务器支持才有）、AB 循环、更多——横屏和桌面也是这几个、这个顺序（「待播」只在片库和详情里加：正在放的片旁边放一个「待播」，容易被当成「下一部放什么」）
            Row(children: [
              if (!f.local) ...[
                _actBtn(fav ? Icons.star_rounded : Icons.star_border_rounded, fav ? L.favorited : L.favorite, _toggleFav, color: fav ? Brand.kernel : null),
                _actBtn(Icons.grid_view_rounded, L.related, feed.openDetails),
                if (Share.on(widget.api)) _actBtn(Icons.ios_share_rounded, L.share, _share),
              ],
              _actBtn(Icons.repeat_rounded, s.loopLabel, () => toast(s.cycleLoop()), color: s.loopA != null ? Brand.kernel : null),
              if (_canDelete) _actBtn(Icons.delete_outline_rounded, L.delete, _delete),
              _actBtn(Icons.more_horiz_rounded, L.more, _moreMenu),
            ]),
          ]),
        ),
      ),
    ];
  }

  Widget _actBtn(IconData icon, String label, VoidCallback onTap, {Color? color}) => Expanded(
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 26, color: color ?? Brand.paper, shadows: _shadowIcon),
              const SizedBox(height: 4),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: color ?? Brand.paper, fontSize: 11, shadows: _shadowIcon)),
            ]),
          ),
        ),
      );

  void _toggleFav() {
    final st = Store.i, id = widget.film.id;
    st.toggleFav(id);
    toast(st.isFav(id) ? L.favorited : L.unfavorited);
  }

  bool get _canDelete => feed.widget.onGone != null && LocalVideos.canDelete(widget.film);
  Future<void> _delete() async {
    if (!await LocalVideos.deletePlaying(context, s) || !feed.mounted) return;
    feed._setSpeed(1, lock: false);
    feed._setZoom(1, Offset.zero);
    feed.widget.onGone!(widget.film);
  }

  Future<void> _rename() async {
    await LocalNames.rename(context, widget.film.localUri!, widget.film.title, slot: s);
    if (feed.mounted) feed.setState(() {}); // 左上角的名字
  }

  void _share() => showShareSheet(context, widget.api, widget.film, ep: s.ep, at: s.ctl?.value.position ?? Duration.zero);

  /// 「更多」：字幕、音轨、锁定操作，竖屏时还有横屏
  void _moreMenu() => showMoreMenu(context, s, subs, onLock: () => feed.setState(() => feed.locked = true), onLandscape: widget.fullscreen ? null : feed._enterFull, onRename: (!widget.fullscreen || Native.tablet) && LocalNames.can(widget.film) ? _rename : null);

  /// 横屏底栏右边的一个按钮；on：橙色，text：图标旁边带字
  Widget _fullBtn(IconData icon, String label, VoidCallback onTap, {bool on = false, bool text = false}) {
    final color = on ? Brand.kernel : Colors.white;
    void tap() {
      onTap();
      _autoHide();
    }

    return text
        ? TextButton.icon(onPressed: tap, icon: Icon(icon, size: 20, color: color), label: Text(label, style: TextStyle(color: color, fontSize: 13)))
        : IconButton(onPressed: tap, icon: Icon(icon, color: color), tooltip: label, visualDensity: VisualDensity.compact);
  }

  List<Widget> _fullscreenChrome(EdgeInsets pad) {
    final f = widget.film;
    final fav = Store.i.isFav(f.id);
    final playing = s.ctl?.value.isPlaying == true;
    // 小屏手机横过来、或者面板开着时，按钮只留图标，地方让给进度条
    final roomy = !feed.detailsOn && MediaQuery.sizeOf(context).width - pad.horizontal >= 800; // 去掉两边的刘海
    const speeds = [1.0, 1.25, 1.5, 2.0, 3.0];
    return [
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: DecoratedBox(
          decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.black54, Colors.transparent])),
          child: Padding(
            padding: EdgeInsets.fromLTRB(pad.left + 16, pad.top + 8, pad.right + 8, 24),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Padding(padding: const EdgeInsets.only(top: 12), child: Text(widget.film.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: _titleStyle))),
              _VolumeButton(onTouch: _autoHide),
              IconButton(onPressed: feed._exitFull, icon: const Icon(Icons.fullscreen_exit_rounded, color: Colors.white), tooltip: L.backToPortrait),
            ]),
          ),
        ),
      ),
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        child: DecoratedBox(
          decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Colors.black54, Colors.transparent])),
          child: Padding(
            padding: EdgeInsets.fromLTRB(pad.left + 8, 24, pad.right + 8, pad.bottom + 6),
            child: Row(children: [
              IconButton(
                onPressed: () {
                  playing ? s.pause() : s.play();
                  _autoHide();
                },
                icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white),
              ),
              // 面板开着时画面窄，底栏只留常用的
              if (feed.widget.films.length > 1 && !feed.detailsOn) ...[
                IconButton(
                  onPressed: feed._canStep(-1) ? () => feed._step(-1) : null,
                  icon: const Icon(Icons.skip_previous_rounded),
                  color: Colors.white,
                  disabledColor: Colors.white30,
                  tooltip: L.previous,
                ),
                IconButton(
                  onPressed: feed._canStep(1) ? () => feed._step(1) : null,
                  icon: const Icon(Icons.skip_next_rounded),
                  color: Colors.white,
                  disabledColor: Colors.white30,
                  tooltip: L.next,
                ),
              ],
              Expanded(child: _bar()),
              if (!feed.detailsOn) TextButton(
                onPressed: () {
                  final i = speeds.indexOf(feed.speed);
                  feed._setSpeed(speeds[(i + 1) % speeds.length], lock: false);
                  _autoHide();
                },
                child: Text('${feed.speed}x', style: const TextStyle(color: Colors.white)),
              ),
              if (!f.local) ...[
                _fullBtn(fav ? Icons.star_rounded : Icons.star_border_rounded, fav ? L.favorited : L.favorite, _toggleFav, on: fav),
                _fullBtn(Icons.grid_view_rounded, L.related, feed.detailsOn ? feed.closeDetails : feed.openDetails, on: feed.detailsOn, text: roomy),
                if (Share.on(widget.api)) _fullBtn(Icons.ios_share_rounded, L.share, _share),
              ],
              _fullBtn(Icons.repeat_rounded, s.loopLabel, () => toast(s.cycleLoop()), on: s.loopA != null, text: roomy),
              if (_canDelete) _fullBtn(Icons.delete_outline_rounded, L.delete, _delete, text: roomy),
              _fullBtn(Icons.more_horiz_rounded, L.more, _moreMenu),
            ]),
          ),
        ),
      ),
    ];
  }

  /// 第一次放起来时提示一次手势；点「知道了」之后不再出现
  Widget _gestureHint() => Positioned.fill(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: Store.i.seenGestureHint,
          child: ColoredBox(
            color: Colors.black54,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (final (icon, text) in [
                    (Icons.touch_app_outlined, L.hintDoubleTap),
                    (Icons.swipe_rounded, L.hintDrag),
                    (Icons.fast_forward_rounded, L.hintHold),
                    (Icons.pinch_outlined, L.hintPinch),
                  ])
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: Row(children: [
                        Icon(icon, color: Colors.white, size: 22),
                        const SizedBox(width: 12),
                        Expanded(child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.3))),
                      ]),
                    ),
                  const SizedBox(height: 12),
                  Align(alignment: Alignment.centerRight, child: FilledButton(onPressed: Store.i.seenGestureHint, child: Text(L.gotIt))),
                ]),
              ),
            ),
          ),
        ),
      );

  Widget _lockShield() => Positioned.fill(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => toast(L.lockedToast),
          child: Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: IconButton.filledTonal(
                onPressed: () => feed.setState(() => feed.locked = false),
                icon: const Icon(Icons.lock_open_rounded),
                tooltip: L.unlockControls,
              ),
            ),
          ),
        ),
      );

  Widget _bar() {
    final c = s.ctl;
    if (!s.ready || c == null) return const SizedBox(height: 28);
    final wide = MediaQuery.sizeOf(context).width;
    double bufferedOf(VideoPlayerValue v) => s.duration > 0 && v.buffered.isNotEmpty ? v.buffered.last.end.inMilliseconds / 1000 / s.duration : 0.0;
    int px(double frac) => (frac.clamp(0.0, 1.0) * wide).round();
    return Picked(
      of: c,
      // 秒数、滑块和缓冲条挪了一格以上、转圈出现 / 消失：别的时候不画
      pick: (VideoPlayerValue v) => (v.position.inSeconds, s.duration > 0 ? px(v.position.inMilliseconds / 1000 / s.duration) : 0, px(bufferedOf(v)), v.isBuffering, s.duration),
      builder: (_, v) {
        final total = s.duration;
        final pos = v.position.inMilliseconds / 1000;
        final frac = dragFrac ?? (total > 0 ? pos / total : 0.0);
        final buffered = bufferedOf(v);
        return Row(children: [
          Text(fmtSec(frac * total), style: const TextStyle(color: Colors.white, fontSize: 12, shadows: _shadowIcon)),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                activeTrackColor: Brand.kernel,
                thumbColor: Brand.kernel,
                inactiveTrackColor: Colors.white24,
                secondaryActiveTrackColor: Colors.white54,
              ),
              child: Stack(alignment: Alignment.center, children: [
                // A / B 点的记号（滑条两头各留 14 给滑块）
                if (total > 0 && s.loopA != null)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: LayoutBuilder(
                        builder: (_, box) => Stack(children: [
                          for (final t in [s.loopA, s.loopB].whereType<double>())
                            Positioned(
                              left: 14 + (t / total).clamp(0.0, 1.0) * (box.maxWidth - 28) - 1.5,
                              top: box.maxHeight / 2 - 7,
                              child: Container(width: 3, height: 14, decoration: BoxDecoration(color: Brand.kernel, borderRadius: BorderRadius.circular(2))),
                            ),
                        ]),
                      ),
                    ),
                  ),
                // 手指在进度条上稍微带一点上下方向，外面那一列（上下滑换片）会把手势抢走，片子就被换掉了：
                // 进度条这一条上的竖向拖动自己收下，不往外传
                Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, onVerticalDragStart: (_) {}, onVerticalDragUpdate: (_) {}, onVerticalDragEnd: (_) {})),
                Slider(
                value: frac.clamp(0.0, 1.0),
                secondaryTrackValue: buffered.clamp(0.0, 1.0),
                onChanged: (x) {
                  setState(() => dragFrac = x);
                  hideTimer?.cancel();
                },
                onChangeEnd: (x) async {
                  await s.seekTo(x * total);
                  if (mounted) setState(() => dragFrac = null);
                  if (widget.fullscreen) _autoHide();
                },
              ),
              ]),
            ),
          ),
          Text(fmtSec(total), style: const TextStyle(color: Colors.white, fontSize: 12, shadows: _shadowIcon)),
          // 位置始终留着，缓冲转圈出现/消失时进度条不跟着伸缩
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: SizedBox(width: 12, height: 12, child: v.isBuffering ? const CircularProgressIndicator(strokeWidth: 2, color: Colors.white) : null),
          ),
        ]);
      },
    );
  }
}

class _SubtitleLine extends StatelessWidget {
  const _SubtitleLine({required this.slot, required this.subs, required this.big});
  final Slot slot;
  final Subs subs;
  final bool big;
  @override
  Widget build(BuildContext context) {
    final c = slot.ctl;
    if (c == null) return const SizedBox.shrink();
    return Picked(
      of: c,
      pick: (VideoPlayerValue v) => subs.at(v.position.inMilliseconds / 1000),
      builder: (_, v) => SubtitleText(
        cue: subs.at(v.position.inMilliseconds / 1000),
        mode: Store.i.subMode,
        translated: subs.translated,
        big: big,
      ),
    );
  }
}

/// 网络断了、正等它回来（Slot.netWait）：说一句，免得人以为卡死了。手机和桌面共用
class NetWaitHint extends StatelessWidget {
  const NetWaitHint({super.key});
  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(Brand.r2)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70)),
            const SizedBox(width: 10),
            Flexible(child: Text(L.netWaiting, style: const TextStyle(color: Colors.white, fontSize: 14))),
          ]),
        ),
      );
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.msg, required this.onRetry});
  final String msg;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(Brand.r2)),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 320),
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(L.videoUnavailable, style: TextStyle(color: Colors.white, fontSize: 16)),
            if (msg != L.videoUnavailable) Padding(padding: const EdgeInsets.only(top: 4), child: Text(msg, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60, fontSize: 12))),
            TextButton(onPressed: onRetry, child: Text(L.retry)),
          ]),
        ),
      );
}

/* ───────────── 从别处点进来的播放页（搜索结果 / 历史 / 收藏 / 相关推荐） ───────────── */

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key, required this.api, required this.films, required this.index, required this.title, this.startTime, this.loadMore});
  final Api api;
  final List<Film> films;
  final int index;
  final String title;
  final double? startTime;
  /// 结果还有下一页时：翻到接近末尾自动加载
  final Future<List<Film>> Function()? loadMore;
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  late List<Film> films = [...widget.films];
  late int index = widget.index;
  bool loading = false;
  int depthAtOpen = 0;
  final feed = FeedController();

  /// 点了推荐里的一部：插到当前这部后面、翻过去；往回划就是刚才那部
  void _pick(Film f) {
    if (films[index].id == f.id) return;
    setState(() => films = [...films.sublist(0, index + 1), f, ...films.sublist(index + 1).where((x) => x.id != f.id)]);
    final to = index + 1;
    WidgetsBinding.instance.addPostFrameCallback((_) => feed.jumpToIndex(to));
  }

  @override
  void initState() {
    super.initState();
    depthAtOpen = pageDepth.value;
    // 一开始就快到末尾了（比如本机视频只带了一部进来）：先要下一部
    if (widget.index >= films.length - 3) WidgetsBinding.instance.addPostFrameCallback((_) => more());
  }

  /// 正放着的删掉了：后面那部接上来；后面没有了就回去
  void _gone(Film f) {
    final at = films.indexWhere((x) => x.id == f.id);
    if (at < 0) return;
    if (at == films.length - 1) return Navigator.of(context).pop();
    setState(() {
      films = [...films]..removeAt(at);
      index = at;
    });
    more();
  }

  Future<void> more() async {
    final lm = widget.loadMore;
    if (lm == null || loading) return;
    loading = true;
    try {
      final got = await lm();
      if (mounted && got.isNotEmpty) setState(() => films = [...films, ...got.where((g) => !films.any((f) => f.id == g.id))]);
    } catch (_) {}
    loading = false;
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        // 改名时键盘弹出来：背后的画面别跟着往上挤
        resizeToAvoidBottomInset: false,
        body: ValueListenableBuilder<int>(
          valueListenable: pageDepth,
          builder: (_, depth, _) => FeedView(
            api: widget.api,
            films: films,
            initialIndex: widget.index,
            startTime: widget.startTime,
            active: depth <= depthAtOpen,
            autoNext: true,
            controller: feed,
            onPick: _pick,
            onGone: _gone,
            onIndex: (i, _) => setState(() => index = i),
            onNeedMore: more,
            onEnded: (i) {
              // 待播队列里有片：回首页接着播队列。刚放完的这部要是自己也在队列里（放的时候点了「待播」），先拿掉——不然会把它再放一遍
              if (Store.i.inQueue(films[i].id)) Store.i.dequeue(films[i].id);
              final q = Store.i.queue;
              if (q.isEmpty || films[i].local) return false;
              toast(L.queueNextToast(q.first.title));
              playInHome?.call(q.first);
              return true;
            },
            header: (ctx, i) => Positioned(
              top: pad.top + 4,
              left: 4,
              right: 140,
              child: Row(children: [
                IconButton(onPressed: () => Navigator.maybePop(ctx), icon: const Icon(Icons.arrow_back_rounded, color: Colors.white, shadows: _shadowIcon)),
                Flexible(
                  child: Text(films[i].local ? films[i].title : '${widget.title}  ${i + 1} / ${films.length}', maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 14, shadows: _shadowIcon)),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// 外壳注册：清空页面栈、切到首页、把这部插到最前面播（「立即播放」「接着播队列」都用它）
void Function(Film film)? playInHome;

/// 手机 / 平板右上角的声音按钮。App 有自己的音量，和系统音量是相乘的关系：
/// 系统音量调到最小一格还嫌响，可以在这里接着往下调。
/// 点一下：静音时开声音并滑出音量条；有声音时滑出音量条；音量条开着时再点 = 静音。音量条 3 秒不碰自己收起。
class _VolumeButton extends StatefulWidget {
  const _VolumeButton({this.onTouch});

  /// 每次点按钮、拖音量条时叫一声（横屏时用来让控制条别在调音量的时候自己藏起来）
  final VoidCallback? onTouch;
  @override
  State<_VolumeButton> createState() => _VolumeButtonState();
}

class _VolumeButtonState extends State<_VolumeButton> {
  bool open = false;
  Timer? _hide;

  void _keep() {
    widget.onTouch?.call();
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => open = false);
    });
  }

  void _onStore() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    Store.i.addListener(_onStore);
  }

  @override
  void dispose() {
    Store.i.removeListener(_onStore);
    _hide?.cancel();
    super.dispose();
  }

  void _tap() {
    final st = Store.i;
    if (st.muted) {
      if (st.volume <= 0.001) st.volume = 0.3; // 上次是拖到 0 静音的：开声音时给个听得见的音量
      st.setMuted(false);
      setState(() => open = true);
      _keep();
    } else if (!open) {
      setState(() => open = true);
      _keep();
    } else {
      st.setMuted(true);
      widget.onTouch?.call();
      _hide?.cancel();
      setState(() => open = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = Store.i;
    final v = st.muted ? 0.0 : st.volume;
    // 音量条放在按钮下面、向左展开：不挡左上角的服务器名
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
      IconButton(
        onPressed: _tap,
        icon: Icon(v == 0 ? Icons.volume_off_rounded : (v < 0.5 ? Icons.volume_down_rounded : Icons.volume_up_rounded), color: Colors.white, shadows: _shadowIcon),
        tooltip: st.muted ? L.unmute : L.mute,
      ),
      if (open)
        Container(
          width: 190,
          height: 40,
          padding: const EdgeInsets.only(left: 12, right: 10),
          decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(Brand.r2)),
          child: Row(children: [
            SizedBox(width: 38, child: Text('${(v * 100).round()}%', style: const TextStyle(color: Colors.white, fontSize: 13))),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(trackHeight: 3, overlayShape: SliderComponentShape.noOverlay, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7)),
                child: Slider(
                  value: v,
                  activeColor: Colors.white,
                  inactiveColor: Colors.white30,
                  onChanged: (x) {
                    st.setVolume(x);
                    _keep();
                  },
                ),
              ),
            ),
          ]),
        ),
    ]);
  }
}

/// 播放页的「更多」，手机和桌面共用：字幕、音轨、在网页里一起看、重命名、锁定、横屏（没有的那几样不列；手机横着时键盘一弹就没地方了，也不列重命名）
Future<void> showMoreMenu(BuildContext context, Slot slot, Subs? subs, {required VoidCallback onLock, VoidCallback? onLandscape, VoidCallback? onRename}) {
  final on = subs?.ready == true && Store.i.subMode != SubMode.off;
  return showModalBottomSheet<void>(
    context: context,
    constraints: isDesktop ? const BoxConstraints(maxWidth: 520) : null,
    backgroundColor: Brand.wood,
    showDragHandle: true,
    // 横屏时屏幕矮，默认的半屏高放不下
    isScrollControlled: true,
    builder: (sheet) {
      Widget item(IconData icon, String title, VoidCallback onTap, {bool on = false, String? value}) => ListTile(
            leading: Icon(icon, color: on ? Brand.kernel : null),
            title: Text(title),
            trailing: value == null ? null : Text(value, style: TextStyle(color: on ? Brand.kernel : Colors.white60, fontSize: 14)),
            onTap: () {
              Navigator.pop(sheet);
              onTap();
            },
          );
      return Theme(
        data: darkTheme,
        child: SafeArea(
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (subs?.caps != null)
                item(Icons.subtitles_outlined, L.subtitles, () => showSubtitleMenu(context, subs!), on: on, value: subs?.ready == true ? subModeName(Store.i.subMode) : null),
              if (slot.showTracks) item(Icons.graphic_eq_rounded, L.tracks, () => showTrackMenu(context, slot)),
              if (slot.shared != null && slot.ready) item(Icons.group_outlined, L.watchTogetherWeb, slot.toWeb),
              if (onRename != null) item(Icons.edit_outlined, L.renameVideo, onRename),
              item(Icons.lock_outline_rounded, L.lockControls, onLock),
              if (onLandscape != null) item(Native.tablet ? Icons.fullscreen_rounded : Icons.screen_rotation_rounded, Native.tablet ? L.fullScreen : L.landscape, onLandscape),
              const SizedBox(height: 8),
            ]),
          ),
        ),
      );
    },
  );
}
