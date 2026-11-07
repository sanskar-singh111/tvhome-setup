import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var a11yObserver: NSObjectProtocol?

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
    files.setMethodCallHandler { call, result in
      guard call.method == "reveal", let path = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true)))
    }

    super.awakeFromNib()
  }
}
