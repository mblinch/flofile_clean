import CoreML
import FlutterMacOS
import Foundation
import ImageIO
import Vision

/// On-device verb suggestions from a Create ML image classifier.
///
/// Models are dropped in, not bundled: `<Sport>Verbs.mlmodel` (or
/// `.mlpackage`) in `~/Library/Application Support/<bundle id>/Verb Models/`,
/// e.g. `HockeyVerbs.mlmodel`. Class labels are verb names (the training
/// folder names). Replacing the file is picked up on the next photo — no
/// rebuild or restart. With no model for the sport, `classify` reports
/// `available: false` and the app shows no photo-based suggestions.
final class VerbClassifierPlugin: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "caption_writer/verb_classifier",
      binaryMessenger: registrar.messenger
    )
    registrar.addMethodCallDelegate(VerbClassifierPlugin(), channel: channel)
  }

  private let queue = DispatchQueue(
    label: "caption_writer.verb_classifier",
    qos: .userInitiated
  )

  /// sport → loaded model and the file state it was loaded from.
  private var cache: [String: (url: URL, modified: Date, model: VNCoreMLModel)] = [:]

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "modelFolder":
      result(Self.modelFolder()?.path)
    case "classify":
      guard let args = call.arguments as? [String: Any],
            let path = args["path"] as? String,
            let sport = args["sport"] as? String else {
        result(FlutterError(code: "bad_args", message: "Expected path and sport", details: nil))
        return
      }
      let maxPx = (args["maxPixelDimension"] as? NSNumber)?.intValue ?? 1024
      let top = (args["top"] as? NSNumber)?.intValue ?? 5
      queue.async { [weak self] in
        let payload = self?.classify(path: path, sport: sport, maxPx: maxPx, top: top)
          ?? ["available": false]
        DispatchQueue.main.async { result(payload) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: Classification

  private func classify(path: String, sport: String, maxPx: Int, top: Int) -> [String: Any] {
    guard let model = model(for: sport) else {
      return ["available": false]
    }
    guard let image = Self.loadImage(path: path, maxPixelDimension: maxPx) else {
      return ["available": true, "labels": [] as [Any], "error": "image"]
    }
    let started = CFAbsoluteTimeGetCurrent()
    let request = VNCoreMLRequest(model: model)
    request.imageCropAndScaleOption = .centerCrop
    do {
      try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
    } catch {
      return ["available": true, "labels": [] as [Any], "error": error.localizedDescription]
    }
    let observations = (request.results as? [VNClassificationObservation]) ?? []
    let labels: [[String: Any]] = observations.prefix(max(1, top)).map {
      ["label": $0.identifier, "confidence": Double($0.confidence)]
    }
    return [
      "available": true,
      "labels": labels,
      "ms": (CFAbsoluteTimeGetCurrent() - started) * 1000,
    ]
  }

  /// Loads (or reloads, when the file changed) the model for [sport].
  private func model(for sport: String) -> VNCoreMLModel? {
    let key = sport.lowercased()
    guard let url = Self.modelURL(for: key) else {
      cache[key] = nil
      return nil
    }
    let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
      .contentModificationDate ?? .distantPast
    if let hit = cache[key], hit.url == url, hit.modified == modified {
      return hit.model
    }
    do {
      let compiled = try MLModel.compileModel(at: url)
      let config = MLModelConfiguration()
      config.computeUnits = .all
      let ml = try MLModel(contentsOf: compiled, configuration: config)
      let vision = try VNCoreMLModel(for: ml)
      cache[key] = (url, modified, vision)
      NSLog("VerbClassifier: loaded \(url.lastPathComponent)")
      return vision
    } catch {
      NSLog("VerbClassifier: could not load \(url.path): \(error)")
      cache[key] = nil
      return nil
    }
  }

  // MARK: Files

  static func modelFolder() -> URL? {
    guard let support = FileManager.default.urls(
      for: .applicationSupportDirectory, in: .userDomainMask
    ).first else { return nil }
    let bundle = Bundle.main.bundleIdentifier ?? "FloFile"
    let folder = support
      .appendingPathComponent(bundle, isDirectory: true)
      .appendingPathComponent("Verb Models", isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  /// `<sport>verbs.mlmodel` / `.mlpackage`, case ignored. Basketball and
  /// WNBA share one model unless a WNBA-specific one exists.
  private static func modelURL(for sport: String) -> URL? {
    guard let folder = modelFolder(),
          let items = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil
          ) else { return nil }
    func find(_ s: String) -> URL? {
      items.first { item in
        let name = item.lastPathComponent.lowercased()
        return name == "\(s)verbs.mlmodel" || name == "\(s)verbs.mlpackage"
      }
    }
    if let hit = find(sport) { return hit }
    if sport == "wnba" { return find("basketball") }
    return nil
  }

  /// Oriented, downscaled to roughly the training size (1024 px).
  private static func loadImage(path: String, maxPixelDimension: Int) -> CGImage? {
    let url = URL(fileURLWithPath: path) as CFURL
    guard let source = CGImageSourceCreateWithURL(url, nil) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: max(224, maxPixelDimension),
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
  }
}
