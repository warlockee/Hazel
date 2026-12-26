import AVFoundation
import AVKit
import Flutter
import Photos
import PhotosUI
import UIKit
import UniformTypeIdentifiers
import media_kit_video

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    HGCrash.install()
    AVAudioSession.hzKeepActive()
    HGFiles.shared.prepare()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let r = engineBridge.pluginRegistry.registrar(forPlugin: "HGNative") {
      HGNative.shared.attach(r.messenger())
    }
  }
}

/// 原生通道 "hazel/native" 的 iOS 部分：报手机实际朝向（界面锁着竖屏时，横过来自动进全屏）、画中画（见 HGPip）、「照片」里的视频（见 HGPhotos）、「文件」里的视频（见 HGFiles）。
/// 别的方法（转屏、震动）在 Dart 里用 Flutter 自带的；安卓专用的（装 APK、旧版数据）Dart 那边不会在 iOS 上调。
final class HGNative {
  static let shared = HGNative()
  private var channel: FlutterMethodChannel?
  private var last = ""

  /// 现在最上面的那一页（系统面板从它上面弹）
  static var top: UIViewController? {
    var top = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.windows.first(where: { $0.isKeyWindow }) }).first?.rootViewController
    while let next = top?.presentedViewController { top = next }
    return top
  }

  func attach(_ messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "hazel/native", binaryMessenger: messenger)
    ch.setMethodCallHandler { [weak self] call, result in
      if call.method == "setPip" {
        let a = call.arguments as? [String: Any]
        HGPip.shared.set(armed: a?["armed"] as? Bool ?? false, playing: a?["playing"] as? Bool ?? false)
        result(true)
      } else if call.method == "pipBreak" {
        HGPip.shared.naturalBreak("seek")
        result(true)
      } else if call.method == "pipTime" {
        let a = call.arguments as? [String: Any]
        HGPip.shared.time(pos: a?["pos"] as? Double ?? 0, dur: a?["dur"] as? Double ?? 0, rate: a?["rate"] as? Double ?? 0)
        result(true)
      } else if call.method == "share" {
        let a = call.arguments as? [String: Any]
        guard let url = URL(string: a?["url"] as? String ?? ""),
          let top = HGNative.top
        else { return result(false) }
        let sheet = UIActivityViewController(activityItems: [HGLink(url)], applicationActivities: nil)
        // iPad 上是从某处弹出来的小窗，要给个位置：屏幕下沿正中（按钮就在那儿）
        sheet.popoverPresentationController?.sourceView = top.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.maxY - 80, width: 1, height: 1)
        sheet.popoverPresentationController?.permittedArrowDirections = .down
        top.present(sheet, animated: true) { result(true) }
      } else if call.method == "openUrl" {
        guard let url = URL(string: (call.arguments as? [String: Any])?["url"] as? String ?? "") else { return result(false) }
        UIApplication.shared.open(url) { result($0) }
      } else if call.method == "vitals" {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        let cpu = Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
        UIDevice.current.isBatteryMonitoringEnabled = true
        result([
          "cpu": cpu, "up": ProcessInfo.processInfo.systemUptime, "heat": ProcessInfo.processInfo.thermalState.rawValue,
          "saver": ProcessInfo.processInfo.isLowPowerModeEnabled, "battery": Double(UIDevice.current.batteryLevel), "charging": UIDevice.current.batteryState != .unplugged,
          "cpuDraw": HGPip.shared.pendingHardware,
        ])
      } else if call.method == "localVideos" {
        let a = call.arguments as? [String: Any]
        HGFiles.shared.list(a?["exts"] as? [String] ?? []) { files in
          HGPhotos.shared.list(ask: a?["ask"] as? Bool ?? false) { photos in
            // 没给「照片」权限时，自己文件夹里的照样列
            var r = photos as? [String: Any] ?? ["denied": true]
            r["videos"] = files + (r["videos"] as? [[String: Any]] ?? [])
            result(r)
          }
        }
      } else if call.method == "pickVideo" {
        guard let top = HGNative.top else { return result(FlutterError(code: "no_window", message: nil, details: nil)) }
        HGFiles.shared.pick(top, (call.arguments as? [String: Any])?["exts"] as? [String] ?? [], slow: { [weak self] in self?.channel?.invokeMethod("cloudFetch", arguments: nil) }, result)
      } else if call.method == "moreVideos" {
        guard let top = HGNative.top else { return result(nil) }
        HGPhotos.shared.more(top) { result(nil) }
      } else if call.method == "deleteVideos" {
        let a = call.arguments as? [String: Any]
        let all = a?["uris"] as? [String] ?? []
        let photos = all.filter { $0.hasPrefix("ph:") }, files = all.filter { !$0.hasPrefix("ph:") }
        // 「照片」里的系统自己会问（删了的进「最近删除」）；文件系统不问，没问过先回去问
        if !files.isEmpty, a?["sure"] as? Bool != true { return result("ask") }
        HGPhotos.shared.delete(photos) { gone in
          guard let gone = gone else { return result(FlutterError(code: "delete", message: nil, details: nil)) }
          if files.isEmpty || gone.count < photos.count { return result(gone) }
          HGFiles.shared.delete(files) { done in
            done.isEmpty && gone.isEmpty ? result(FlutterError(code: "delete", message: nil, details: nil)) : result(gone + done)
          }
        }
      } else if call.method == "docUri" {
        result(HGFiles.shared.mine(URL(fileURLWithPath: (call.arguments as? [String: Any])?["path"] as? String ?? "")))
      } else if call.method == "videoCard" {
        let a = call.arguments as? [String: Any]
        let uri = a?["uri"] as? String ?? "", thumb = a?["thumb"] as? Bool ?? true
        uri.hasPrefix("doc:") ? HGFiles.shared.card(uri, thumb: thumb, result) : HGPhotos.shared.card(uri, thumb: thumb, result)
      } else if call.method == "videoFile" {
        let a = call.arguments as? [String: Any]
        if let u = a?["uri"] as? String, u.hasPrefix("doc:") { return result(HGFiles.shared.file(u)) }
        HGPhotos.shared.file(a?["uri"] as? String ?? "", net: a?["net"] as? Bool ?? false, onCloud: { [weak self] in self?.channel?.invokeMethod("cloudFetch", arguments: nil) }) { result($0) }
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    channel = ch
    HGPip.shared.onEvent = { [weak ch] name, arg in ch?.invokeMethod(name, arguments: arg) }
    UIDevice.current.beginGeneratingDeviceOrientationNotifications()
    NotificationCenter.default.addObserver(
      forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.report() }
  }

  private func report() {
    let o: String
    switch UIDevice.current.orientation {
    case .landscapeLeft, .landscapeRight: o = "landscape"
    case .portrait: o = "portrait"
    case .portraitUpsideDown:
      // iPad 倒着拿也是竖屏；iPhone 不支持倒竖屏，不算
      if UIDevice.current.userInterfaceIdiom != .pad { return }
      o = "portrait"
    default: return  // 平放、倒过来：不算
    }
    if o == last { return }
    last = o
    channel?.invokeMethod("physical", arguments: o)
  }
}

