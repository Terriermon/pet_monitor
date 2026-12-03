import AVFoundation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    FlutterMethodChannel(name: "pet_monitor/permissions", binaryMessenger: engineBridge.applicationRegistrar.messenger()).setMethodCallHandler { call, reply in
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
  }
}
