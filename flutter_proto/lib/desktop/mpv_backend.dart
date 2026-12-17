// 桌面版视频后端：把 video_player 接到 mpv（media_kit）上，播放逻辑（feed.dart 的 Slot）和安卓共用。
// 从 video_player_media_kit 2.0.0（MIT）拷来改的：
// - 没有声音输出设备时静音照放（audio-fallback-to-null），而不是卡住 / 报错
// - 网络缓存：前向最多 150MB，断网重连
// - 硬件解码、音频设备的报错不往上报（mpv 自己会换软件解码 / 静音照放，不该让整部片判成失败）
///
/// This file is a part of media_kit (https://github.com/media-kit/media-kit).
///
/// Copyright © 2023 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
/// All rights reserved.
/// Use of this source code is governed by MIT license that can be found in the LICENSE file.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import '../iosdiag.dart';
import '../api.dart' show appName;
import '../netproxy.dart';
import 'smoke.dart';
import '../lang.dart';

// https://github.com/dart-lang/linter/issues/1381
// ignore_for_file: close_sinks

/// 播放信息（设置里打开「显示播放信息」）：在真机上量出来的耗时，按播放地址存。
/// apiMs = 向服务器要播放地址；firstMs = 播放器从拿到地址到第一帧画面出来；seekMs = 最近一次跳转从下命令到新画面出来。
class PlayStat extends ChangeNotifier {
  int? apiMs, firstMs, seekMs;
  String decoder = '', video = '';
  void changed() => notifyListeners();
}

bool playStatsOn = false;

/// 下一次跳转要精确到帧（A-B 循环回 A 点用）。平时跳转落在关键帧上，快，但可能早好几秒；
/// 精确跳转要从关键帧解码到目标点，慢一点。调 seekTo 前置 true，用过即清
bool exactSeekNext = false;
final _stats = <String, PlayStat>{};
PlayStat playStatFor(String url) {
  if (_stats.length > 40) _stats.remove(_stats.keys.first);
  return _stats.putIfAbsent(url, PlayStat.new);
}

/// package:media_kit implementation of [VideoPlayerPlatform].
///
/// References:
/// * https://pub.dev/packages/media_kit
/// * https://github.com/media-kit/media-kit
///
/// mpv 会把一些能自己兜底的问题也当错误报出来：硬件解码开不了（没有显卡 / 显卡不支持这种编码 → 自动换软件解码）、
/// 没有声音设备（→ 静音照放）。这些不能让整部片判成「无法加载」。
/// 「Could not open codec」：手机的系统解码器不认这种编码（比如 AVI 里的旧 mpeg4），mpv 紧接着会换软件解码；
/// 真的没有任何解码器能放时，mpv 报的是另一句（Failed to initialize a decoder），照样算失败。
bool _benign(String e) {
  final s = e.toLowerCase();
  return const ['audio', 'avhwdevicecontext', 'hwdec', 'hardware', 'd3d11', 'dxva', 'cuda', 'nvdec', 'vaapi', 'vdpau', 'videotoolbox', 'vulkan', 'mediacodec', 'could not open codec']
      .any(s.contains);
}

/* 硬件渲染出问题时自动退回软件渲染：
 * media_kit 在 macOS 上建硬件纹理时，机器给不出 OpenGL 像素格式（比如虚拟机）会直接崩（Swift 里强制解包 nil），Dart 接不住。
 * 所以第一次用硬件渲染放视频前写个标记文件，第一部真的放起来后删掉并记下「这台机器硬件渲染没问题」；
 * 启动时发现标记还在 = 上次放视频时崩了 → 以后都用软件渲染（CPU 解码和拷贝，1080p 没问题）。
 * 文件在应用数据目录：hwaccel_trying / hwaccel_ok / hwaccel_off。 */
bool? _hw;
bool _hwOk = false;
File? _marker;
Directory? _dir;

int _smokeLogs = 0;

Future<bool> _hwAllowed() async {
  if (_hw != null) return _hw!;
  try {
    _dir = await getApplicationSupportDirectory();
    final sep = Platform.pathSeparator;
    _marker = File('${_dir!.path}${sep}hwaccel_trying');
    final off = File('${_dir!.path}${sep}hwaccel_off');
    _hwOk = await File('${_dir!.path}${sep}hwaccel_ok').exists();
    if (!_hwOk && await _marker!.exists()) {
      await off.writeAsString('上次用硬件渲染放视频时应用退出了，改用软件渲染（删掉这个文件可以再试硬件渲染）\n');
      await _marker!.delete();
      smokeReport('hwaccel disabled after crash');
    }
    _hw = !await off.exists();
  } catch (_) {
    _hw = true;
  }
  return _hw!;
}

