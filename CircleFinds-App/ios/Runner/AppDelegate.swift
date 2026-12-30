import FirebaseAuth
import FirebaseCore
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  // Mirrors ios/Share Extension/ShareViewController.swift's kUserDefaultsKey
  // and the CUSTOM_GROUP_ID build setting (see ios/Podfile). Share Extensions
  // can't ask iOS to open their containing app (Apple restricts that to Today
  // widgets only), so the extension just saves here and closes; this bridge
  // lets the Dart side (share_intent_service.dart) pull the pending share on
  // its own schedule — once at startup and again on every foreground resume —
  // instead of waiting for an app-open event that will never come.
  private let shareAppGroupId = "group.com.circlefinds.com.app"
  private let shareUserDefaultsKey = "ShareKey"

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private static let remoteNotificationSelector = #selector(
    UIApplicationDelegate.application(_:didReceiveRemoteNotification:fetchCompletionHandler:))

  // FlutterAppDelegate answers respondsToSelector for this method by asking
  // its plugins, ignoring the override below, and with the implicit engine
  // none are asked — so iOS and FirebaseAuth think silent pushes aren't
  // handled at all.
  override func responds(to aSelector: Selector!) -> Bool {
    if aSelector == Self.remoteNotificationSelector { return true }
    return super.responds(to: aSelector)
  }

  // Phone sign-in verifies the app with a silent push, and fails with
  // "notification-not-forwarded" unless that push reaches FirebaseAuth.
  override func application(
    _ application: UIApplication,
    didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    if FirebaseApp.app() != nil && Auth.auth().canHandleNotification(userInfo) {
      completionHandler(.noData)
      return
    }
    if super.responds(to: Self.remoteNotificationSelector) {
      super.application(
        application, didReceiveRemoteNotification: userInfo,
        fetchCompletionHandler: completionHandler)
    } else {
      completionHandler(.noData)
    }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: "circlefinds/share_intent",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self, call.method == "getPendingShare" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(self.consumePendingShare())
    }
  }

  /// Reads and clears the Share Extension's pending payload. Returns a
  /// {"path": String, "type": "url"|"text"} map, or nil if there's nothing
  /// pending.
  private func consumePendingShare() -> [String: Any]? {
    let userDefaults = UserDefaults(suiteName: shareAppGroupId)
    guard
      let data = userDefaults?.data(forKey: shareUserDefaultsKey),
      let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
      let first = items.first
    else {
      return nil
    }
    userDefaults?.removeObject(forKey: shareUserDefaultsKey)
    return first
  }
}
