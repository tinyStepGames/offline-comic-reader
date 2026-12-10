import AVFAudio
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  // ios-site-player-audio-v1
  private var sitePlayerAudioChannel: FlutterMethodChannel?
  private var sitePlayerAudioOwners = Set<String>()
  private var sitePlayerAudioOriginal: (
    category: AVAudioSession.Category,
    mode: AVAudioSession.Mode,
    options: AVAudioSession.CategoryOptions
  )?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: "offline_reader/site_player_ios_audio",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )

    sitePlayerAudioChannel = channel

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterError(
          code: "UNAVAILABLE",
          message: "Player audio handler is unavailable.",
          details: nil
        ))
        return
      }

      self.handleSitePlayerAudio(call, result: result)
    }
  }

  private func handleSitePlayerAudio(
    _ call: FlutterMethodCall,
    result: FlutterResult
  ) {
    guard call.method == "prepare" || call.method == "release" else {
      result(FlutterMethodNotImplemented)
      return
    }

    guard
      let arguments = call.arguments as? [String: Any],
      let owner = arguments["owner"] as? String,
      !owner.isEmpty,
      owner.count <= 128
    else {
      result(FlutterError(
        code: "INVALID_ARGUMENT",
        message: "A valid player owner is required.",
        details: nil
      ))
      return
    }

    let session = AVAudioSession.sharedInstance()

    do {
      if call.method == "prepare" {
        if sitePlayerAudioOwners.contains(owner) {
          result(true)
          return
        }

        if sitePlayerAudioOwners.isEmpty {
          let original = (
            category: session.category,
            mode: session.mode,
            options: session.categoryOptions
          )

          try session.setCategory(.playback, mode: .moviePlayback, options: [])
          sitePlayerAudioOriginal = original
        }

        sitePlayerAudioOwners.insert(owner)
        result(true)
        return
      }

      guard sitePlayerAudioOwners.contains(owner) else {
        result(true)
        return
      }

      if sitePlayerAudioOwners.count == 1 {
        if let original = sitePlayerAudioOriginal {
          // 他の再生機能が設定を変更済みなら、その設定を上書きしない。
          if session.category == .playback &&
              session.mode == .moviePlayback &&
              session.categoryOptions.isEmpty {
            try session.setCategory(
              original.category,
              mode: original.mode,
              options: original.options
            )
          }
        }

        sitePlayerAudioOriginal = nil
      }

      sitePlayerAudioOwners.remove(owner)

      // setActiveは呼ばず、再生の開始・停止はWebKitに任せる。
      result(true)
    } catch {
      result(FlutterError(
        code: "AUDIO_SESSION",
        message: "Could not configure the player audio session.",
        details: nil
      ))
    }
  }
}
