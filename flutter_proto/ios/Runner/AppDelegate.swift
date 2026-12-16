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
    default: return  // 平放、倒过来：不算
    }
    if o == last { return }
    last = o
    channel?.invokeMethod("physical", arguments: o)
  }
}

/// 画中画：正在放片时离开应用（回主屏幕 / 切到别的应用），画面缩成系统小窗接着放。
/// 播放器是自己出图的（mpv），系统的小窗只认它自己的画面层，所以要把每一帧喂给那个层（AVSampleBufferDisplayLayer）。
/// 应用到了后台不能再碰显卡，进小窗前让画面输出换成 CPU 出图（media_kit_video 里的 setSoftware，我们加的），回来再换回去。
final class HGPip: NSObject, AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate {
  static let shared = HGPip()
  var onEvent: ((String, Any?) -> Void)?

  private let layer = AVSampleBufferDisplayLayer()
  private var host: UIView?
  private var controller: AVPictureInPictureController?
  private var armed = false
  private var playing = false
  private var observing = false
  private var loggedUnsupported = false
  private var lastLog = ""

  private var pipActive: Bool { controller?.isPictureInPictureActive ?? false }

  func set(armed: Bool, playing: Bool) {
    self.armed = armed
    self.playing = playing
    guard #available(iOS 15.0, *), AVPictureInPictureController.isPictureInPictureSupported() else {
      if !loggedUnsupported { loggedUnsupported = true; NSLog("HGPip: picture in picture not supported here") }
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
    let line = "armed=\(armed) playing=\(playing) possible=\(controller?.isPictureInPicturePossible ?? false)"
    if line != lastLog { lastLog = line; NSLog("HGPip: \(line)") }
  }

  @available(iOS 15.0, *)
  private func ensure() {
    if controller != nil { return }
    // 后台还要出声：播放类的音频会话（Info.plist 里也声明了 audio 后台模式）
    try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    try? AVAudioSession.sharedInstance().setActive(true)
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    guard let root = scenes.flatMap({ $0.windows }).first(where: { $0.isKeyWindow })?.rootViewController?.view
      ?? scenes.first?.windows.first?.rootViewController?.view else { return }
    // 系统要求那个层确实在界面里：垫在 Flutter 画面的下面（被它盖住，看不见）
    let v = UIView(frame: CGRect(x: 0, y: 0, width: root.bounds.width, height: root.bounds.width * 9 / 16))
    v.isUserInteractionEnabled = false
    v.backgroundColor = .black
    layer.frame = v.bounds
    layer.videoGravity = .resizeAspect
    v.layer.addSublayer(layer)
    root.insertSubview(v, at: 0)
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
        VideoOutputManager.shared?.setSoftware(true)
      }
      nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
        guard let s = self, !s.pipActive else { return }
        VideoOutputManager.shared?.setSoftware(false)
      }
    }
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
    VideoOutputManager.shared?.setSoftware(true)
    onEvent?("pip", true)
  }

  func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) {
    if UIApplication.shared.applicationState == .active { VideoOutputManager.shared?.setSoftware(false) }
    onEvent?("pip", false)
    if !armed { VideoOutput.frameSink = nil }
  }

  func pictureInPictureController(_ c: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
    NSLog("HGPip: failed to start: \(error)")
    onEvent?("pip", false)
  }

  func pictureInPictureController(_ c: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
    done(true)
  }

  // ── 小窗上的播放 / 暂停 ──
  func pictureInPictureController(_ c: AVPictureInPictureController, setPlaying playing: Bool) {
    if playing != self.playing { onEvent?("pipToggle", nil) }
  }

  func pictureInPictureControllerTimeRangeForPlayback(_ c: AVPictureInPictureController) -> CMTimeRange {
    // 不给进度条（拖动还是回应用里做）
    CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
  }

  func pictureInPictureControllerIsPlaybackPaused(_ c: AVPictureInPictureController) -> Bool { !playing }

  func pictureInPictureController(_ c: AVPictureInPictureController, didTransitionToRenderSize size: CMVideoDimensions) {}

  func pictureInPictureController(_ c: AVPictureInPictureController, skipByInterval interval: CMTime, completion done: @escaping () -> Void) {
    done()
  }
}
