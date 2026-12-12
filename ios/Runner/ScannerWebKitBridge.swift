import Flutter
import UIKit
import WebKit

/// Hosts only the bundled OCR page served by Dart on a tokenized loopback URL.
final class ScannerWebKitBridge: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
  private let channel: FlutterMethodChannel
  private var webView: WKWebView?
  private var page: URL?
  private var operation: [String: Any]?
  private var reply: FlutterResult?
  private var ready = false

  static func register(in registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "RosterBuddyScannerWebKit") else { return }
    let channel = FlutterMethodChannel(name: "roster_buddy/ios_browser_scanner", binaryMessenger: registrar.messenger())
    let bridge = ScannerWebKitBridge(channel: channel)
    channel.setMethodCallHandler { call, result in
      bridge.handle(call, result: result)
    }
  }

  private init(channel: FlutterMethodChannel) { self.channel = channel }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "assetRoot":
      result(Bundle.main.url(forResource: "RosterScanner", withExtension: nil)?.path)
    case "close":
      if page?.absoluteString == call.arguments as? String {
        dispose(error: "Document processing was cancelled.")
      }
      result(nil)
    case "run":
      guard let args = call.arguments as? [String: Any],
            let address = args["url"] as? String, let url = URL(string: address),
            url.scheme == "http", url.host == "127.0.0.1", url.port != nil,
            url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
            url.path.range(of: "^/[0-9a-f]{32}/index\\.html$", options: .regularExpression) != nil,
            let id = args["id"] as? String,
            id.range(of: "^[0-9a-f]{32}$", options: .regularExpression) != nil else {
        result(FlutterError(code: "scanner_request", message: "Invalid document-processing request.", details: nil))
        return
      }
      guard reply == nil else {
        result(FlutterError(code: "scanner_busy", message: "A document scan is already running.", details: nil))
        return
      }
      if page != url { dispose() }
      reply = result
      operation = args.filter { $0.key != "url" }
      if ready {
        evaluate()
      } else {
        loadPage(url)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func loadPage(_ url: URL) {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.userContentController.add(self, name: "rosterOcrProgress")
    let view = WKWebView(frame: CGRect(x: -2, y: -2, width: 1, height: 1), configuration: config)
    view.navigationDelegate = self
    view.isUserInteractionEnabled = false
    view.accessibilityElementsHidden = true
    // Keep the worker attached to the foreground scene while an operation runs.
    let window = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }?.keyWindow
    window?.addSubview(view)
    self.webView = view
    self.page = url
    view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
  }

  private func evaluate() {
    guard let view = webView, let args = operation, let id = args["id"] as? String else { return }
    view.callAsyncJavaScript(
      "return await window.rosterNativeRun(input);",
      arguments: ["input": args],
      in: nil,
      in: .page
    ) { (outcome: Result<Any, Error>) in
      guard self.webView === view, self.operation?["id"] as? String == id else { return }
      let callback = self.reply
      self.reply = nil
      self.operation = nil
      switch outcome {
      case .success(let value):
        if let payload = value as? String {
          callback?(payload)
        } else {
          callback?(FlutterError(code: "scanner_output", message: "The scanner returned no result.", details: nil))
        }
      case .failure:
        callback?(FlutterError(code: "scanner_webkit", message: "The document could not be read. Try a clearer photo or the original file.", details: nil))
      }
    }
  }

  private func dispose(error: String? = nil) {
    let callback = reply
    reply = nil
    operation = nil
    ready = false
    page = nil
    let view = webView
    webView = nil
    view?.stopLoading()
    view?.navigationDelegate = nil
    view?.configuration.userContentController.removeScriptMessageHandler(forName: "rosterOcrProgress")
    view?.removeFromSuperview()
    if let error = error {
      callback?(FlutterError(code: "scanner_closed", message: error, details: nil))
    }
  }

  func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    decisionHandler(navigationAction.targetFrame?.isMainFrame == true && navigationAction.request.url == page ? .allow : .cancel)
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    guard webView === self.webView, webView.url == page else { return }
    ready = true
    evaluate()
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    if webView === self.webView { dispose(error: "The scanner could not start.") }
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    if webView === self.webView { dispose(error: "The scanner could not start.") }
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    if webView === self.webView { dispose(error: "The scanner stopped. Please retry.") }
  }

  func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
    guard message.name == "rosterOcrProgress", message.webView === webView, message.frameInfo.isMainFrame,
          let data = message.body as? [String: Any],
          let id = data["id"] as? String, operation?["id"] as? String == id,
          data["message"] is String, data["fraction"] is NSNumber else { return }
    channel.invokeMethod("progress", arguments: data)
  }
}
