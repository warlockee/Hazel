#if canImport(Flutter)
  import Flutter
#elseif canImport(FlutterMacOS)
  import FlutterMacOS
#endif
import UIKit

// This class creates and manipulates the different types of FlutterTexture,
// handles resizing, rendering calls, and notify Flutter when a new frame is
// available to render.
//
// To improve the user experience, a worker is used to execute heavy tasks on a
// dedicated thread.
public class VideoOutput: NSObject {
  // Will be called on the main thread
  public typealias TextureUpdateCallback = (Int64, CGSize) -> Void

  private static let isSimulator: Bool = {
    let isSim: Bool
    #if targetEnvironment(simulator)
      isSim = true
    #else
      isSim = false
    #endif
    return isSim
  }()

  /// Hazel：屏幕长边的像素数（建的时候在主线程上取）
  private static var longest: Double = 4096

  private let handle: OpaquePointer
  private let enableHardwareAcceleration: Bool
  private let registry: FlutterTextureRegistry
  private let textureUpdateCallback: TextureUpdateCallback
  private let worker: Worker = .init()
  private var width: Int64?
  private var height: Int64?
  private var texture: ResizableTextureProtocol!
  private var textureId: Int64 = -1
  private var currentSize: CGSize = CGSize.zero
  private var disposed: Bool = false

  // ── Hazel：画中画 ──
  /// 每出一帧就交出去一份（系统小窗要自己喂画面）；没人要时是 nil
  public static var frameSink: ((CVPixelBuffer) -> Void)?
  /// 要进小窗 / 小窗开着：每一帧都送
  public static var sinkEveryFrame = false
  private var lastSunk: TimeInterval = 0
  /// Hazel 诊断：直接落盘的跟踪（见 Runner 的 HGCrash）
  public static var trace: ((String) -> Void)?
  private var traceFrames = 0
  /// 换出图方式后，等内核把画面重新接上再往界面上送（最多等到这个时刻）；0 = 没在等
  private var holdUntil: TimeInterval = 0
  private var holdSkip = 0
  /// Flutter 那边登记的一直是它；里面真正出图的可以换（显卡 ↔ 不用显卡）
  private let proxy = TextureProxy()
  private var software = false

  init(
    handle: Int64,
    configuration: VideoOutputConfiguration,
    registry: FlutterTextureRegistry,
    textureUpdateCallback: @escaping TextureUpdateCallback
  ) {
    let handle = OpaquePointer(bitPattern: Int(handle))
    assert(handle != nil, "handle casting")

    self.handle = handle!
    width = configuration.width
    height = configuration.height
    enableHardwareAcceleration = configuration.enableHardwareAcceleration
    self.registry = registry
    self.textureUpdateCallback = textureUpdateCallback

    super.init()

    let screen = UIScreen.main.nativeBounds.size
    VideoOutput.longest = Double(max(screen.width, screen.height))

    worker.enqueue {
      self._init()
    }
  }

  deinit {
    worker.cancel()

    disposed = true
    disposeTextureId()
  }

  public func setSize(width: Int64?, height: Int64?) {
    worker.enqueue {
      self.width = width
      self.height = height
    }
  }

  private func _init() {
    let enableHardwareAcceleration =
      VideoOutput.isSimulator ? false : enableHardwareAcceleration

    NSLog(
      "VideoOutput: enableHardwareAcceleration: \(enableHardwareAcceleration)"
    )

    if VideoOutput.isSimulator {
      NSLog(
        "VideoOutput: warning: hardware rendering is disabled in the iOS simulator, due to an incompatibility with OpenGL ES"
      )
    }

    software = !enableHardwareAcceleration
    makeTexture()

    DispatchQueue.main.sync { [weak self]() in
      guard let that = self else {
        return
      }
      that.registerTextureId()
    }
  }

  // Must be run on the main thread
  private func registerTextureId() {
    // Textures must be registered on the platform thread.
    textureId = registry.register(proxy)
    // textureUpdateCallback must run on the main thread
    textureUpdateCallback(textureId, CGSize(width: 0, height: 0))
  }