/// 分享出去的那条链接。直接给网址的话，点「拷贝」以后剪贴板里只有「网址」这一种内容、没有文字，
/// 只认文字的地方会粘不出来；所以「拷贝」给文字（系统会自己把文字和网址两种都放进剪贴板），别的去处照旧给网址
final class HGLink: NSObject, UIActivityItemSource {
  private let url: URL
  init(_ url: URL) { self.url = url }

  func activityViewControllerPlaceholderItem(_ c: UIActivityViewController) -> Any { url }

  func activityViewController(_ c: UIActivityViewController, itemForActivityType type: UIActivity.ActivityType?) -> Any? {
    type == .copyToPasteboard ? url.absoluteString : url
  }
}

// 播放内核每关掉一个播放器（滑到下一部时上一部的、预先备着的）都会把整个应用的音频会话停用一次，
// 正在放的那一部的声音输出跟着被系统停掉：声音卡在 0.5 秒处，画面等声音，于是“新片开头卡两秒”。
// 会话什么时候停用由应用说了算：内核发来的“停用”一律不执行
extension AVAudioSession {
  @objc func hz_setActive(_ active: Bool, options: AVAudioSession.SetActiveOptions) throws {
    if !active {
      HGCrash.trace("audio setActive(false) ignored")
      return
    }
    try hz_setActive(active, options: options)
  }

