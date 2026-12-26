import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  /// 访达里「用 Hazel 打开」的视频：交给 Dart（lib/openfile.dart）。hazel:// 链接照旧走 app_links
  override func application(_ application: NSApplication, open urls: [URL]) {
    let files = urls.filter { $0.isFileURL }
    if !files.isEmpty { HazelFiles.shared.opened(files) }
    let rest = urls.filter { !$0.isFileURL }
    if !rest.isEmpty { super.application(application, open: rest) }
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}

/// 原生通道 "hazel/native" 的 macOS 部分：转交「打开方式」送来的文件，用浏览器打开网页，把视频移到废纸篓。
/// 冷启动时文件比 Dart 先到：先攒着，Dart 准备好后用 takeOpened 取走；之后来的直接推 openFile。
final class HazelFiles {
  static let shared = HazelFiles()
  private var channel: FlutterMethodChannel?
  private var pending: [String] = []
  private var ready = false

  func attach(_ messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "hazel/native", binaryMessenger: messenger)
    ch.setMethodCallHandler { [weak self] call, result in
      if call.method == "openUrl" {
        guard let url = URL(string: (call.arguments as? [String: Any])?["url"] as? String ?? "") else { return result(false) }
        return result(NSWorkspace.shared.open(url))
      }
      if call.method == "deleteVideos" {
        let a = call.arguments as? [String: Any]
        let uris = a?["uris"] as? [String] ?? []
        if a?["sure"] as? Bool != true { return result("ask") }
        let gone = uris.filter { s in
          guard let u = URL(string: s), u.isFileURL else { return false }
          return (try? FileManager.default.trashItem(at: u, resultingItemURL: nil)) != nil
        }
        return gone.isEmpty ? result(FlutterError(code: "delete", message: nil, details: nil)) : result(gone)
      }
      guard let self = self, call.method == "takeOpened" else { return result(FlutterMethodNotImplemented) }
      self.ready = true
      result(self.pending)
      self.pending = []
    }
    channel = ch
  }

  func opened(_ urls: [URL]) {
    for u in urls {
      if ready { channel?.invokeMethod("openFile", arguments: u.absoluteString) } else { pending.append(u.absoluteString) }
    }
  }
}
