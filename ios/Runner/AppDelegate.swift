import Flutter
import UIKit
import Vision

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
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AttendanceSelfie") {
      let channel = FlutterMethodChannel(name: "promoter_kiosk/selfie",
                                         binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        guard call.method == "hasFace", let bytes = call.arguments as? FlutterStandardTypedData else {
          result(FlutterMethodNotImplemented)
          return
        }
        DispatchQueue.global(qos: .userInitiated).async {
          let request = VNDetectFaceRectanglesRequest()
          let handler = VNImageRequestHandler(data: bytes.data, options: [:])
          do {
            try handler.perform([request])
            let hasFace = !(request.results ?? []).isEmpty
            DispatchQueue.main.async { result(hasFace) }
          } catch {
            DispatchQueue.main.async { result(nil) }
          }
        }
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "InstalledAppVersion") {
      let channel = FlutterMethodChannel(name: "promoter_kiosk/app_updates",
                                         binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        guard call.method == "installedVersion" else {
          result(FlutterMethodNotImplemented)
          return
        }
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String else {
          result(nil)
          return
        }
        result(["version": version, "build": build])
      }
    }
  }
}