void _confirmHw() {
  if (_hw != true || _hwOk) return;
  // 画面出来以后再等一会儿，确认纹理已经建好
  Timer(const Duration(seconds: 3), () async {
    if (_hwOk) return;
    _hwOk = true;
    try {
      await File('${_dir!.path}${Platform.pathSeparator}hwaccel_ok').writeAsString('ok\n');
      await _marker?.delete();
    } catch (_) {}
  });
}

class MediaKitVideoPlayer extends VideoPlayerPlatform {
  // The implementation uses [Player.hashCode] as texture ID.
  final _players = HashMap<int, Player>();
  final _urls = HashMap<int, String>();
  final _completers = HashMap<int, Completer<void>>();
  final _videoControllers = HashMap<int, VideoController>();
  final _streamControllers = HashMap<int, StreamController<VideoEvent>>();
  final _streamSubscriptions = HashMap<int, List<StreamSubscription>>();

  /// 这个播放器背后的内核对象（选音轨 / 内嵌字幕用）
  static Player? playerOf(int id) {
    final p = VideoPlayerPlatform.instance;
    return p is MediaKitVideoPlayer ? p._players[id] : null;
  }

  /// Registers this class as the default instance of [VideoPlayerPlatform].
  static void registerWith() {
    MediaKit.ensureInitialized();
    VideoPlayerPlatform.instance = MediaKitVideoPlayer();
  }

  /// Initializes the platform interface and disposes all existing players.
  ///
  /// This method is called when the plugin is first initialized and on every full restart.
  @override
  Future<void> init() async {
    for (final textureId in _players.keys) {
      await dispose(textureId);
    }

    _players.clear();
    _videoControllers.clear();
    _streamControllers.clear();
    _streamSubscriptions.clear();
  }

  /// Clears one video.
  @override
  Future<void> dispose(int textureId) async {
    _aheadTimers.remove(textureId)?.cancel();
    final player = _players[textureId], vc = _videoControllers[textureId];
    await Future.wait(
      _streamSubscriptions[textureId]?.map((e) => e.cancel()) ?? [],
    );
    await _streamControllers[textureId]?.close();
    // 不销毁，停掉放回去下次接着用：新建一个播放器要建显卡环境、编着色器，会把正在放的那一部卡掉几帧
    // （实测 Windows 上每部片开播 3 秒左右丢 3～5 帧，就是这时候在给下一部建播放器）
    if (player != null && vc != null && player.platform is NativePlayer && _pool.length < _poolMax) {
      try {
        await player.stop();
        _pool.add((player, vc));
      } catch (_) {
        await player.dispose().catchError((_) {});
      }
    } else {
      await player?.dispose();
    }

    _players.remove(textureId);
    _urls.remove(textureId);
    _splitDone.remove(textureId);
    _videoControllers.remove(textureId);
    _streamControllers.remove(textureId);
    _streamSubscriptions.remove(textureId);
  }

  /// 闲着的播放器（连同它的画面输出），最多留 2 个
  static final _pool = <(Player, VideoController)>[];
  static const _poolMax = 2;