  static func hzKeepActive() {
    guard let a = class_getInstanceMethod(AVAudioSession.self, #selector(AVAudioSession.setActive(_:options:))),
      let b = class_getInstanceMethod(AVAudioSession.self, #selector(AVAudioSession.hz_setActive(_:options:)))
    else { return }
    method_exchangeImplementations(a, b)
  }
}

// 崩溃现场：iPhone / iPad 上拿不到系统的崩溃记录，自己记一份到临时目录，下次启动由 Dart 那边发到自己的服务器
private var hgCrashFd: Int32 = -1
private var hgFrames = [UnsafeMutableRawPointer?](repeating: nil, count: 96)
enum HGCrash {
  /// 直接落盘的一行（任何线程都能调；不经过主线程，主线程卡死了也记得下来）
  static func trace(_ m: String) {
    let s = String(format: "T %.3f %@ %@\n", ProcessInfo.processInfo.systemUptime, Thread.isMainThread ? "main" : "bg", m)
    s.withCString { _ = write(hgCrashFd, $0, strlen($0)) }
  }

  /// 主线程还活着吗：后台线程每秒问一次，1 秒没应就记一笔
  static func watchMain(seconds: Int) {
    DispatchQueue.global().async {
      for i in 0..<seconds {
        let sem = DispatchSemaphore(value: 0)
        DispatchQueue.main.async { sem.signal() }
        if sem.wait(timeout: .now() + 1) == .timedOut {
          trace("MAIN BLOCKED at +\(i)s")
          sem.wait()
          trace("main back")
        } else {
          Thread.sleep(forTimeInterval: 1)
        }
      }
      trace("watch end")
    }
  }

  static func install() {
    hgCrashFd = open(NSTemporaryDirectory() + "hazel-crash.txt", O_WRONLY | O_CREAT | O_APPEND, 0o644)
    NSSetUncaughtExceptionHandler { e in
      let s = "EXC \(e.name.rawValue) \(e.reason ?? "")\n" + e.callStackSymbols.joined(separator: "\n") + "\n"
      s.withCString { _ = write(hgCrashFd, $0, strlen($0)) }
    }
    VideoOutput.trace = { HGCrash.trace($0) }
    for sig in [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE] {
      signal(sig) { n in
        var d: [UInt8] = [83, 73, 71, 32, UInt8(48 + (n / 10) % 10), UInt8(48 + n % 10), 10]
        _ = write(hgCrashFd, &d, 7)
        let c = backtrace(&hgFrames, 96)
        backtrace_symbols_fd(&hgFrames, c, hgCrashFd)
        signal(n, SIG_DFL)
        raise(n)
      }
    }
  }
}

/// 画中画：正在放片时离开应用（回主屏幕 / 切到别的应用），画面缩成系统小窗接着放。
/// 播放器是自己出图的（mpv），系统的小窗只认它自己的画面层，所以要把每一帧喂给那个层（AVSampleBufferDisplayLayer）。
/// 应用到了后台不能再碰显卡，进小窗前让画面输出换成 CPU 出图（media_kit_video 里的 setSoftware，我们加的），回来再换回去。
/// 画中画那个层的宿主：跟着窗口变大小
final class HGPipHost: UIView {
  override func layoutSubviews() {
    super.layoutSubviews()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.sublayers?.forEach { $0.frame = bounds }
    CATransaction.commit()
  }
}

final class HGPip: NSObject, AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate {
  static let shared = HGPip()
  var onEvent: ((String, Any?) -> Void)?

  private let layer = AVSampleBufferDisplayLayer()
  // 小窗的进度条看的是这个钟：应用那边隔一会儿把位置、片长、速度报过来
  private var dur = 0.0
  private lazy var timebase: CMTimebase? = {
    var tb: CMTimebase?
    CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &tb)
    return tb
  }()

  func time(pos: Double, dur: Double, rate: Double) {
    guard let tb = timebase else { return }
    if layer.controlTimebase == nil { layer.controlTimebase = tb }
    CMTimebaseSetTime(tb, time: CMTime(seconds: pos, preferredTimescale: 600))
    CMTimebaseSetRate(tb, rate: rate)
    if abs(dur - self.dur) > 0.5 {
      self.dur = dur
      if #available(iOS 15.0, *) { controller?.invalidatePlaybackState() }
    }
  }
  private var host: UIView?
  private var controller: AVPictureInPictureController?
  private var armed = false
  private var playing = false
  private var observing = false
  private var loggedUnsupported = false
  private var lastLog = ""

  private var pipActive: Bool { controller?.isPictureInPictureActive ?? false }

  private var audioObserved = false
  /// 诊断：系统对音频会话做了什么（被打断、换了输出、服务重启），连同当时的采样率记下来
  private func observeAudio() {
    if audioObserved { return }
    audioObserved = true
    let nc = NotificationCenter.default, ses = AVAudioSession.sharedInstance()
    let state = { "cat=\(ses.category.rawValue) rate=\(ses.sampleRate) otherAudio=\(ses.isOtherAudioPlaying)" }
    nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
      self?.log("audio interruption type=\(n.userInfo?[AVAudioSessionInterruptionTypeKey] ?? "?") reason=\(n.userInfo?[AVAudioSessionInterruptionReasonKey] ?? "?") opts=\(n.userInfo?[AVAudioSessionInterruptionOptionKey] ?? "?") \(state())")
    }
    nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
      self?.log("audio routeChange reason=\(n.userInfo?[AVAudioSessionRouteChangeReasonKey] ?? "?") \(state())")
    }
    nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
      self?.log("audio mediaServicesWereReset \(state())")
    }
    log("audio now \(state())")
  }

  /// 回到应用后要把出图换回显卡，但换的那一下画面和声音会顿一下（内核要重开画面轨）。
  /// 所以不马上换：等一个本来就会顿的时刻（暂停、拖进度、换片）再换，正放着的就先用 CPU 出图接着放。
  /// 但最多等 2 秒：一直放下去没有这种时刻，整部片都用 CPU 画，手机会发烫
  private(set) var pendingHardware = false {
    didSet {
      if pendingHardware { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.naturalBreak("settled") } }
    }
  }
  func naturalBreak(_ why: String) {
    guard pendingHardware, !pipActive, UIApplication.shared.applicationState == .active else { return }
    pendingHardware = false
    log("hardware now (\(why))")
    VideoOutputManager.shared?.setSoftware(false)
  }

  func set(armed: Bool, playing: Bool) {
    observeAudio()
    self.armed = armed
    self.playing = playing
    if !armed || !playing { naturalBreak(armed ? "paused" : "not playing") }
    guard #available(iOS 15.0, *), AVPictureInPictureController.isPictureInPictureSupported() else {
      if !loggedUnsupported { loggedUnsupported = true; log("not supported here") }
      return
    }
    if armed {
      ensure()
      VideoOutput.frameSink = { [weak self] pb in self?.push(pb) }
    } else if !pipActive {
      VideoOutput.frameSink = nil
    }
    controller?.canStartPictureInPictureAutomaticallyFromInline = armed && playing
    controller?.invalidatePlaybackState()
    let line = "armed=\(armed) playing=\(playing) possible=\(controller?.isPictureInPicturePossible ?? false) cat=\(AVAudioSession.sharedInstance().category.rawValue) layer=\(layer.status.rawValue)"
    if line != lastLog { lastLog = line; NSLog("HGPip: \(line)") }
  }

  @available(iOS 15.0, *)
  private func ensure() {
    if controller != nil { return }
    // 音频会话不在这里动：播放内核自己已经设成了播放类。正在出声的时候再改一次会让它的声音输出停住，
    // 画面跟着声音走，也就卡在开头（真机上“一播就停”）
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    guard let window = scenes.flatMap({ $0.windows }).first(where: { $0.isKeyWindow }) ?? scenes.first?.windows.first else {
      log("no window")
      return
    }
    // 系统要求那个层确实在界面里。放在窗口的最底下、Flutter 画面的后面（被它完全盖住）：
    // 不能加成 Flutter 画面的子视图——子视图是画在它上面的，会多出一份视频叠在界面上
    // 铺满窗口：小窗收回来时系统的动画是朝这个层的位置去的（放在角上的话会往角上缩）
    let v = HGPipHost(frame: window.bounds)
    v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    v.isUserInteractionEnabled = false
    v.backgroundColor = .black
    layer.frame = v.bounds
    layer.videoGravity = .resizeAspect
    v.layer.addSublayer(layer)
    window.insertSubview(v, at: 0)
    host = v
    let c = AVPictureInPictureController(contentSource: .init(sampleBufferDisplayLayer: layer, playbackDelegate: self))
    c.delegate = self
    controller = c
    if !observing {
      observing = true
      let nc = NotificationCenter.default
      // 进后台之前就换好：等系统通知“小窗要开始了”再换可能来不及
      nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
        guard let s = self, s.armed, s.playing else { return }
        s.pendingHardware = false
        VideoOutput.sinkEveryFrame = true
        s.log("resignActive -> software possible=\(s.controller?.isPictureInPicturePossible ?? false) auto=\(s.controller?.canStartPictureInPictureAutomaticallyFromInline ?? false) cat=\(AVAudioSession.sharedInstance().category.rawValue) layer=\(s.layer.status.rawValue) hostInWindow=\(s.host?.window != nil)")
        VideoOutputManager.shared?.setSoftware(true)
        HGCrash.watchMain(seconds: 20)
      }
      nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
        guard let s = self, !s.pipActive else { return }
        VideoOutput.sinkEveryFrame = false
        s.log("becomeActive, hardware pending")
        s.pendingHardware = true
      }
    }
  }

  private func log(_ m: String) {
    NSLog("HGPip: \(m)")
    HGCrash.trace("pip \(m)")
    DispatchQueue.main.async { self.onEvent?("log", "pip \(m)") }
  }

  private func push(_ pb: CVPixelBuffer) {
    var fmt: CMVideoFormatDescription?
    CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescriptionOut: &fmt)
    guard let f = fmt else { return }
    var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
    var sb: CMSampleBuffer?
    CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescription: f, sampleTiming: &timing, sampleBufferOut: &sb)
    guard let buf = sb else { return }
    // 来一帧显示一帧，不按时间戳排队
    if let arr = CMSampleBufferGetSampleAttachmentsArray(buf, createIfNecessary: true), CFArrayGetCount(arr) > 0 {
      let dict = unsafeBitCast(CFArrayGetValueAtIndex(arr, 0), to: CFMutableDictionary.self)
      CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(), Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
    }
    DispatchQueue.main.async {
      if self.layer.status == .failed { self.layer.flush() }
      self.layer.enqueue(buf)
    }
  }

  // ── 小窗的生命周期 ──
  func pictureInPictureControllerWillStartPictureInPicture(_ c: AVPictureInPictureController) {
    VideoOutput.sinkEveryFrame = true
    VideoOutputManager.shared?.setSoftware(true)
    log("willStart")
    onEvent?("pip", true)
  }

  func pictureInPictureControllerDidStartPictureInPicture(_ c: AVPictureInPictureController) {
    log("didStart")
  }

  func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) {
    if UIApplication.shared.applicationState == .active { pendingHardware = true; VideoOutput.sinkEveryFrame = false }
    log("didStop appState=\(UIApplication.shared.applicationState.rawValue) layer=\(layer.status.rawValue) err=\(String(describing: layer.error))")
    onEvent?("pip", false)
    if !armed { VideoOutput.frameSink = nil }
  }

  func pictureInPictureController(_ c: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
    log("failedToStart \(error)")
    onEvent?("pip", false)
  }

  func pictureInPictureController(_ c: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
    done(true)
  }

  // ── 小窗上的播放 / 暂停 ──
  func pictureInPictureController(_ c: AVPictureInPictureController, setPlaying playing: Bool) {
    log("setPlaying \(playing) (was \(self.playing))")
    // 只在小窗开着的时候听它的：别的时候系统也可能来叫一声，照做的话片子会自己停
    if pipActive, playing != self.playing { onEvent?("pipToggle", nil) }
  }

  func pictureInPictureControllerTimeRangeForPlayback(_ c: AVPictureInPictureController) -> CMTimeRange {
    // 知道片长就给进度条和快进快退；不知道（直播、还没读出来）就当没有尽头
    dur > 0
      ? CMTimeRange(start: .zero, duration: CMTime(seconds: dur, preferredTimescale: 600))
      : CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
  }

  func pictureInPictureControllerIsPlaybackPaused(_ c: AVPictureInPictureController) -> Bool { !playing }

  func pictureInPictureController(_ c: AVPictureInPictureController, didTransitionToRenderSize size: CMVideoDimensions) {}

  func pictureInPictureController(_ c: AVPictureInPictureController, skipByInterval interval: CMTime, completion done: @escaping () -> Void) {
    log("skip \(interval.seconds)")
    onEvent?("pipSkip", interval.seconds)
    done()
  }
}

