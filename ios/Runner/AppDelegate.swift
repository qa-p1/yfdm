import AVFoundation
import Flutter
import UIKit
import WebKit

/// iPhones suspend an app a few seconds after it leaves the screen, and only
/// apps that play sound may go on. While something downloads, this plays
/// silence under whatever else is playing.
final class BackgroundKeeper {
  private var player: AVAudioPlayer?
  private var grace: UIBackgroundTaskIdentifier = .invalid
  private var active = false
  private var away = false

  init() {
    let nc = NotificationCenter.default
    nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
      self?.away = true
      self?.sync()
    }
    nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
      self?.away = false
      self?.sync()
    }
    // A call or alarm stops the player; carry on when it ends.
    nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
      let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
      if raw == AVAudioSession.InterruptionType.ended.rawValue { self?.sync() }
    }
  }

  func set(active: Bool) {
    self.active = active
    sync()
  }

  private func sync() {
    guard active && away else {
      if player != nil {
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
      }
      endGrace()
      return
    }
    if grace == .invalid {
      grace = UIApplication.shared.beginBackgroundTask(withName: "downloads") { [weak self] in self?.endGrace() }
    }
    if player?.isPlaying == true { return }
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, options: [.mixWithOthers])
      try session.setActive(true)
      let p = try AVAudioPlayer(data: BackgroundKeeper.silence)
      p.numberOfLoops = -1
      p.volume = 0
      p.play()
      player = p
    } catch {
      // The half minute of grace still applies.
    }
  }

  private func endGrace() {
    if grace != .invalid { UIApplication.shared.endBackgroundTask(grace) }
    grace = .invalid
  }

  /// One second of nothing, as a WAV file.
  private static let silence: Data = {
    let rate: UInt32 = 8000
    let bytes = rate * 2
    var d = Data()
    func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    d.append(contentsOf: Array("RIFF".utf8)); put(36 + bytes); d.append(contentsOf: Array("WAVEfmt ".utf8))
    put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(rate); put(rate * 2); put(UInt16(2)); put(UInt16(16))
    d.append(contentsOf: Array("data".utf8)); put(bytes); d.append(Data(count: Int(bytes)))
    return d
  }()
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let keeper = BackgroundKeeper()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "YfdmBackground") {
      let channel = FlutterMethodChannel(name: "yfdm/background", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { [weak self] call, result in
        guard call.method == "active", let args = call.arguments as? [String: Any] else {
          result(FlutterMethodNotImplemented)
          return
        }
        self?.keeper.set(active: (args["count"] as? Int ?? 0) > 0)
        result(nil)
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "YfdmCookies") {
      let channel = FlutterMethodChannel(name: "yfdm/cookies", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        guard call.method == "get",
              let args = call.arguments as? [String: Any],
              let url = args["url"] as? String,
              let host = URL(string: url)?.host else {
          result(FlutterMethodNotImplemented)
          return
        }
        let site = host.split(separator: ".").suffix(2).joined(separator: ".")
        // Cookies the in-app sign-in browser holds for this site, for the extractor.
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
          let list: [[String: Any]] = cookies
            .filter { $0.domain.hasSuffix(site) }
            .map { c in [
              "name": c.name,
              "value": c.value,
              "domain": "." + site,
              "path": c.path,
              "secure": c.isSecure,
              "expires": Int(c.expiresDate?.timeIntervalSince1970 ?? 0),
            ] }
          result(list)
        }
      }
    }
  }
}