  /// Creates an instance of a video player and returns its textureId.
  @override
  Future<int?> create(DataSource dataSource) async {
    // 播放器是重复用的（见 _pool）：有闲着的就拿来换一部片放，没有才新建
    final pooled = _pool.isNotEmpty ? _pool.removeLast() : null;
    final player = pooled?.$1 ?? Player(configuration: const PlayerConfiguration(bufferSize: 32 * 1024 * 1024, title: appName, logLevel: kDebugMode ? MPVLogLevel.v : MPVLogLevel.error));
    if (kDebugMode) player.stream.error.listen((e) => debugPrint('mpv-error: $e'));
    if (kDebugMode) player.stream.log.listen((l) => debugPrint('mpv[${l.prefix}] ${l.level}: ${l.text.trimRight()}'));
    final np = player.platform;
    if (np is NativePlayer && pooled != null) {
      // 上一部片留下的选择不带到这一部
      for (final e in const {'aid': 'auto', 'sid': 'auto', 'vid': 'auto', 'speed': '1', 'ab-loop-a': 'no', 'ab-loop-b': 'no'}.entries) {
        await np.setProperty(e.key, e.value);
      }
      await np.setProperty('cache-secs', '$_aheadIdle');
    }
    if (np is NativePlayer && pooled == null) {
      // 测试包（冒烟模式）：每个播放器把内核日志写到临时目录的 hazel-mpv-<序号>.log，出问题时能看到内核自己怎么说；
      // 同一目录放一个 hazel-mpv.conf（每行 名字=值），可以不重新打包就试内核的各种开关
      if (smoke) {
        await np.setProperty('log-file', '${Directory.systemTemp.path}/hazel-mpv-${++_smokeLogs}.log');
        final conf = File('${Directory.systemTemp.path}/hazel-mpv.conf');
        if (conf.existsSync()) {
          for (final l in conf.readAsLinesSync()) {
            final i = l.indexOf('=');
            if (i > 0) await np.setProperty(l.substring(0, i).trim(), l.substring(i + 1).trim());
          }
        }
      }
      await np.setProperty('audio-fallback-to-null', 'yes');
      // 本机文件：旁边名字对得上的字幕文件自动带上（片名.srt、片名.zh.ass…）。网络地址不受影响
      await np.setProperty('sub-auto', 'fuzzy');
      await np.setProperty('cache', 'yes');
      // 缓冲见底后攒够多少再接着放：默认 1 秒，停顿太长。0.35 秒够盖住网络的小抖动
      await np.setProperty('cache-pause-wait', '0.35');
      await np.setProperty('demuxer-max-bytes', '150MiB');
      await np.setProperty('demuxer-max-back-bytes', '50MiB');
      // 往前缓存按时长封顶，不然播放器会全速把 150MB 读满（预加载的下一部也一样）：一分钟几百 MB，
      // 手机的网络一直满负荷，费电也费流量。还没开始放的（预加载）只备 15 秒，真正在放的先备 30 秒，连着看了 20 秒（不是划一下就走）再放到 3 分钟
      await np.setProperty('cache-secs', '$_aheadIdle');
      await np.setProperty('network-timeout', '20');
      await np.setProperty('stream-lavf-o', 'reconnect=1,reconnect_streamed=1,reconnect_delay_max=5,multiple_requests=1');
      // 拖动：跳到最近的关键帧就开始放（media_kit 默认要精确到帧，得从上一个关键帧一路解码过去，高码率 / 软解时要等好几秒）
      // 软解时线程越多，出第一帧前要先读进来的帧越多（N 个线程要 N-1 帧）；6 个够解 4K，首帧和跳转各快 0.1 秒多
      await np.setProperty('vd-lavc-threads', '6');
      // TS / MPG 这类没有文件头的格式，默认要读 5 秒的内容（MPG 是 5MB）才肯开始；0.1 秒就够认出各条流，后面出现的流播放器会自己加上
      await np.setProperty('demuxer-lavf-analyzeduration', '0.1');
      // 这类格式的时长要读文件末尾才知道：默认读 250KB，50KB 就够找到最后一个时间戳（找不到播放器会自己加倍重读）。
      // 这个开关 FFmpeg 7 才有；更老的照旧读 250KB，本机代理按 250KB 提前取
      final ffv = await np.getProperty('ffmpeg-version').catchError((_) => '');
      final ff = RegExp(r'(\d+)\.\d').firstMatch(ffv)?.group(1);
      // 冒烟测试据此确认装进包里的是新内核（FFmpeg 7），不是 media_kit 自带的旧版
      smokeReport('core ffmpeg $ffv ${await np.getProperty('mpv-version').catchError((_) => '')}');
      if ((int.tryParse(ff ?? '') ?? 0) >= 7) {
        await np.setProperty('demuxer-lavf-o', 'duration_probesize=50000');
        MediaProxy.tailBytes = 64 * 1024;
      }
      await np.setProperty('hr-seek', 'no');
      // 缓存只放内存：media_kit 默认还想写磁盘，手机上建不出来，每部片白报一次错
      await np.setProperty('cache-on-disk', 'no');
    }
    final completer = Completer();
    final hw = await _hwAllowed();
    if (hw && !_hwOk) await _marker!.writeAsString('${DateTime.now().toIso8601String()}\n', flush: true);
    // 测试用：--dart-define=HAZEL_VO / HAZEL_HWDEC 可以指定画面输出和解码方式。安卓模拟器上 media_kit 默认强制软解，
    // 要在模拟器里走手机那条硬解路，用 HAZEL_VO=gpu HAZEL_HWDEC=auto-safe
    const vo = String.fromEnvironment('HAZEL_VO');
    final videoController = pooled?.$2 ??
        VideoController(player,
            configuration: vo.isEmpty
                ? VideoControllerConfiguration(enableHardwareAcceleration: hw)
                : const VideoControllerConfiguration(vo: vo, hwdec: String.fromEnvironment('HAZEL_HWDEC', defaultValue: 'mediacodec')));
    // NOTE: [StreamController] without broadcast buffers events.
    final streamController = StreamController<VideoEvent>();
    final streamSubscriptions = <StreamSubscription>[];

    final textureId = player.hashCode;

    _players[textureId] = player;
    _completers[textureId] = completer;
    _videoControllers[textureId] = videoController;
    _streamControllers[textureId] = streamController;
    _streamSubscriptions[textureId] = streamSubscriptions;

    // --------------------------------------------------
    _initialize(textureId);
    // --------------------------------------------------

    final String resource;
    final Map<String, String> httpHeaders = dataSource.httpHeaders;

    switch (dataSource.sourceType) {
      case DataSourceType.asset:
        final String? asset;
        if (dataSource.package == null) {
          asset = dataSource.asset;
        } else {
          asset = 'packages/${dataSource.package}/${dataSource.asset}';
        }
        resource = 'asset:///$asset';
        break;

      case DataSourceType.network:
      case DataSourceType.file:
      case DataSourceType.contentUri:
        if (dataSource.uri == null) {
          throw ArgumentError('uri must not be null');
        }
        resource = dataSource.uri!;
        break;
    }

    smokeReport('open $resource');
    _urls[textureId] = resource;
    // 音画分开存放的文件：声音另开一路读（见 netproxy 的 onSplit）。放着放着才认出来的当场加；
    // 已经认出来过的，这次一打开就加
    MediaProxy.onSplit ??= (key) {
      for (final e in _urls.entries) {
        if (e.value.contains('/$key/')) _splitAudio(e.key);
      }
    };
    if (MediaProxy.isSplit(resource)) unawaited(completer.future.then((_) => _splitAudio(textureId)).catchError((_) {}));
    if ((playStatsOn || Platform.isIOS) && np is NativePlayer) {
      final sw = Stopwatch()..start();
      final st = playStatFor(resource);
      unawaited(completer.future.then((_) async {
        st.firstMs = sw.elapsedMilliseconds;
        try {
          final hw = await np.getProperty('hwdec-current');
          st.decoder = hw.isEmpty || hw == 'no' ? L.decSoft : L.decHard(hw);
          st.video = '${await np.getProperty('video-codec')} ${await np.getProperty('width')}x${await np.getProperty('height')}';
        } catch (_) {}
        st.changed();
        IosDiag.add('first frame ${st.firstMs}ms ${st.decoder} ${st.video} direct=${resource.startsWith('http://127.0.0.1')} arate=${await np.getProperty('audio-params/samplerate')} ach=${await np.getProperty('audio-params/channel-count')}');
      }).catchError((_) {}));
    }
    await player.open(
      Media(
        resource,
        httpHeaders: httpHeaders,
      ),
      play: false,
    );

    return textureId;
  }

  /// Returns a Stream of [VideoEventType]s.
  @override
  Stream<VideoEvent> videoEventsFor(int textureId) {
    if (_streamControllers[textureId] == null) {
      throw StateError(
          'VideoPlayer for textureId $textureId is not found, Check if its disposed.');
    }
    return _streamControllers[textureId]!.stream;
  }

  /// Sets the looping attribute of the video.
  @override
  Future<void> setLooping(int textureId, bool looping) async {
    final playlistMode = looping ? PlaylistMode.single : PlaylistMode.none;
    return _players[textureId]?.setPlaylistMode(playlistMode);
  }

  static const _aheadIdle = 15, _aheadStart = 30, _aheadPlaying = 180;
  final _aheadTimers = <int, Timer>{};

  /// Starts the video playback.
  @override
  Future<void> play(int textureId) async {
    final np = _players[textureId]?.platform;
    if (np is NativePlayer && !_aheadTimers.containsKey(textureId)) {
      unawaited(np.setProperty('cache-secs', '$_aheadStart').catchError((_) {}));
      _aheadTimers[textureId] = Timer(const Duration(seconds: 20), () {
        if (_players[textureId]?.platform == np) unawaited(np.setProperty('cache-secs', '$_aheadPlaying').catchError((_) {}));
      });
    }
    return _players[textureId]?.play();
  }

  /// Stops the video playback.
  @override
  Future<void> pause(int textureId) async {
    return _players[textureId]?.pause();
  }

  final Set<int> _splitDone = {};

  void _splitAudio(int textureId) {
    final np = _players[textureId]?.platform, url = _urls[textureId];
    if (benchNoSplit || np is! NativePlayer || url == null || !_splitDone.add(textureId)) return;
    smokeReport('split audio');
    unawaited(np.command(['audio-add', url, 'select']).catchError((_) {}));
  }

  /// Sets the volume to a range between 0.0 and 1.0.
  @override
  Future<void> setVolume(int textureId, double volume) async {
    // NOTE: [volume] is in the range of 0.0 to 1.0 while [setVolume] expects 0.0 to 100.
    return _players[textureId]?.setVolume(volume * 100);
  }

  /// Sets the video position to a [Duration] from the start.
  @override
  Future<void> seekTo(int textureId, Duration position) async {
    final player = _players[textureId];
    final np = player?.platform;
    final url = _urls[textureId];
    final exact = exactSeekNext;
    exactSeekNext = false;
    if (exact && np is NativePlayer) {
      return np.command(['seek', (position.inMilliseconds / 1000).toStringAsFixed(3), 'absolute+exact']);
    }
    final diag = Platform.isIOS;
    if (!(playStatsOn || diag) || np is! NativePlayer || url == null) return player?.seek(position);
    final sw = Stopwatch()..start();
    await player!.seek(position);
    final cmdMs = sw.elapsedMilliseconds;
    // mpv 的 seeking 属性：从下命令到新位置的画面出来之前一直是 yes
    unawaited(() async {
      try {
        for (var i = 0; i < 1500; i++) {
          await Future.delayed(const Duration(milliseconds: 16));
          if (!_players.containsKey(textureId)) return;
          if (await np.getProperty('seeking') != 'yes') break;
        }
        playStatFor(url)
          ..seekMs = sw.elapsedMilliseconds
          ..changed();
        if (diag) {
          IosDiag.add('seek to=${(position.inMilliseconds / 1000).toStringAsFixed(1)} cmd=${cmdMs}ms done=${sw.elapsedMilliseconds}ms '
              'hw=${await np.getProperty('hwdec-current')} cache=${await np.getProperty('demuxer-cache-duration')} '
              'codec=${await np.getProperty('video-codec')} ${await np.getProperty('width')}x${await np.getProperty('height')} '
              'fps=${await np.getProperty('container-fps')} br=${await np.getProperty('video-bitrate')} drop=${await np.getProperty('frame-drop-count')}');
        }
      } catch (_) {}
    }());
  }

  /// Sets the playback speed to a [speed] value indicating the playback rate.
  @override
  Future<void> setPlaybackSpeed(int textureId, double speed) async {
    return _players[textureId]?.setRate(speed);
  }

  /// Gets the video position as [Duration] from the start.
  @override
  Future<Duration> getPosition(int textureId) async {
    return _players[textureId]?.platform?.state.position ?? Duration.zero;
  }

  /// Returns a widget displaying the video with a given textureId.
  @override
  Widget buildView(int textureId) {
    if (_videoControllers[textureId] == null) {
      throw StateError(
          'VideoPlayer for textureId $textureId is not found, Check if its disposed.');
    }
    return Video(
      key: ValueKey(_videoControllers[textureId]!),
      controller: _videoControllers[textureId]!,
      wakelock: false,
      controls: NoVideoControls,
      fill: const Color(0x00000000),
      pauseUponEnteringBackgroundMode: false,
      resumeUponEnteringForegroundMode: false,
      // 内嵌字幕由我们自己的界面画（位置、字号跟服务端字幕一致）；这个控件自带的那份画在视频里面，字很小，关掉
      subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false),
    );
  }