/// 列表缩略图有多宽（像素）：iPad 上是一张张卡片，比 iPhone 的小图大
private let thumbWidth: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 640 : 396

/// 「照片」里的视频：本机视频那一页的列表、缩略图，和点开时能直接读的文件（和安卓 MainActivity 里媒体库那几个方法对应）。
/// 视频只在本机读，不拷贝也不上传；只存在 iCloud 的，点开时才由系统下载。
final class HGPhotos {
  static let shared = HGPhotos()
  private let q = DispatchQueue(label: "hazel.photos", qos: .userInitiated)
  /// 系统把文件的读取权挂在这个对象上：放的时候要留着它
  private var held: [AVAsset] = []
  private var copies: [URL] = []
  private var status: PHAuthorizationStatus { PHPhotoLibrary.authorizationStatus(for: .readWrite) }

  /// 全部视频，新的在前：{videos: [{uri, id, duration 毫秒, date 毫秒}], partial: 只给了一部分}；没有权限是 nil。
  /// 从没问过时 ask 会弹系统的权限框；已经拒绝过的系统不会再弹，带人去设置里开
  func list(ask: Bool, _ done: @escaping (Any?) -> Void) {
    switch status {
    case .authorized, .limited:
      q.async {
        let o = PHFetchOptions()
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        var out: [[String: Any]] = []
        PHAsset.fetchAssets(with: .video, options: o).enumerateObjects { a, _, _ in
          out.append([
            "id": a.localIdentifier, "uri": "ph://" + a.localIdentifier, "duration": Int(a.duration * 1000),
            "date": Int((a.creationDate?.timeIntervalSince1970 ?? 0) * 1000),
          ])
        }
        let r: [String: Any] = ["videos": out, "partial": self.status == .limited]
        DispatchQueue.main.async { done(r) }
      }
    case .notDetermined where ask:
      PHPhotoLibrary.requestAuthorization(for: .readWrite) { s in
        DispatchQueue.main.async { s == .authorized || s == .limited ? self.list(ask: false, done) : done(nil) }
      }
    default:
      if ask, status == .denied, let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
      done(nil)
    }
  }

