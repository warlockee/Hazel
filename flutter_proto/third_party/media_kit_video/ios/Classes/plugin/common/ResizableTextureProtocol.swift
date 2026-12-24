#if canImport(Flutter)
  import Flutter
#elseif canImport(FlutterMacOS)
  import FlutterMacOS
#endif

public protocol ResizableTextureProtocol: NSObject, FlutterTexture {
  func resize(_ size: CGSize)
  func render(_ size: CGSize)
  /// Hazel：先把内核画好的这一帧收下，不画。内核最多等 0.2 秒让人来收，等的时候问它什么都不回（见 VideoOutput._updateCallback）
  func skipFrame()  // 不能叫 take：可选值自带一个同名的，会把变量清空
  /// Hazel：马上放掉出图环境（不等对象被回收——同一个播放器同时只能有一个）。之后 resize / render 什么都不做
  func shutdown()
}