  private func disposeTextureId() {
    let registry_ = self.registry
    let textureId_ = self.textureId
    textureId = -1
    DispatchQueue.main.async {
      // Textures must be unregistered on the platform thread
      registry_.unregisterTexture(textureId_)
    }
  }

  // 在内核出画面的线程上叫的：只排队，别的都不能做
  public func updateCallback() {
    worker.enqueue { [weak self] in
      self?._updateCallback()
    }
  }

  // Hazel：一定要先把这一帧收下（画出来，或者 skipFrame），再去问内核画面多大。原来是先问：内核有时要等这一帧被收走才顾得上回话，
  // 两边互相等，直到它 0.2 秒超时。界面线程这时碰巧也在问内核什么的话就一起卡住——正在放的那一部跟着停 0.2 秒
  //（每次准备下一部、它的第一帧出来时都这样，看着就是「新片刚放起来顿一下」）
  private func _updateCallback() {
    if disposed {
      return
    }
    var drawn = currentSize.width > 0 && holdUntil == 0
    if drawn {
      texture.render(currentSize)
    } else {
      texture.skipFrame()
    }

    let size = videoSize

    if size.width == 0 || size.height == 0 {
      return
    }

    if currentSize != size {
      currentSize = size
      drawn = false

      VideoOutput.trace?("resize \(Int(size.width))x\(Int(size.height)) sw=\(software)")
      texture.resize(size)
      VideoOutput.trace?("resized")
      // Hazel：不等主线程办完（原来是等的）——它可能正等着内核回话，内核又等这个线程来收下一帧
      DispatchQueue.main.async { [weak self] in
        guard let that = self else { return }
        // textureUpdateCallback must run on the main thread
        that.textureUpdateCallback(that.textureId, size)
      }
    }

    if disposed {
      return
    }

    if holdUntil > 0 {
      var ready = ProcessInfo.processInfo.systemUptime > holdUntil
      if !ready, let c = mpv_get_property_string(handle, "vo-configured") {
        ready = String(cString: c) == "yes"
        mpv_free(c)
      }
      if !ready { return }
      // 画面接上后内核画的第一帧还是空的（实测只用了 3 毫秒，后面的才是真画面）：画掉它，不往界面上送
      if holdSkip > 0, ProcessInfo.processInfo.systemUptime <= holdUntil {
        holdSkip -= 1
        if currentSize != videoSize { currentSize = videoSize; texture.resize(videoSize) }
        texture.render(videoSize)
        VideoOutput.trace?("swap: first frame after reconnect dropped")
        return
      }
      holdUntil = 0
      proxy.hold(false)
      VideoOutput.trace?("swap: video back, showing")
    }
    let tr = traceFrames > 0
    if tr { traceFrames -= 1; VideoOutput.trace?("frame: render \(Int(size.width))x\(Int(size.height)) sw=\(software)") }
    if !drawn { texture.render(size) }
    if tr { VideoOutput.trace?("frame: rendered") }
    // 只有正在放的那个播放器往小窗送画面：预先备着的下一部（停在第一帧）重画时不能把自己的画面送过去
    // 平时（应用在前台、没开小窗）每秒只送一帧，让小窗随时能开就行；每帧都送等于系统多合成一份看不见的视频
    let nowT = ProcessInfo.processInfo.systemUptime
    if let sink = VideoOutput.frameSink, VideoOutput.sinkEveryFrame || nowT - lastSunk >= 1 {
      lastSunk = nowT
      var paused: Int32 = 0
      mpv_get_property(handle, "pause", MPV_FORMAT_FLAG, &paused)
      if paused == 0, let pb = texture.copyPixelBuffer() {
        sink(pb.takeRetainedValue())
      }
    }
    if tr { VideoOutput.trace?("frame: sunk") }
    DispatchQueue.main.async { [weak self] in
      guard let that = self else { return }
      // Textures must be marked as available from the main thread
      that.registry.textureFrameAvailable(that.textureId)
    }
    if tr { VideoOutput.trace?("frame: done") }
  }