  /// 只给了一部分的：再挑几部。面板关掉后回来
  func more(_ top: UIViewController, _ done: @escaping () -> Void) {
    PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: top) { _ in DispatchQueue.main.async(execute: done) }
  }

  private func asset(_ uri: String) -> PHAsset? {
    PHAsset.fetchAssets(withLocalIdentifiers: [uri.replacingOccurrences(of: "ph://", with: "")], options: nil).firstObject
  }

  /// 从「照片」里删掉这几部，系统会弹框问。回删掉了的；点了取消是空的，删不了是 nil
  func delete(_ uris: [String], _ done: @escaping ([String]?) -> Void) {
    if uris.isEmpty { return done([]) }
    let ids = uris.map { $0.replacingOccurrences(of: "ph://", with: "") }
    let found = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
    PHPhotoLibrary.shared().performChanges({ PHAssetChangeRequest.deleteAssets(found) }) { ok, e in
      let cancelled = (e as NSError?)?.code == PHPhotosError.userCancelled.rawValue
      if !ok, !cancelled { HGCrash.trace("photos delete failed \((e as NSError?)?.code ?? 0)") }
      DispatchQueue.main.async { done(ok ? uris : cancelled ? [] : nil) }
    }
  }

  private func movie(_ a: PHAsset) -> PHAssetResource? {
    let rs = PHAssetResource.assetResources(for: a)
    return rs.first { $0.type == .fullSizeVideo } ?? rs.first { $0.type == .video }
  }

  /// 列表里的一行：缩略图（JPEG）、文件名、大小。文件名要一部一部问系统，所以滚到哪一行才问哪一行
  func card(_ uri: String, thumb: Bool, _ done: @escaping (Any?) -> Void) {
    q.async {
      guard let a = self.asset(uri) else { return DispatchQueue.main.async { done(nil) } }
      let rs = PHAssetResource.assetResources(for: a)
      var out: [String: Any] = [:]
      if let r = rs.first(where: { $0.type == .video }) ?? rs.first { out["name"] = r.originalFilename }
      if let r = self.movie(a), r.responds(to: NSSelectorFromString("fileSize")), let n = r.value(forKey: "fileSize") as? NSNumber { out["size"] = n.int64Value }
      guard thumb else { return DispatchQueue.main.async { done(out) } }
      let o = PHImageRequestOptions()
      o.deliveryMode = .highQualityFormat
      o.resizeMode = .fast
      o.isNetworkAccessAllowed = true
      PHImageManager.default().requestImage(for: a, targetSize: CGSize(width: thumbWidth, height: thumbWidth * 9 / 16), contentMode: .aspectFill, options: o) { img, _ in
        self.q.async {
          if let d = img?.jpegData(compressionQuality: 0.8) { out["thumb"] = FlutterStandardTypedData(bytes: d) }
          DispatchQueue.main.async { done(out) }
        }
      }
    }
  }

  /// 点开时：换成播放内核能直接打开的文件地址。只存在 iCloud 的，net 为真才下载（开始下载时叫一声 onCloud），否则回 "cloud"；读不了是 nil
  func file(_ uri: String, net: Bool, onCloud: @escaping () -> Void, _ done: @escaping (String?) -> Void) {
    q.async {
      guard let a = self.asset(uri) else { return DispatchQueue.main.async { done(nil) } }
      self.request(a, .current, net, onCloud) { r in DispatchQueue.main.async { done(r) } }
    }
  }

  private func request(_ a: PHAsset, _ version: PHVideoRequestOptionsVersion, _ net: Bool, _ onCloud: @escaping () -> Void, _ done: @escaping (String?) -> Void) {
    let o = PHVideoRequestOptions()
    o.version = version
    o.deliveryMode = .highQualityFormat
    o.isNetworkAccessAllowed = net
    var told = false
    o.progressHandler = { p, _, _, _ in
      DispatchQueue.main.async {
        if !told, p < 1 { told = true; onCloud() }
      }
    }
    PHImageManager.default().requestAVAsset(forVideo: a, options: o) { av, _, info in
      self.q.async {
        if let u = av as? AVURLAsset, u.url.isFileURL {
          let fd = open(u.url.path, O_RDONLY)
          if fd >= 0 {
            close(fd)
            self.held = Array((self.held + [u]).suffix(4))
            return done(URL(fileURLWithPath: u.url.path).absoluteString)
          }
          HGCrash.trace("photos open errno=\(errno), copying")
          return self.copy(a, net, done)
        }
        // 慢动作拼出来的不是一个文件：放原片
        if av != nil, version == .current { return self.request(a, .original, net, onCloud, done) }
        if !net, (info?[PHImageResultIsInCloudKey] as? NSNumber)?.boolValue == true { return done("cloud") }
        HGCrash.trace("photos no file: \((info?[PHImageErrorKey] as? NSError)?.code ?? 0)")
        done(nil)
      }
    }
  }

  /// 系统没让直接读：拷一份到临时目录（只留最近两份：正放的和备着的下一部；已经打开的删了也不影响它放完）
  private func copy(_ a: PHAsset, _ net: Bool, _ done: @escaping (String?) -> Void) {
    guard let r = movie(a) else { return done(nil) }
    let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent("hazel-photos")
    if copies.isEmpty { try? fm.removeItem(at: dir) }  // 上次运行留下的
    while copies.count > 1 { try? fm.removeItem(at: copies.removeFirst()) }
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let to = dir.appendingPathComponent(UUID().uuidString + "-" + r.originalFilename)
    copies.append(to)
    let o = PHAssetResourceRequestOptions()
    o.isNetworkAccessAllowed = net
    PHAssetResourceManager.default().writeData(for: r, toFile: to, options: o) { e in
      if let e = e as NSError? { HGCrash.trace("photos copy failed \(e.domain) \(e.code)") }
      done(e == nil ? to.absoluteString : nil)
    }
  }
}

