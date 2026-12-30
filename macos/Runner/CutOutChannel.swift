import Cocoa
import FlutterMacOS

/// The Dart side's way to the cut-outs (lib/platform/cut_out.dart). Vision works on its own queue, never the main
/// thread; answers go back on the main thread, as Flutter wants. Before macOS 14 Vision can't lift subjects:
/// `available` says no and the app doesn't offer it.
final class CutOutChannel {
  private let channel: FlutterMethodChannel
  private let queue = DispatchQueue(label: "tvsetup.cutout", qos: .userInitiated)

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "tvsetup/cutout", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      guard #available(macOS 14.0, *) else {
        return result(call.method == "available" ? false : FlutterMethodNotImplemented)
      }
      self.handle(call, result)
    }
  }

  @available(macOS 14.0, *)
  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    func bytes(_ key: String) -> Data? { (args[key] as? FlutterStandardTypedData)?.data }

    switch call.method {
    case "available":
      result(true)
    case "find":
      let pictures = (args["pictures"] as? [FlutterStandardTypedData] ?? []).map(\.data)
      let lead = bytes("lead")
      let run = args["run"] as? Int ?? 0
      work(result) {
        try CutOut.find(pictures, lead: lead) { done in
          DispatchQueue.main.async { self.channel.invokeMethod("progress", arguments: ["run": run, "done": done]) }
        }.map { f -> [String: Any] in
          [
            "index": f.index, "png": FlutterStandardTypedData(bytes: f.png), "color": f.color, "reason": f.reason,
            "face": [f.face.top, f.face.height, f.face.centerX],
          ]
        }
      }
    case "render":
      guard let figure = bytes("figure"), let height = args["height"] as? Int, let rows = args["rows"] as? Int,
        height > 0, height <= 2160, rows > 0
      else { return result(FlutterError(code: "arguments", message: nil, details: nil)) }
      work(result) {
        let made = try CutOut.render(figure, height: height, rows: rows)
        return ["png": FlutterStandardTypedData(bytes: made.png), "glow": FlutterStandardTypedData(bytes: made.glow)]
      }
    case "scene":
      guard let picture = bytes("picture") else { return result(FlutterError(code: "arguments", message: nil, details: nil)) }
      work(result) {
        guard let image = CutOut.load(picture), let scene = CutOut.scene(image) else { throw CutOut.Failure.picture }
        return FlutterStandardTypedData(bytes: try CutOut.jpeg(scene))
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Runs [job] on the queue and answers on the main thread; an error goes back as its name only.
  private func work(_ result: @escaping FlutterResult, _ job: @escaping () throws -> Any) {
    queue.async {
      let answer: Any
      do { answer = try autoreleasepool { try job() } } catch {
        answer = FlutterError(code: "\(error)".prefix(40).description, message: nil, details: nil)
      }
      DispatchQueue.main.async { result(answer) }
    }
  }
}
