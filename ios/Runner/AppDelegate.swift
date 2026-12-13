import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let integration = CampusHubIOSIntegration.shared
  private var calendarSyncChannelHandler: CalendarSyncChannelHandler?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if let url = launchOptions?[.url] as? URL {
      integration.acceptDeepLink(url)
    }

    if let shortcutItem = launchOptions?[.shortcutItem] as? UIApplicationShortcutItem {
      integration.acceptShortcut(shortcutItem)
    }

    return super.application(
      application,
      didFinishLaunchingWithOptions: launchOptions
    )
  }

  func didInitializeImplicitFlutterEngine(
    _ engineBridge: FlutterImplicitEngineBridge
  ) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    if let registrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "CampusHubIOSIntegration"
    ) {
      let messenger = registrar.messenger()
      integration.register(with: messenger)
      calendarSyncChannelHandler = CalendarSyncChannelHandler(
        messenger: messenger
      )
      WidgetChannelHandler.register(with: messenger)
    }
  }

  override func application(
    _ application: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    if integration.acceptDeepLink(url) {
      return true
    }

    return super.application(
      application,
      open: url,
      options: options
    )
  }
}

final class CampusHubIOSIntegration {
  static let shared = CampusHubIOSIntegration()

  private var deepLinkChannel: FlutterMethodChannel?
  private var shortcutChannel: FlutterMethodChannel?
  private var wechatChannel: FlutterMethodChannel?
  private var systemSettingsChannel: FlutterMethodChannel?

  private var pendingDeepLink: String?
  private var pendingShortcutAction: String?

  private var initialDeepLinkConsumed = false
  private var initialShortcutConsumed = false

  private init() {}

  func register(with messenger: FlutterBinaryMessenger) {
    guard deepLinkChannel == nil else {
      return
    }

    let deepLink = FlutterMethodChannel(
      name: "edu.zjxu.jxucampushub/deeplink",
      binaryMessenger: messenger
    )
    let shortcut = FlutterMethodChannel(
      name: "edu.zjxu.jxucampushub/shortcut",
      binaryMessenger: messenger
    )
    let wechat = FlutterMethodChannel(
      name: "edu.zjxu.jxucampushub/wechat",
      binaryMessenger: messenger
    )
    let systemSettings = FlutterMethodChannel(
      name: "edu.zjxu.jxucampushub/system_settings",
      binaryMessenger: messenger
    )

    deepLink.setMethodCallHandler { [weak self] call, result in
      self?.handleDeepLink(call, result: result)
    }
    shortcut.setMethodCallHandler { [weak self] call, result in
      self?.handleShortcut(call, result: result)
    }
    wechat.setMethodCallHandler { [weak self] call, result in
      self?.handleWechat(call, result: result)
    }
    systemSettings.setMethodCallHandler { [weak self] call, result in
      self?.handleSystemSettings(call, result: result)
    }

    deepLinkChannel = deepLink
    shortcutChannel = shortcut
    wechatChannel = wechat
    systemSettingsChannel = systemSettings
  }

  @discardableResult
  func acceptDeepLink(_ url: URL) -> Bool {
    guard url.scheme?.lowercased() == "jxucampushub" else {
      return false
    }

    let rawValue = url.absoluteString
    if initialDeepLinkConsumed, let channel = deepLinkChannel {
      channel.invokeMethod("onDeepLinkAction", arguments: rawValue)
    } else {
      pendingDeepLink = rawValue
    }
    return true
  }

  @discardableResult
  func acceptShortcut(_ shortcutItem: UIApplicationShortcutItem) -> Bool {
    let action = shortcutItem.type.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !action.isEmpty else {
      return false
    }

    if initialShortcutConsumed, let channel = shortcutChannel {
      channel.invokeMethod("onShortcutAction", arguments: action)
    } else {
      pendingShortcutAction = action
    }
    return true
  }

