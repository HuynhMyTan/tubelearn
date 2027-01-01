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
  private var readyForDisplayObservation: NSKeyValueObservation?
  private var pendingCompletion: FlutterResult?
  private var timeoutWork: DispatchWorkItem?
  private var didStartPip = false
  private var startRequested = false
  private var didSeek = false
  private var initialPositionMs: Int64 = 0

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
        self.reportError("PiP is not supported on this device")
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
        self.reportError("Invalid PiP stream URL")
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
      item.preferredForwardBufferDuration = 5.0
      let avPlayer = AVPlayer(playerItem: item)
      avPlayer.allowsExternalPlayback = true
      avPlayer.automaticallyWaitsToMinimizeStalling = false

      let layer = AVPlayerLayer(player: avPlayer)
      layer.videoGravity = .resizeAspect

      guard let keyWindow = self.activeKeyWindow() else {
        self.reportError("Could not find active window for PiP")
        completion(false)
        return
      }

      // Attach a genuinely visible, full-alpha 16:9 host view while buffering
      // so iOS allows AVPictureInPictureController to render and launch cleanly.
      // Once PiP starts, we fade hostView.alpha to 0.0.
      let topInset = keyWindow.safeAreaInsets.top
      let width = keyWindow.bounds.width
      let height = max(90.0, width * 9.0 / 16.0)
      let container = UIView(frame: CGRect(x: 0, y: topInset, width: width, height: height))
      container.backgroundColor = .black
      container.isUserInteractionEnabled = false
      container.alpha = 1.0
      layer.frame = container.bounds
      container.layer.addSublayer(layer)
      keyWindow.addSubview(container)

      guard let pip = AVPictureInPictureController(playerLayer: layer) else {
        container.removeFromSuperview()
        self.reportError("Failed to create AVPictureInPictureController")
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
      self.startRequested = false
      self.didSeek = false
      self.initialPositionMs = positionMs

      avPlayer.play()

      self.statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, _ in
        DispatchQueue.main.async {
          guard let self = self else { return }
          switch observedItem.status {
          case .readyToPlay:
            if !self.didSeek && self.initialPositionMs > 0 {
              self.didSeek = true
              let target = CMTime(value: self.initialPositionMs, timescale: 1000)
              self.player?.seek(
                to: target,
                toleranceBefore: CMTime(seconds: 1.0, preferredTimescale: 1000),
                toleranceAfter: CMTime(seconds: 1.0, preferredTimescale: 1000)
              ) { [weak self] _ in
                DispatchQueue.main.async {
                  self?.player?.play()
                  self?.tryStartPipIfReady()
                }
              }
            } else {
              self.tryStartPipIfReady()
            }
          case .failed:
            let errText = observedItem.error?.localizedDescription ?? "Stream failed to load for PiP"
            self.reportError(errText)
            let wasPending = self.pendingCompletion != nil
            self.finishPending(success: false)
            self.cleanup(notifyFlutter: !wasPending)
          case .unknown:
            break
          @unknown default:
            break
          }
        }
      }

      self.readyForDisplayObservation = layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, _ in
        DispatchQueue.main.async {
          self?.tryStartPipIfReady()
        }
      }

      self.possibleObservation = pip.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] _, _ in
        DispatchQueue.main.async {
          self?.tryStartPipIfReady()
        }
      }

      let timeout = DispatchWorkItem { [weak self] in
        guard let self = self, !self.didStartPip else { return }
        self.reportError("PiP timed out while preparing video")
        self.finishPending(success: false)
        self.cleanup(notifyFlutter: false)
      }
      self.timeoutWork = timeout
      DispatchQueue.main.asyncAfter(deadline: .now() + 10.0, execute: timeout)
    }
  }

  private func tryStartPipIfReady() {
    guard
      !didStartPip,
      !startRequested,
      let item = player?.currentItem,
      let layer = playerLayer,
      let pip = pipController
    else {
      return
    }
    guard item.status == .readyToPlay, layer.isReadyForDisplay, pip.isPictureInPicturePossible else {
      return
    }
    startRequested = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
      guard let self = self, !self.didStartPip, let activePip = self.pipController else { return }
      if activePip.isPictureInPicturePossible {
        activePip.startPictureInPicture()
      } else {
        self.startRequested = false
      }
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

  private func reportError(_ message: String) {
    channel?.invokeMethod("onPipError", arguments: message)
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
    readyForDisplayObservation?.invalidate()
    readyForDisplayObservation = nil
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
    startRequested = false
    didSeek = false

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
    hostView?.alpha = 0.0
    finishPending(success: true)
    channel?.invokeMethod("onPipModeChanged", arguments: true)
  }

  func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    failedToStartPictureInPictureWithError error: Error
  ) {
    reportError(error.localizedDescription)
    let wasPending = pendingCompletion != nil
    finishPending(success: false)
    cleanup(notifyFlutter: !wasPending)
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
