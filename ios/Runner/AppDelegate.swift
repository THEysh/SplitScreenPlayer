import AVFoundation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    configureAudioSession()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    registerUpdaterChannel(with: engineBridge.applicationRegistrar.messenger())
  }

  private func registerUpdaterChannel(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "split_screen_player/updater",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      if call.method == "openUrl",
         let args = call.arguments as? [String: Any],
         let rawUrl = args["url"] as? String,
         let url = URL(string: rawUrl) {
        DispatchQueue.main.async {
          UIApplication.shared.open(url, options: [:]) { opened in
            result(opened)
          }
        }
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// 配置多路音频混音会话，防止 iOS 上多个 libmpv 实例互相抢占音频焦点导致静音
  private func configureAudioSession() {
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
      try session.setActive(true)
    } catch {
      NSLog("SplitScreenPlayer: Failed to configure AVAudioSession: \(error)")
    }
  }
}