  /// Sets the audio mode to mix with other sources.
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) => Future.value();

  /// Sets additional options on web.
  @override
  Future<void> setWebOptions(int textureId, VideoPlayerWebOptions options) =>
      Future.value();

  /// Initialize the [Stream]s for a given textureId.
  void _initialize(int textureId) {
    if (_streamSubscriptions[textureId]?.isNotEmpty ?? false) {
      return;
    }

    final player = _players[textureId];
    final completer = _completers[textureId];
    final streamController = _streamControllers[textureId];
    final streamSubscriptions = _streamSubscriptions[textureId];

    if (player != null &&
        completer != null &&
        streamController != null &&
        streamSubscriptions != null) {
      // VideoEventType.initialized

      int? width;
      int? height;
      Duration? duration;

      var gating = false;
      void notify() {
        if (completer.isCompleted || gating) return;
        if (width == null || height == null || duration == null) return;
        gating = true;
        () async {
          // 等这部片的第一帧真画出来再算准备好：播放器是重复用的，画面上还留着上一部的最后一帧，早一步露出来就会闪一下
          final np = player.platform;
          if (np is NativePlayer && (width ?? 0) > 0) {
            final sw = Stopwatch()..start();
            while (sw.elapsedMilliseconds < 1500) {
              try {
                if (await np.getProperty('seeking') != 'yes') break;
              } catch (_) {
                break;
              }
              await Future.delayed(const Duration(milliseconds: 16));
            }
          }
          if (completer.isCompleted || streamController.isClosed) return;
          streamController.add(
            VideoEvent(
              eventType: VideoEventType.initialized,
              size: Size((width ?? 0) * 1.0, (height ?? 0) * 1.0),
              duration: player.state.duration,
            ),
          );
          completer.complete();
          _confirmHw();
        }();
      }

      streamSubscriptions.add(
        player.stream.duration.listen(
          (event) {
            if (event > Duration.zero) {
              duration = event;
              notify();
            }
          },
        ),
      );
      streamSubscriptions.add(
        player.stream.videoParams.listen(
          (event) {
            // 手机竖着录的视频：文件里存的是横的画面 + 「转 90°」的标记，内核给的宽高是没转之前的。
            // 画面出来时已经转正了，这里的宽高也得跟着换过来，不然竖的画面会被塞进横的框里，显得很小
            final turned = (event.rotate ?? 0) % 180 == 90;
            width = turned ? event.dh : event.dw;
            height = turned ? event.dw : event.dh;
            if ((width ?? 0) > 0 && (height ?? 0) > 0) {
              notify();
            }
          },
        ),
      );
      streamSubscriptions.add(
        player.stream.tracks.listen(
          (event) {
            // No video track is available i.e. an audio file.
            if (event.video.length == 2 && event.audio.length > 2) {
              width = 0;
              height = 0;
              notify();
            }
          },
        ),
      );
      // VideoEventType.isPlayingStateUpdate
      streamSubscriptions.add(
        player.stream.playing.listen(
          (event) async {
            await completer.future;
            streamController.add(
              VideoEvent(
                eventType: VideoEventType.isPlayingStateUpdate,
                isPlaying: event,
              ),
            );
          },
        ),
      );
      // VideoEventType.completed
      streamSubscriptions.add(
        player.stream.completed.listen(
          (event) async {
            await completer.future;
            if (event) {
              streamController.add(
                VideoEvent(
                  eventType: VideoEventType.completed,
                ),
              );
            }
          },
        ),
      );
      // VideoEventType.bufferingStart
      streamSubscriptions.add(
        player.stream.buffering.listen(
          (event) async {
            await completer.future;
            streamController.add(
              VideoEvent(
                eventType: event
                    ? VideoEventType.bufferingStart
                    : VideoEventType.bufferingEnd,
              ),
            );
          },
        ),
      );
      // VideoEventType.bufferingUpdate
      streamSubscriptions.add(
        player.stream.buffer.listen(
          (event) async {
            await completer.future;
            streamController.add(
              VideoEvent(
                eventType: VideoEventType.bufferingUpdate,
                buffered: [
                  DurationRange(
                    Duration.zero,
                    event,
                  ),
                ],
              ),
            );
          },
        ),
      );

      streamSubscriptions.add(
        player.stream.error.listen(
          (event) async {
            smokeReport('mpv error: $event');
            if (_benign(event)) return;
            await completer.future;
            streamController.addError(
              PlatformException(
                code: '',
                message: event,
              ),
            );
          },
        ),
      );
    }
  }
}
