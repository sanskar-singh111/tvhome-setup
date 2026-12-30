import Cocoa
import FlutterMacOS
import IOKit.ps

class MainFlutterWindow: NSWindow {
  private var a11yObserver: NSObjectProtocol?
  private var powerObserver: NSObjectProtocol?
  private var powerTimer: Timer?
  private var cutOuts: CutOutChannel?

  /// Low Power Mode, and the internal battery's charge in percent (nil without a battery), for lib/platform/power.dart.
  private static func powerState() -> [String: Any] {
    var state: [String: Any] = ["lowPower": false]
    if #available(macOS 12.0, *) {
      state["lowPower"] = ProcessInfo.processInfo.isLowPowerModeEnabled
    }
    if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
      let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
    {
      for source in list {
        guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
          d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
          let current = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0
        else { continue }
        state["battery"] = current * 100 / max
      }
    }
    return state
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.minSize = NSSize(width: 960, height: 640)
    self.titlebarAppearsTransparent = true
    self.titleVisibility = .hidden
    self.styleMask.insert(.fullSizeContentView)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // Reduced motion and reduced transparency for the Dart side (lib/ui/a11y.dart): read on request, and sent again
    // whenever the person changes them in System Settings > Accessibility > Display.
    let channel = FlutterMethodChannel(
      name: "tvsetup/a11y", binaryMessenger: flutterViewController.engine.binaryMessenger)
    let current: () -> [String: Bool] = {
      let ws = NSWorkspace.shared
      return [
        "reduceMotion": ws.accessibilityDisplayShouldReduceMotion,
        "reduceTransparency": ws.accessibilityDisplayShouldReduceTransparency,
      ]
    }
    channel.setMethodCallHandler { call, result in
      if call.method == "read" { result(current()) } else { result(FlutterMethodNotImplemented) }
    }
    a11yObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
    ) { _ in
      channel.invokeMethod("changed", arguments: current())
    }

    // Opens a folder of the app's own (the backups) in Finder, for the Dart side (lib/platform/reveal.dart).
    let files = FlutterMethodChannel(
      name: "tvsetup/files", binaryMessenger: flutterViewController.engine.binaryMessenger)
    // openLink: the person's browser (lib/platform/open_link.dart), for TMDB's sign-in page and this app's own releases
    // on GitHub only.
    files.setMethodCallHandler { call, result in
      if call.method == "openLink", let text = call.arguments as? String, let url = URL(string: text),
        url.scheme == "https",
        url.host == "www.themoviedb.org"
          || (url.host == "github.com" && url.user == nil && url.port == nil && url.query == nil
            && url.path.range(
              of: "^/sanskar-singh111/tvhome-setup/releases/tag/v[0-9.]{1,32}$", options: .regularExpression) != nil)
      {
        result(NSWorkspace.shared.open(url))
        return
      }
      guard call.method == "reveal", let path = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true)))
    }

    // Power: read on request, and sent again when Low Power Mode changes and once a minute for the battery level.
    let power = FlutterMethodChannel(
      name: "tvsetup/power", binaryMessenger: flutterViewController.engine.binaryMessenger)
    power.setMethodCallHandler { call, result in
      if call.method == "read" { result(MainFlutterWindow.powerState()) } else { result(FlutterMethodNotImplemented) }
    }
    if #available(macOS 12.0, *) {
      powerObserver = NotificationCenter.default.addObserver(
        forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main
      ) { _ in
        power.invokeMethod("changed", arguments: MainFlutterWindow.powerState())
      }
    }
    powerTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
      power.invokeMethod("changed", arguments: MainFlutterWindow.powerState())
    }

    cutOuts = CutOutChannel(messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}
