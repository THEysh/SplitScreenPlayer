import AVFoundation
import Flutter
import MediaPlayer
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var audioChannel: FlutterMethodChannel?
  private var remoteCommandsRegistered = false

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    configureAudioSession()
    application.beginReceivingRemoteControlEvents()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    registerUpdaterChannel(with: messenger)
    registerAudioChannel(with: messenger)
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

  private func registerAudioChannel(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "split_screen_player/audio",
      binaryMessenger: messenger
    )
    audioChannel = channel
    registerRemoteCommandsIfNeeded()
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "prepareBackgroundAudio":
        let args = call.arguments as? [String: Any]
        let title = (args?["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self?.configureAudioSession()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
          MPMediaItemPropertyTitle: (title?.isEmpty == false ? title! : "SplitScreenPlayer"),
          MPNowPlayingInfoPropertyPlaybackRate: 1.0,
        ]
        result(true)
      case "clearBackgroundAudio":
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// 绑定 iOS 锁屏 / 控制中心播放暂停按钮回调至 Flutter
  private func registerRemoteCommandsIfNeeded() {
    guard !remoteCommandsRegistered else { return }
    remoteCommandsRegistered = true
    let center = MPRemoteCommandCenter.shared()
    center.playCommand.isEnabled = true
    center.pauseCommand.isEnabled = true
    center.togglePlayPauseCommand.isEnabled = true
    center.playCommand.addTarget { [weak self] _ in
      self?.audioChannel?.invokeMethod("onRemoteCommand", arguments: "play")
      return .success
    }
    center.pauseCommand.addTarget { [weak self] _ in
      self?.audioChannel?.invokeMethod("onRemoteCommand", arguments: "pause")
      return .success
    }
    center.togglePlayPauseCommand.addTarget { [weak self] _ in
      self?.audioChannel?.invokeMethod("onRemoteCommand", arguments: "toggle")
      return .success
    }
  }

  /// 配置独占播放会话（同进程多路 libmpv 原生内部混音，移除 .mixWithOthers 以确保 iOS 授予后台播放保活权）
  private func configureAudioSession() {
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, mode: .moviePlayback, options: [])
      try session.setActive(true)
    } catch {
      NSLog("SplitScreenPlayer: Failed to configure AVAudioSession: \(error)")
    }
  }
}
