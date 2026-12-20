import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let rosterPush = RosterPushHandler()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    let result = super.application(application, didFinishLaunchingWithOptions: launchOptions)
    UNUserNotificationCenter.current().delegate = rosterPush
    return result
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    ScannerWebKitBridge.register(in: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "RosterNativePush") {
      rosterPush.connect(registrar.messenger())
    }
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    rosterPush.finishRegistration(deviceToken.map { String(format: "%02x", $0) }.joined())
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    rosterPush.finishRegistration(FlutterError(
      code: "apns_unavailable", message: "Couldn’t register this iPhone for notifications.", details: nil
    ))
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
  }
}

private final class RosterPushHandler: NSObject, FlutterStreamHandler, UNUserNotificationCenterDelegate {
  private var listener: FlutterEventSink?
  private var pendingTap: [String: String]?
  private var registerResult: FlutterResult?
  private var registerTimeout: DispatchWorkItem?
  private let defaults = UserDefaults.standard
  private let userKey = "roster.nativePush.user"
  private let tokenKey = "roster.nativePush.token"

  func connect(_ messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "roster_buddy/native_push", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, reply in
        guard let self = self else { return reply(FlutterMethodNotImplemented) }
        self.handle(call, reply)
      }
    FlutterEventChannel(name: "roster_buddy/native_push_events", binaryMessenger: messenger)
      .setStreamHandler(self)
  }

  private func handle(_ call: FlutterMethodCall, _ reply: @escaping FlutterResult) {
    switch call.method {
    case "status":
      UNUserNotificationCenter.current().getNotificationSettings { settings in
        DispatchQueue.main.async {
          var result: [String: String] = [
            "permission": settings.authorizationStatus == .denied ? "denied" : "available",
            "environment": Bundle.main.object(forInfoDictionaryKey: "RosterAPNSEnvironment") as? String ?? ""
          ]
          result["user"] = self.defaults.string(forKey: self.userKey)
          result["deviceToken"] = self.defaults.string(forKey: self.tokenKey)
          reply(result)
        }
      }
    case "register":
      guard registerResult == nil else {
        return reply(FlutterError(code: "busy", message: "Notification registration is already running.", details: nil))
      }
      registerResult = reply
      let timeout = DispatchWorkItem { [weak self] in
        self?.finishRegistration(FlutterError(
          code: "apns_timeout", message: "Apple didn’t provide a notification token. Try again shortly.", details: nil
        ))
      }
      registerTimeout = timeout
      UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { granted, error in
        DispatchQueue.main.async {
          guard self.registerTimeout === timeout else { return }
          if let _ = error {
            self.finishRegistration(FlutterError(code: "permission", message: "Couldn’t request notification permission.", details: nil))
          } else if granted {
            DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: timeout)
            UIApplication.shared.registerForRemoteNotifications()
          } else {
            self.finishRegistration(nil)
          }
        }
      }
    case "bind":
      guard let args = call.arguments as? [String: String],
            let user = args["user"], UUID(uuidString: user) != nil,
            let token = args["deviceToken"], !token.isEmpty else {
        return reply(FlutterError(code: "invalid", message: "Invalid notification registration.", details: nil))
      }
      defaults.set(user, forKey: userKey)
      defaults.set(token, forKey: tokenKey)
      reply(nil)
    case "unbind":
      defaults.removeObject(forKey: userKey)
      defaults.removeObject(forKey: tokenKey)
      pendingTap = nil
      UIApplication.shared.unregisterForRemoteNotifications()
      UNUserNotificationCenter.current().removeAllDeliveredNotifications()
      finishRegistration(nil)
      reply(nil)
    case "takeTap":
      let tap = pendingTap
      pendingTap = nil
      reply(tap)
    default:
      reply(FlutterMethodNotImplemented)
    }
  }

  func finishRegistration(_ value: Any?) {
    let reply = registerResult
    registerResult = nil
    registerTimeout?.cancel()
    registerTimeout = nil
    reply?(value)
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    listener = events
    if let tap = pendingTap {
      pendingTap = nil
      events(tap)
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    listener = nil
    return nil
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    let user = notification.request.content.userInfo["rosterUser"] as? String
    completionHandler(user != nil && user == defaults.string(forKey: userKey) ? [.banner, .list, .sound] : [])
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let info = response.notification.request.content.userInfo
    DispatchQueue.main.async {
      defer { completionHandler() }
      guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
            let user = info["rosterUser"] as? String, user == self.defaults.string(forKey: self.userKey),
            let route = info["rosterRoute"] as? String else { return }
      let tap = ["user": user, "route": route]
      if let listener = self.listener { listener(tap) } else { self.pendingTap = tap }
    }
  }
}
