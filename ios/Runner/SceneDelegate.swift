import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)

    let integration = CampusHubIOSIntegration.shared
    for context in connectionOptions.urlContexts {
      integration.acceptDeepLink(context.url)
    }
    if let shortcutItem = connectionOptions.shortcutItem {
      integration.acceptShortcut(shortcutItem)
    }
  }

  override func scene(
    _ scene: UIScene,
    openURLContexts URLContexts: Set<UIOpenURLContext>
  ) {
    super.scene(scene, openURLContexts: URLContexts)
    let integration = CampusHubIOSIntegration.shared
    for context in URLContexts {
      integration.acceptDeepLink(context.url)
    }
  }

  override func windowScene(
    _ windowScene: UIWindowScene,
    performActionFor shortcutItem: UIApplicationShortcutItem,
    completionHandler: @escaping (Bool) -> Void
  ) {
    if CampusHubIOSIntegration.shared.acceptShortcut(shortcutItem) {
      completionHandler(true)
      return
    }
    super.windowScene(
      windowScene,
      performActionFor: shortcutItem,
      completionHandler: completionHandler
    )
  }
}
