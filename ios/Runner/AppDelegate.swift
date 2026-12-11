import Flutter
import ImageIO
import UIKit
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private static weak var shared: AppDelegate?
  private var incomingFilesChannel: FlutterMethodChannel?
  /// Paths opened before the Flutter engine/channel was ready.
  private var pendingIncomingPaths: [String] = []
  /// Keeps FTP / card copies running for a while after the user switches
  /// apps (iOS gives roughly 30 s, sometimes more).
  private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    AppDelegate.shared = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    CardVolumePicker.shared.register(messenger: messenger)
    CameraIngest.shared.register(messenger: messenger)
    CloudFolder.shared.register(messenger: messenger)
    FTPLiveActivity.shared.register(messenger: messenger)
    VoicePickPlugin.register(messenger: messenger)
    ScaledImageDecoder.register(messenger: messenger)
    let channel = FlutterMethodChannel(
      name: "caption_writer/incoming_files",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterMethodNotImplemented)
        return
      }
      if call.method == "getPending" {
        let paths = self.pendingIncomingPaths
        self.pendingIncomingPaths.removeAll()
        result(paths)
        return
      }
      result(FlutterMethodNotImplemented)
    }
    incomingFilesChannel = channel
    flushPendingIncomingFiles()

    let backgroundChannel = FlutterMethodChannel(
      name: "caption_writer/background_task",
      binaryMessenger: messenger
    )
    backgroundChannel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "begin":
        self.beginBackgroundWork()
        result(nil)
      case "end":
        self.endBackgroundWork()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    // User-assigned device name (needs Runner.entitlements capability).
    let deviceChannel = FlutterMethodChannel(
      name: "caption_writer/device_info",
      binaryMessenger: messenger
    )
    deviceChannel.setMethodCallHandler { call, result in
      if call.method == "getUserDeviceName" {
        result(UIDevice.current.name)
        return
      }
      result(FlutterMethodNotImplemented)
    }
  }

  private func beginBackgroundWork() {
    guard backgroundTask == .invalid else { return }
    backgroundTask = UIApplication.shared.beginBackgroundTask(
      withName: "FloFile FTP"
    ) { [weak self] in
      // Time is up: iOS suspends the app. Uploads resume (and retry) when
      // the user comes back.
      self?.endBackgroundWork()
    }
  }

  private func endBackgroundWork() {
    guard backgroundTask != .invalid else { return }
    UIApplication.shared.endBackgroundTask(backgroundTask)
    backgroundTask = .invalid
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    if IncomingFileImporter.handle(url: url) {
      return true
    }
    return super.application(app, open: url, options: options)
  }

  fileprivate static func deliverIncomingPaths(_ paths: [String]) {
    shared?.deliver(paths)
  }

  private func deliver(_ paths: [String]) {
    guard !paths.isEmpty else { return }
    guard let channel = incomingFilesChannel else {
      pendingIncomingPaths.append(contentsOf: paths)
      return
    }
    channel.invokeMethod("openFiles", arguments: paths)
  }

  private func flushPendingIncomingFiles() {
    guard let channel = incomingFilesChannel, !pendingIncomingPaths.isEmpty else {
      return
    }
    let paths = pendingIncomingPaths
    pendingIncomingPaths.removeAll()
    channel.invokeMethod("openFiles", arguments: paths)
  }
}

/// Copies AirDrop / Open-in image URLs into Documents/Incoming and notifies Dart.
enum IncomingFileImporter {
  @discardableResult
  static func handle(url: URL) -> Bool {
    guard isSupportedImageURL(url) else { return false }

    let accessed = url.startAccessingSecurityScopedResource()
    defer {
      if accessed {
        url.stopAccessingSecurityScopedResource()
      }
    }

    do {
      let dest = try copyIncomingFile(from: url)
      AppDelegate.deliverIncomingPaths([dest.path])
      return true
    } catch {
      NSLog("IncomingFiles: failed to copy \(url.lastPathComponent): \(error)")
      return false
    }
  }

  static func handle(urls: [URL]) {
    var paths: [String] = []
    for url in urls {
      guard isSupportedImageURL(url) else { continue }
      let accessed = url.startAccessingSecurityScopedResource()
      defer {
        if accessed {
          url.stopAccessingSecurityScopedResource()
        }
      }
      do {
        let dest = try copyIncomingFile(from: url)
        paths.append(dest.path)
      } catch {
        NSLog("IncomingFiles: failed to copy \(url.lastPathComponent): \(error)")
      }
    }
    if !paths.isEmpty {
      AppDelegate.deliverIncomingPaths(paths)
    }
  }

