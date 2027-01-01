import AVFoundation
import AVKit
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var pipChannel: FlutterMethodChannel?
  private var pipManager: NativeIosPipManager?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: "hmtyt/pip",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    self.pipChannel = channel
    let manager = NativeIosPipManager(channel: channel)
    self.pipManager = manager

    channel.setMethodCallHandler { [weak manager] call, result in
      guard let manager = manager else {
        result(false)
        return
      }
      switch call.method {
      case "enterPip":
        guard
          let args = call.arguments as? [String: Any],
          let urlString = args["url"] as? String,
          !urlString.isEmpty
        else {
          result(false)
          return
        }
        let userAgent = args["userAgent"] as? String
        let positionMs = (args["positionMs"] as? NSNumber)?.int64Value ?? 0
        let isLocalFile = (args["isLocalFile"] as? Bool) ?? false
        manager.startPip(
          urlString: urlString,
          userAgent: userAgent,
          positionMs: positionMs,
          isLocalFile: isLocalFile,
          completion: result
        )
      case "stopPip":
        manager.stopPip()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

private final class NativeIosPipManager: NSObject, AVPictureInPictureControllerDelegate {
  private weak var channel: FlutterMethodChannel?
  private var player: AVPlayer?
  private var playerLayer: AVPlayerLayer?
  private var hostView: UIView?
  private var pipController: AVPictureInPictureController?
  private var possibleObservation: NSKeyValueObservation?
  private var statusObservation: NSKeyValueObservation?
  private var pendingCompletion: FlutterResult?
  private var timeoutWork: DispatchWorkItem?
  private var didStartPip = false

  init(channel: FlutterMethodChannel) {
    self.channel = channel
    super.init()
  }

  func startPip(
    urlString: String,
    userAgent: String?,
    positionMs: Int64,
    isLocalFile: Bool,
    completion: @escaping FlutterResult
  ) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else {
        completion(false)
        return
      }
      guard AVPictureInPictureController.isPictureInPictureSupported() else {
        completion(false)
        return
      }

      self.cleanup(notifyFlutter: false)

      let mediaUrl: URL?
      if isLocalFile {
        mediaUrl = URL(fileURLWithPath: urlString)
      } else {
        mediaUrl = URL(string: urlString)
      }
      guard let url = mediaUrl else {
        completion(false)
        return
      }

      do {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .moviePlayback, options: [])
        try session.setActive(true)
      } catch {
        // Continue best-effort; audio_session may already be active.
      }

      var options: [String: Any] = [:]
      if !isLocalFile, let ua = userAgent, !ua.isEmpty {
        if #available(iOS 16.0, *) {
          options[AVURLAssetHTTPUserAgentKey] = ua
        } else {
          options["AVURLAssetHTTPHeaderFieldsKey"] = ["User-Agent": ua]
        }
      }

      let asset = AVURLAsset(url: url, options: options)
      let item = AVPlayerItem(asset: asset)
      let avPlayer = AVPlayer(playerItem: item)
      avPlayer.allowsExternalPlayback = true

      let layer = AVPlayerLayer(player: avPlayer)
      layer.videoGravity = .resizeAspect

      // Attach a tiny 1x1 invisible host view to the active window so UIKit allows PiP.
      guard let keyWindow = self.activeKeyWindow() else {
        completion(false)
        return
      }
      let container = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
      container.backgroundColor = .clear
      container.isUserInteractionEnabled = false
      container.alpha = 0.01
      layer.frame = container.bounds
      container.layer.addSublayer(layer)
      keyWindow.addSubview(container)

      guard let pip = AVPictureInPictureController(playerLayer: layer) else {
        container.removeFromSuperview()
        completion(false)
        return
      }
      pip.delegate = self
      if #available(iOS 14.2, *) {
        pip.canStartPictureInPictureAutomaticallyFromInline = true
      }

      self.player = avPlayer
      self.playerLayer = layer
      self.hostView = container
      self.pipController = pip
      self.pendingCompletion = completion
      self.didStartPip = false

      if positionMs > 0 {
        let target = CMTime(value: positionMs, timescale: 1000)
        avPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
      }
      avPlayer.play()

      self.possibleObservation = pip.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] controller, _ in
        DispatchQueue.main.async {
          guard let self = self, !self.didStartPip else { return }
          if controller.isPictureInPicturePossible {
            controller.startPictureInPicture()
          }
        }
      }

      self.statusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
        DispatchQueue.main.async {
          guard let self = self else { return }
          if observedItem.status == .failed {
            self.finishPending(success: false)
            self.cleanup(notifyFlutter: true)
          }
        }
      }

      let timeout = DispatchWorkItem { [weak self] in
        guard let self = self, !self.didStartPip else { return }
        self.finishPending(success: false)
        self.cleanup(notifyFlutter: false)
      }
      self.timeoutWork = timeout
      DispatchQueue.main.asyncAfter(deadline: .now() + 8.0, execute: timeout)
    }
  }

  func stopPip() {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      if let pip = self.pipController, pip.isPictureInPictureActive {
        pip.stopPictureInPicture()
      } else {
        self.cleanup(notifyFlutter: false)
      }
    }
  }

  private func activeKeyWindow() -> UIWindow? {
    for scene in UIApplication.shared.connectedScenes {
      if let windowScene = scene as? UIWindowScene {
        if let key = windowScene.windows.first(where: { $0.isKeyWindow }) {
          return key
        }
        if let first = windowScene.windows.first {
          return first
        }
      }
    }
    return nil
  }

  private func finishPending(success: Bool) {
    timeoutWork?.cancel()
    timeoutWork = nil
    if let cb = pendingCompletion {
      pendingCompletion = nil
      cb(success)
    }
  }

  private func cleanup(notifyFlutter: Bool) {
    let finalMs: Int64
    let wasPlaying: Bool
    if let p = player {
      let seconds = CMTimeGetSeconds(p.currentTime())
      finalMs = seconds.isFinite && seconds > 0 ? Int64(seconds * 1000.0) : 0
      wasPlaying = p.rate > 0
      p.pause()
      p.replaceCurrentItem(with: nil)
    } else {
      finalMs = 0
      wasPlaying = false
    }

    possibleObservation?.invalidate()
    possibleObservation = nil
    statusObservation?.invalidate()
    statusObservation = nil
    timeoutWork?.cancel()
    timeoutWork = nil

    pipController?.delegate = nil
    pipController = nil
    playerLayer?.removeFromSuperlayer()
    playerLayer = nil
    hostView?.removeFromSuperview()
    hostView = nil
    player = nil
    didStartPip = false

    if notifyFlutter {
      channel?.invokeMethod("onIosPipClosed", arguments: [
        "positionMs": finalMs,
        "playing": wasPlaying,
      ])
    }
  }

  // MARK: - AVPictureInPictureControllerDelegate

  func pictureInPictureControllerDidStartPictureInPicture(
    _ pictureInPictureController: AVPictureInPictureController
  ) {
    didStartPip = true
    finishPending(success: true)
    channel?.invokeMethod("onPipModeChanged", arguments: true)
  }

  func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    failedToStartPictureInPictureWithError error: Error
  ) {
    finishPending(success: false)
    cleanup(notifyFlutter: true)
  }

  func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
  ) {
    completionHandler(true)
  }

  func pictureInPictureControllerDidStopPictureInPicture(
    _ pictureInPictureController: AVPictureInPictureController
  ) {
    cleanup(notifyFlutter: true)
  }
}
