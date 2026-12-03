import AVFoundation
import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    FlutterMethodChannel(name: "pet_monitor/permissions", binaryMessenger: flutterViewController.engine.binaryMessenger).setMethodCallHandler { call, reply in
      let devices: [(AVMediaType, String)] = [(.video, "摄像头"), (.audio, "麦克风")]
      func check(_ index: Int) {
        if index == devices.count {
          reply(devices.filter { AVCaptureDevice.authorizationStatus(for: $0.0) != .authorized }.map { $0.1 })
        } else if call.method == "request" && AVCaptureDevice.authorizationStatus(for: devices[index].0) == .notDetermined {
          AVCaptureDevice.requestAccess(for: devices[index].0) { _ in DispatchQueue.main.async { check(index + 1) } }
        } else { check(index + 1) }
      }
      check(0)
    }

    super.awakeFromNib()
  }
}