  private static func isSupportedImageURL(_ url: URL) -> Bool {
    let ext = url.pathExtension.lowercased()
    return ["jpg", "jpeg", "png", "tif", "tiff"].contains(ext)
  }

  private static func copyIncomingFile(from url: URL) throws -> URL {
    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
    let inbox = docs.appendingPathComponent("Incoming", isDirectory: true)
    try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)

    var dest = inbox.appendingPathComponent(url.lastPathComponent)
    if FileManager.default.fileExists(atPath: dest.path) {
      let stamp = Int(Date().timeIntervalSince1970)
      let base = dest.deletingPathExtension().lastPathComponent
      let ext = dest.pathExtension
      dest = inbox.appendingPathComponent("\(base)-\(stamp).\(ext)")
    }

    if FileManager.default.fileExists(atPath: dest.path) {
      try FileManager.default.removeItem(at: dest)
    }
    do {
      try FileManager.default.copyItem(at: url, to: dest)
    } catch {
      let data = try Data(contentsOf: url)
      try data.write(to: dest, options: .atomic)
    }
    return dest
  }
}

/// Scene open-URL entry for AirDrop / document opens under UIScene.
@objc(IncomingFilesSceneDelegate)
class IncomingFilesSceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    openURLContexts URLContexts: Set<UIOpenURLContext>
  ) {
    let urls = URLContexts.map(\.url)
    let imageUrls = urls.filter {
      let ext = $0.pathExtension.lowercased()
      return ["jpg", "jpeg", "png", "tif", "tiff"].contains(ext)
    }
    if !imageUrls.isEmpty {
      IncomingFileImporter.handle(urls: imageUrls)
    }
    // Let Flutter / plugins handle remaining URLs (e.g. OAuth).
    let remaining = URLContexts.filter { ctx in
      let ext = ctx.url.pathExtension.lowercased()
      return !["jpg", "jpeg", "png", "tif", "tiff"].contains(ext)
    }
    if !remaining.isEmpty {
      super.scene(scene, openURLContexts: remaining)
    }
  }
}

/// Phone thumbnails and previews through ImageIO, as the Mac does: the JPEG
/// is decoded at a reduced scale (with EXIF orientation applied) instead of
/// the whole 20–45 MP frame in Dart, which took seconds a photo and held
/// sessions on "Building thumbnails". Returns JPEG bytes in sRGB.
enum ScaledImageDecoder {
  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "caption_writer/color_managed_preview",
      binaryMessenger: messenger
    )
    let queue = DispatchQueue(
      label: "caption_writer.scaled_decode",
      qos: .userInitiated,
      attributes: .concurrent
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "decodePng",
            let args = call.arguments as? [String: Any],
            let path = args["path"] as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      let maxPx = (args["maxPixelDimension"] as? NSNumber)?.intValue ?? 4096
      queue.async {
        let data = autoreleasepool { decode(path: path, maxPixelDimension: maxPx) }
        DispatchQueue.main.async {
          if let data {
            result(FlutterStandardTypedData(bytes: data))
          } else {
            result(FlutterError(code: "decode_failed", message: "Could not decode image", details: path))
          }
        }
      }
    }
  }

  private static func decode(path: String, maxPixelDimension: Int) -> Data? {
    let cap = max(64, min(maxPixelDimension, 16384))
    let url = URL(fileURLWithPath: path) as CFURL
    guard let src = CGImageSourceCreateWithURL(url, [kCGImageSourceShouldCache: false] as CFDictionary)
    else { return nil }
    let opts: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: cap,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let scaled = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary),
          let srgb = drawIntoSRGB(scaled) else { return nil }
    let quality = cap <= 400 ? 0.85 : (cap >= 4096 ? 0.95 : 0.92)
    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(
      out, UTType.jpeg.identifier as CFString, 1, nil
    ) else { return nil }
    CGImageDestinationAddImage(
      dest, srgb,
      [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
    )
    guard CGImageDestinationFinalize(dest) else { return nil }
    return out as Data
  }

  /// Draws into sRGB so embedded ICC profiles (Adobe RGB, P3) are applied.
  private static func drawIntoSRGB(_ image: CGImage) -> CGImage? {
    guard image.width > 0, image.height > 0,
          let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(
            data: nil, width: image.width, height: image.height,
            bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else { return nil }
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return ctx.makeImage()
  }
}