/// 「文件」App 里的视频：选一个来放；和 App 自己的文件夹（「文件」App 里的「我的 iPhone › Hazel」，
/// 连电脑时在访达里也能往里拖）——放进去的直接列在本机视频页。
/// 自己文件夹里的用 doc:///相对路径 记：App 每次更新，系统都会给这个文件夹换一个绝对路径，照绝对路径记看到哪了会丢
final class HGFiles: NSObject, UIDocumentPickerDelegate {
  static let shared = HGFiles()
  private let q = DispatchQueue(label: "hazel.files", qos: .userInitiated)
  private let home = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].resolvingSymlinksInPath()
  private var done: FlutterResult?
  private var slow: (() -> Void)?
  /// 选来的文件是就地读的，读它的权利要一直拿着；只留最近两个
  private var held: [URL] = []

  /// 片子动辄几个 GB，不进 iCloud 备份。头一回放一份说明进去：空文件夹看着像坏了，也看不出该怎么用
  func prepare() {
    var dir = home, v = URLResourceValues()
    v.isExcludedFromBackup = true
    try? dir.setResourceValues(v)
    let d = UserDefaults.standard
    if d.bool(forKey: "hz_folder_note") { return }
    d.set(true, forKey: "hz_folder_note")
    guard (try? FileManager.default.contentsOfDirectory(atPath: home.path).isEmpty) == true else { return }
    let zh = Locale.preferredLanguages.first?.hasPrefix("zh") == true
    let name = zh ? "把视频放进这个文件夹" : "Put videos in this folder"
    let text = zh
      ? "放进这个文件夹的视频，会直接列在 Hazel 的「本机视频」里。\n\n· 在「文件」App 里：长按视频 → 拷贝，再到这里长按空白处 → 粘贴。\n· 用电脑：连上数据线，在访达（Windows 上用「Apple 设备」）里打开这台设备的「文件」，把视频拖到 Hazel 上。\n\n想看别的文件夹里的视频：选文件时点左上角的返回，或者底部的「浏览」。\n\n这份说明可以删掉。\n"
      : "Videos in this folder are listed in Hazel under “Videos on this device”.\n\n· In the Files app: touch and hold a video → Copy, then touch and hold an empty area here → Paste.\n· From a computer: connect a cable, open this device’s Files in Finder (or Apple Devices on Windows) and drag videos onto Hazel.\n\nVideos in other folders: when choosing a file, tap the back button at the top left, or Browse at the bottom.\n\nYou can delete this note.\n"
    try? text.write(to: home.appendingPathComponent(name + ".txt"), atomically: true, encoding: .utf8)
  }

  func pick(_ top: UIViewController, _ exts: [String], slow: @escaping () -> Void, _ done: @escaping FlutterResult) {
    self.done?(nil)
    self.done = done
    self.slow = slow
    // 不拷贝（asCopy 会把整部片先抄进来）。系统不当成视频的格式按扩展名认，别的文件是灰的
    let types = exts.compactMap { UTType(filenameExtension: $0) }
    let p = UIDocumentPickerViewController(forOpeningContentTypes: [.movie, .video] + types, asCopy: false)
    p.delegate = self
    p.shouldShowFileExtensions = true
    // 头一回从自己的文件夹开始。不指定的话停在「最近使用」：没用过「文件」App 的人看到的是一页空白，目录藏在底下的「浏览」里。
    // 之后系统自己记得上回停在哪个文件夹
    if !UserDefaults.standard.bool(forKey: "hz_picker_seen") {
      UserDefaults.standard.set(true, forKey: "hz_picker_seen")
      p.directoryURL = home
    }
    top.present(p, animated: true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(nil) }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let u = urls.first else { return finish(nil) }
    if let own = mine(u) { return finish(own) }
    if u.startAccessingSecurityScopedResource() { held.append(u) }
    while held.count > 2 { held.removeFirst().stopAccessingSecurityScopedResource() }
    // 还在网盘上的：这么读一下，系统就去下，下完才回来。等得久了说一声
    let tell = DispatchWorkItem { [weak self] in self?.slow?() }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: tell)
    q.async {
      var err: NSError?, at: URL?
      NSFileCoordinator().coordinate(readingItemAt: u, options: .withoutChanges, error: &err) { at = $0 }
      if let e = err { HGCrash.trace("files read failed \(e.domain) \(e.code)") }
      DispatchQueue.main.async {
        tell.cancel()
        self.finish(at?.absoluteString ?? FlutterError(code: "unreadable", message: nil, details: nil))
      }
    }
  }

  private func finish(_ r: Any?) {
    done?(r)
    done = nil
    slow = nil
  }

  /// 在自己文件夹里的，换成 doc:/// 地址
  func mine(_ u: URL) -> String? {
    let p = u.resolvingSymlinksInPath().path, root = home.path + "/"
    guard p.hasPrefix(root) else { return nil }
    var c = URLComponents()
    c.scheme = "doc"
    c.host = ""
    c.path = "/" + p.dropFirst(root.count)
    return c.string
  }

  private func url(_ uri: String) -> URL? {
    guard let p = URLComponents(string: uri)?.path, !p.isEmpty else { return nil }
    return home.appendingPathComponent(String(p.dropFirst()))
  }

  /// 自己文件夹（连子文件夹）里的视频，新放进来的在前
  func list(_ exts: [String], _ done: @escaping ([[String: Any]]) -> Void) {
    q.async {
      let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .addedToDirectoryDateKey, .contentModificationDateKey]
      var out: [[String: Any]] = []
      let all = FileManager.default.enumerator(at: self.home, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
      while let u = all?.nextObject() as? URL {
        guard exts.contains(u.pathExtension.lowercased()), let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true, let uri = self.mine(u) else { continue }
        let folder = u.deletingLastPathComponent().resolvingSymlinksInPath().path
        out.append([
          "id": uri, "uri": uri, "name": u.lastPathComponent, "size": v.fileSize ?? 0, "folder": folder == self.home.path ? "Hazel" : (folder as NSString).lastPathComponent,
          "date": Int(((v.addedToDirectoryDate ?? v.contentModificationDate)?.timeIntervalSince1970 ?? 0) * 1000),
        ])
      }
      out.sort { ($0["date"] as! Int) > ($1["date"] as! Int) }
      DispatchQueue.main.async { done(out) }
    }
  }

  /// 缩略图和片长。系统自己读不了的格式（mkv 这些）没有
  func card(_ uri: String, thumb: Bool, _ done: @escaping (Any?) -> Void) {
    q.async {
      var out: [String: Any] = [:]
      if let u = self.url(uri) {
        out["name"] = u.lastPathComponent
        let a = AVURLAsset(url: u), d = a.duration.seconds
        if d.isFinite, d > 0 { out["duration"] = Int(d * 1000) }
        if thumb, d.isFinite, d > 0 {
          let g = AVAssetImageGenerator(asset: a)
          g.appliesPreferredTrackTransform = true
          g.maximumSize = CGSize(width: thumbWidth, height: thumbWidth)
          if let i = try? g.copyCGImage(at: CMTime(seconds: min(d / 10, 60), preferredTimescale: 600), actualTime: nil), let j = UIImage(cgImage: i).jpegData(compressionQuality: 0.8) {
            out["thumb"] = FlutterStandardTypedData(bytes: j)
          }
        }
      }
      DispatchQueue.main.async { done(out) }
    }
  }

  /// 删掉自己文件夹里的，或者用选择器打开的那个文件；回删掉了的
  func delete(_ uris: [String], _ done: @escaping ([String]) -> Void) {
    q.async {
      let gone = uris.filter { s in
        guard let u = s.hasPrefix("doc:") ? self.url(s) : URL(string: s) else { return false }
        var err: NSError?, ok = false
        NSFileCoordinator().coordinate(writingItemAt: u, options: .forDeleting, error: &err) { at in
          do {
            try FileManager.default.removeItem(at: at)
            ok = true
          } catch { HGCrash.trace("files delete failed \((error as NSError).code)") }
        }
        return ok
      }
      DispatchQueue.main.async { done(gone) }
    }
  }

  func file(_ uri: String) -> String? {
    guard let u = url(uri), FileManager.default.isReadableFile(atPath: u.path) else { return nil }
    return u.absoluteString
  }
}
