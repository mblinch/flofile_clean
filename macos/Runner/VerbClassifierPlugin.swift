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
///
/// A sport can instead have a feature-print model, `<sport>verbs.json`
/// (written by tool/train_verb_prints.swift): Vision's image feature print
/// of the photo goes through a small logistic-regression classifier stored
/// as plain numbers. When both kinds exist, the newer file is used.
///
/// `featurePrint` returns a photo's feature print, for training-data
/// sharing; the photo itself never leaves the Mac.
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
  private var printCache: [String: (url: URL, modified: Date, model: PrintModel)] = [:]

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
    case "featurePrint":
      guard let args = call.arguments as? [String: Any],
            let path = args["path"] as? String else {
        result(FlutterError(code: "bad_args", message: "Expected path", details: nil))
        return
      }
      let maxPx = (args["maxPixelDimension"] as? NSNumber)?.intValue ?? 1024
      queue.async {
        var payload: [String: Any] = ["ok": false]
        if let image = Self.loadImage(path: path, maxPixelDimension: maxPx),
           let print = Self.featurePrint(image, revision: nil) {
          var floats = print.values
          payload = [
            "ok": true,
            "revision": print.revision,
            "dims": floats.count,
            "data": FlutterStandardTypedData(
              float32: Data(bytes: &floats, count: floats.count * MemoryLayout<Float>.size)
            ),
          ]
        }
        DispatchQueue.main.async { result(payload) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: Classification

  private func classify(path: String, sport: String, maxPx: Int, top: Int) -> [String: Any] {
    if let printModel = printModel(for: sport) {
      return classifyWithPrints(printModel, path: path, maxPx: maxPx, top: top)
    }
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

  private func classifyWithPrints(
    _ model: PrintModel, path: String, maxPx: Int, top: Int
  ) -> [String: Any] {
    guard let image = Self.loadImage(path: path, maxPixelDimension: maxPx) else {
      return ["available": true, "labels": [] as [Any], "error": "image"]
    }
    let started = CFAbsoluteTimeGetCurrent()
    guard let print = Self.featurePrint(image, revision: model.revision),
          print.revision == model.revision,
          print.values.count == model.dims else {
      // This macOS can't make the prints the model was trained on.
      return ["available": false]
    }
    let labels: [[String: Any]] = model.predict(print.values).prefix(max(1, top)).map {
      ["label": $0.label, "confidence": Double($0.confidence)]
    }
    return [
      "available": true,
      "labels": labels,
      "ms": (CFAbsoluteTimeGetCurrent() - started) * 1000,
    ]
  }

  /// Vision's image feature print, center-cropped like the classifier.
  /// With [revision] nil, this macOS's current revision.
  static func featurePrint(_ image: CGImage, revision: Int?) -> (revision: Int, values: [Float])? {
    let request = VNGenerateImageFeaturePrintRequest()
    request.imageCropAndScaleOption = .centerCrop
    if let revision {
      guard VNGenerateImageFeaturePrintRequest.supportedRevisions.contains(revision) else {
        return nil
      }
      request.revision = revision
    }
    do {
      try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
    } catch {
      return nil
    }
    guard let observation = request.results?.first as? VNFeaturePrintObservation else {
      return nil
    }
    let count = observation.elementCount
    var values = [Float](repeating: 0, count: count)
    observation.data.withUnsafeBytes { raw in
      switch observation.elementType {
      case .float:
        let p = raw.bindMemory(to: Float.self)
        for i in 0..<count { values[i] = p[i] }
      case .double:
        let p = raw.bindMemory(to: Double.self)
        for i in 0..<count { values[i] = Float(p[i]) }
      default:
        break
      }
    }
    return (request.revision, values)
  }

  /// The feature-print model for [sport] when it is the newest model file.
  private func printModel(for sport: String) -> PrintModel? {
    let key = sport.lowercased()
    guard let url = Self.modelURL(for: key, kind: .prints) else {
      printCache[key] = nil
      return nil
    }
    let modified = Self.modified(url)
    if let other = Self.modelURL(for: key, kind: .coreML),
       Self.modified(other) > modified {
      return nil
    }
    if let hit = printCache[key], hit.url == url, hit.modified == modified {
      return hit.model
    }
    guard let data = try? Data(contentsOf: url),
          let model = PrintModel(json: data) else {
      NSLog("VerbClassifier: could not read \(url.path)")
      printCache[key] = nil
      return nil
    }
    printCache[key] = (url, modified, model)
    NSLog("VerbClassifier: loaded \(url.lastPathComponent) (\(model.labels.count) verbs)")
    return model
  }

  private static func modified(_ url: URL) -> Date {
    (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
      .contentModificationDate ?? .distantPast
  }

  /// Loads (or reloads, when the file changed) the model for [sport].
  private func model(for sport: String) -> VNCoreMLModel? {
    let key = sport.lowercased()
    guard let url = Self.modelURL(for: key, kind: .coreML) else {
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

  enum ModelKind { case coreML, prints }

  /// `<sport>verbs.mlmodel` / `.mlpackage` (or `.json` for [ModelKind.prints]),
  /// case ignored. Basketball and WNBA share one model unless a
  /// WNBA-specific one exists.
  private static func modelURL(for sport: String, kind: ModelKind) -> URL? {
    guard let folder = modelFolder(),
          let items = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil
          ) else { return nil }
    func find(_ s: String) -> URL? {
      items.first { item in
        let name = item.lastPathComponent.lowercased()
        switch kind {
        case .coreML:
          return name == "\(s)verbs.mlmodel" || name == "\(s)verbs.mlpackage"
        case .prints:
          return name == "\(s)verbs.json"
        }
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

/// A logistic-regression verb classifier over Vision feature prints, as
/// written by tool/train_verb_prints.swift.
struct PrintModel {
  let revision: Int
  let dims: Int
  let labels: [String]
  let mean: [Float]
  let scale: [Float]
  let weights: [[Float]]
  let bias: [Float]

  init?(json: Data) {
    guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
          root["format"] as? String == "flofile-verb-prints",
          let revision = (root["revision"] as? NSNumber)?.intValue,
          let dims = (root["dims"] as? NSNumber)?.intValue,
          let labels = root["labels"] as? [String],
          let mean = Self.floats(root["mean"]),
          let scale = Self.floats(root["scale"]),
          let bias = Self.floats(root["bias"]),
          let rows = root["weights"] as? [Any] else { return nil }
    let weights = rows.compactMap { Self.floats($0) }
    guard !labels.isEmpty, mean.count == dims, scale.count == dims,
          bias.count == labels.count, weights.count == labels.count,
          weights.allSatisfy({ $0.count == dims }) else { return nil }
    self.revision = revision
    self.dims = dims
    self.labels = labels
    self.mean = mean
    self.scale = scale
    self.weights = weights
    self.bias = bias
  }

  private static func floats(_ value: Any?) -> [Float]? {
    (value as? [NSNumber])?.map { $0.floatValue }
  }

  /// Every verb with its probability, best first.
  func predict(_ print: [Float]) -> [(label: String, confidence: Float)] {
    var x = [Float](repeating: 0, count: dims)
    for i in 0..<dims { x[i] = (print[i] - mean[i]) * scale[i] }
    var logits = [Float](repeating: 0, count: labels.count)
    for k in 0..<labels.count {
      var z = bias[k]
      let w = weights[k]
      for i in 0..<dims { z += w[i] * x[i] }
      logits[k] = z
    }
    let top = logits.max() ?? 0
    let exps = logits.map { expf($0 - top) }
    let total = exps.reduce(0, +)
    return zip(labels, exps)
      .map { (label: $0.0, confidence: $0.1 / max(total, .leastNonzeroMagnitude)) }
      .sorted { $0.confidence > $1.confidence }
  }
}