  private func handleDeepLink(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    switch call.method {
    case "consumeInitialDeepLink":
      let initialValue = pendingDeepLink
      pendingDeepLink = nil
      initialDeepLinkConsumed = true
      result(initialValue)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func handleShortcut(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    switch call.method {
    case "consumeInitialShortcutAction":
      let initialValue = pendingShortcutAction
      pendingShortcutAction = nil
      initialShortcutConsumed = true
      result(initialValue)
    case "syncDynamicShortcuts":
      syncDynamicShortcuts(call.arguments, result: result)
    case "requestPinnedShortcut",
         "requestCampusCardPaymentShortcut",
         "requestShuatiShortcut":
      result("unsupported")
    case "openShortcutPermissionSettings":
      result(false)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func syncDynamicShortcuts(
    _ arguments: Any?,
    result: @escaping FlutterResult
  ) {
    guard let arguments = arguments as? [String: Any],
          let ids = arguments["ids"] as? [String],
          let titles = arguments["titles"] as? [String] else {
      result(false)
      return
    }

    DispatchQueue.main.async {
      var seen = Set<String>()
      var items: [UIApplicationShortcutItem] = []

      for index in 0..<min(ids.count, titles.count) {
        let actionId = ids[index].trimmingCharacters(in: .whitespacesAndNewlines)
        let title = titles[index].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !actionId.isEmpty, !seen.contains(actionId) else {
          continue
        }
        seen.insert(actionId)
        items.append(
          UIApplicationShortcutItem(
            type: actionId,
            localizedTitle: title.isEmpty ? actionId : title
          )
        )
        if items.count == 4 {
          break
        }
      }

      UIApplication.shared.shortcutItems = items
      result(true)
    }
  }

  private func handleWechat(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    switch call.method {
    case "openUrlInWeChat":
      guard let url = call.arguments as? String else {
        result(wechatResult(status: "unsupported_url", sanitizedUrl: "", detail: "missing URL"))
        return
      }
      openWeChat(urlString: url, result: result)
    case "openWeChatApp":
      openWeChat(urlString: nil, result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func openWeChat(
    urlString: String?,
    result: @escaping FlutterResult
  ) {
    let sanitizedUrl = urlString ?? ""

    if let urlString {
      guard let url = URL(string: urlString),
            let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https" || scheme == "weixin" else {
        result(wechatResult(
          status: "unsupported_url",
          sanitizedUrl: sanitizedUrl,
          detail: "unsupported URL scheme"
        ))
        return
      }
    }

    let wechatURL = URL(string: "weixin://")!
    DispatchQueue.main.async {
      guard UIApplication.shared.canOpenURL(wechatURL) else {
        result(self.wechatResult(
          status: "not_installed",
          sanitizedUrl: sanitizedUrl,
          detail: "weixin:// cannot be opened"
        ))
        return
      }

      UIApplication.shared.open(wechatURL, options: [:]) { opened in
        result(self.wechatResult(
          status: opened ? "launched" : "launch_failed",
          sanitizedUrl: sanitizedUrl,
          route: "open_wechat",
          detail: opened
            ? "UIApplication.open accepted the request"
            : "UIApplication.open rejected the request"
        ))
      }
    }
  }

  private func wechatResult(
    status: String,
    sanitizedUrl: String,
    route: String? = nil,
    detail: String? = nil
  ) -> [String: Any] {
    var value: [String: Any] = [
      "status": status,
      "sanitizedUrl": sanitizedUrl,
    ]
    if let route { value["route"] = route }
    if let detail { value["detail"] = detail }
    return value
  }

  private func handleSystemSettings(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    switch call.method {
    case "open":
      openSystemSettings(result: result)
    case "getStatus":
      readNotificationStatus(result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func openSystemSettings(result: @escaping FlutterResult) {
    guard let url = URL(string: UIApplication.openSettingsURLString) else {
      result("unavailable")
      return
    }
    DispatchQueue.main.async {
      UIApplication.shared.open(url, options: [:]) { opened in
        result(opened ? "appDetails" : "unavailable")
      }
    }
  }

  private func readNotificationStatus(result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().getNotificationSettings { settings in
      let enabled: Bool
      switch settings.authorizationStatus {
      case .authorized, .provisional:
        enabled = true
      default:
        enabled = false
      }
      result([
        "available": true,
        "notificationsEnabled": enabled,
        "exactAlarmsAllowed": NSNull(),
        "ignoringBatteryOptimizations": NSNull(),
        "isXiaomiFamily": false,
        "vendorFamily": "generic",
      ])
    }
  }
}