    private var videoSize: CGSize {
        // fixed size
        if width != nil && height != nil {
            return CGSize(
                width: Double(width!),
                height: Double(height!)
            )
        }
        
        let params = MPVHelpers.getVideoOutParams(handle)
        let size = CGSize(
            width: Double(width ?? (params.rotate == 0 || params.rotate == 180
                                    ? params.dw
                                    : params.dh)),
            height: Double(height ?? (params.rotate == 0 || params.rotate == 180
                                      ? params.dh
                                      : params.dw))
        )
        // Hazel：比屏幕还大的片（4K）按屏幕的长边画就够了：画那么大再由界面缩小，白费显卡，手机发烫
        let k = VideoOutput.longest / max(size.width, size.height, 1)
        return k < 1 ? CGSize(width: (size.width * k / 2).rounded() * 2, height: (size.height * k / 2).rounded() * 2) : size
  }

  private func makeTexture() {
    let update: () -> Void = { [weak self] in self?.updateCallback() }
    texture = software
      ? SafeResizableTexture(TextureSW(handle: handle, updateCallback: update))
      : SafeResizableTexture(TextureHW(handle: handle, updateCallback: update))
    proxy.set(texture)
    currentSize = CGSize.zero  // 下一帧重新建缓冲
  }

  /// 画中画：应用到了后台不能再碰显卡（OpenGL ES 在后台会被系统直接杀掉），进后台前换成 CPU 出图，回来再换回去。
  /// 本来就是 CPU 出图的（模拟器、关了硬件加速）什么都不用做
  public func setSoftware(_ on: Bool) {
    VideoOutput.trace?("setSoftware(\(on)) queued")
    worker.enqueue {
      let want = on || VideoOutput.isSimulator || !self.enableHardwareAcceleration
      VideoOutput.trace?("setSoftware(\(on)) run want=\(want) now=\(self.software) disposed=\(self.disposed)")
      if want == self.software || self.disposed { return }
      self.software = want
      self.traceFrames = 4
      // CPU 出图拿不到留在显卡里的解码结果：解码改成“硬解后拷回内存”，换回来时恢复自动
      mpv_set_property_string(self.handle, "hwdec", want ? "videotoolbox-copy" : "auto")
      // 同一个播放器同时只能有一个出图环境：先放掉旧的，再建新的
      VideoOutput.trace?("swap: hwdec set")
      // 放掉出图环境时，内核会把正在放的画面轨整个关掉（声音照放）。记下是哪一条，新环境建好后重新选上
      var vid = "auto"
      if let c = mpv_get_property_string(self.handle, "vid") {
        let v = String(cString: c)
        mpv_free(c)
        if v != "no" && !v.isEmpty { vid = v }
      }
      self.proxy.hold(true)
      self.holdUntil = ProcessInfo.processInfo.systemUptime + 2
      self.holdSkip = 1
      self.proxy.set(nil)
      self.texture.shutdown()
      self.texture = nil
      VideoOutput.trace?("swap: old texture freed")
      self.makeTexture()
      let r = mpv_set_property_string(self.handle, "vid", vid)
      VideoOutput.trace?("swap: new texture made, vid=\(vid) -> \(r)")
    }
  }
}


/// Hazel：登记给 Flutter 的那张“画”，里面真正出图的对象可以换
public class TextureProxy: NSObject, FlutterTexture {
  private let lock = NSLock()
  private var target: FlutterTexture?
  func set(_ t: FlutterTexture?) {
    lock.lock()
    target = t
    lock.unlock()
  }
  /// 换出图方式的那一小会儿：新的还没出第一帧（内核重开画面时会先画几帧黑的），界面上先留着换之前的最后一帧
  private var last: CVPixelBuffer?
  private var holding = false
  func hold(_ on: Bool) {
    lock.lock()
    holding = on
    lock.unlock()
  }
  public func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    let t = target, h = holding, l = last
    lock.unlock()
    if h, let l = l { return Unmanaged.passRetained(l) }
    guard let pb = t?.copyPixelBuffer() else {
      return l.map { Unmanaged.passRetained($0) }
    }
    lock.lock()
    last = pb.takeUnretainedValue()
    lock.unlock()
    return pb
  }
}
