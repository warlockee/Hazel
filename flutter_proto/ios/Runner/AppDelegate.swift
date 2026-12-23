import AVFoundation
import AVKit
import Flutter
import UIKit
import media_kit_video

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    HGCrash.install()
    AVAudioSession.hzKeepActive()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let r = engineBridge.pluginRegistry.registrar(forPlugin: "HGNative") {
      HGNative.shared.attach(r.messenger())
    }
  }
}

/// 原生通道 "hazel/native" 的 iOS 部分：报手机实际朝向（界面锁着竖屏时，横过来自动进全屏）、画中画（见 HGPip）。
/// 别的方法（转屏、震动）在 Dart 里用 Flutter 自带的；安卓专用的（装 APK、旧版数据）Dart 那边不会在 iOS 上调。
final class HGNative {
  static let shared = HGNative()
  private var channel: FlutterMethodChannel?
  private var last = ""

  func attach(_ messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "hazel/native", binaryMessenger: messenger)
    ch.setMethodCallHandler { call, result in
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
          var top = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.windows.first(where: { $0.isKeyWindow }) }).first?.rootViewController
        else { return result(false) }
        while let next = top.presentedViewController { top = next }
        let sheet = UIActivityViewController(activityItems: [HGLink(url)], applicationActivities: nil)
        // iPad 上是从某处弹出来的小窗，要给个位置：屏幕下沿正中（按钮就在那儿）
        sheet.popoverPresentationController?.sourceView = top.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.maxY - 80, width: 1, height: 1)
        sheet.popoverPresentationController?.permittedArrowDirections = .down
        top.present(sheet, animated: true) { result(true) }
      } else if call.method == "openUrl" {
        guard let url = URL(string: (call.arguments as? [String: Any])?["url"] as? String ?? "") else { return result(false) }
        UIApplication.shared.open(url) { result($0) }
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
  /// 所以不马上换：等一个本来就会顿的时刻（暂停、拖进度、换片）再换，正放着的就先用 CPU 出图接着放
  private var pendingHardware = false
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
