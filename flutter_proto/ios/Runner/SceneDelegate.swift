import Flutter
import UIKit

/// 「文件」App 里用 Hazel 打开的视频是就地打开的（不拷进来），读之前要先申请访问权；
/// 地址本身照旧由 app_links 交给 Dart（lib/openfile.dart）。换下一个文件时把上一个的访问权还回去。
class SceneDelegate: FlutterSceneDelegate {
  private var scoped: URL?

  private func access(_ urls: [URL]) {
    for u in urls where u.isFileURL {
      scoped?.stopAccessingSecurityScopedResource()
      scoped = u.startAccessingSecurityScopedResource() ? u : nil
    }
  }

  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
    access(connectionOptions.urlContexts.map { $0.url })
    super.scene(scene, willConnectTo: session, options: connectionOptions)
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    access(URLContexts.map { $0.url })
    super.scene(scene, openURLContexts: URLContexts)
  }
}
