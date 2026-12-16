#if canImport(Flutter)
  import Flutter
#elseif canImport(FlutterMacOS)
  import FlutterMacOS
#endif

public protocol ResizableTextureProtocol: NSObject, FlutterTexture {
  func resize(_ size: CGSize)
  func render(_ size: CGSize)
  /// Hazel：马上放掉出图环境（不等对象被回收——同一个播放器同时只能有一个）。之后 resize / render 什么都不做
  func shutdown()
}
