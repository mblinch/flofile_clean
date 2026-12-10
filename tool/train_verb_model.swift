// Trains a Create ML image classifier from per-verb folders, then scores it on
// a held-out folder the same way the app runs it (Vision, centre crop).
//
//   swiftc -O tool/train_verb_model.swift -o /tmp/train_verbs
//   /tmp/train_verbs ~/Desktop/Training/hockey ~/Desktop/Training/hockey-test HockeyVerbs.mlmodel
//
// Then drop HockeyVerbs.mlmodel into the app's Verb Models folder (right-click
// the Suggest chip in the title bar to open it).

import CoreML
import CreateML
import Foundation
import ImageIO
import Vision

let args = CommandLine.arguments
guard args.count == 4 else {
  print("usage: train_verbs <trainDir> <testDir> <out.mlmodel>")
  exit(64)
}
let trainURL = URL(fileURLWithPath: args[1], isDirectory: true)
let testURL = URL(fileURLWithPath: args[2], isDirectory: true)
let outURL = URL(fileURLWithPath: args[3])

func log(_ s: String) {
  print(s)
  fflush(stdout)
}

let started = Date()
log("Training on \(trainURL.path) ...")
var params = MLImageClassifier.ModelParameters()
params.validation = .split(strategy: .automatic)
params.maxIterations = 40
params.augmentationOptions = [.flip]

let classifier: MLImageClassifier
do {
  classifier = try MLImageClassifier(
    trainingData: .labeledDirectories(at: trainURL),
    parameters: params
  )
} catch {
  log("Training failed: \(error)")
  exit(1)
}
log(String(format: "Trained in %.0fs", Date().timeIntervalSince(started)))
log(String(format: "Training accuracy:   %.1f%%",
           (1 - classifier.trainingMetrics.classificationError) * 100))
log(String(format: "Validation accuracy: %.1f%% (random frames, same games)",
           (1 - classifier.validationMetrics.classificationError) * 100))

let metadata = MLModelMetadata(
  author: "FloFile",
  shortDescription: "Suggests a hockey caption verb from a photo.",
  version: "1"
)
do {
  try classifier.write(to: outURL, metadata: metadata)
} catch {
  log("Could not write model: \(error)")
  exit(1)
}
log("Wrote \(outURL.path)")

// --- Held-out games, scored like the app: Vision, centre crop, 1024 px ---

let compiled = try MLModel.compileModel(at: outURL)
let vision = try VNCoreMLModel(for: try MLModel(contentsOf: compiled))

func load(_ url: URL) -> CGImage? {
  guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
  let opts: [CFString: Any] = [
    kCGImageSourceCreateThumbnailFromImageAlways: true,
    kCGImageSourceCreateThumbnailWithTransform: true,
    kCGImageSourceThumbnailMaxPixelSize: 1024,
  ]
  return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
}

let fm = FileManager.default
let verbs = (try fm.contentsOfDirectory(atPath: testURL.path))
  .filter { !$0.hasPrefix(".") }
  .sorted()
var total = 0, top1 = 0, top3 = 0
var perVerb: [(String, Int, Int, Int)] = []
var confusion: [String: [String: Int]] = [:]
for verb in verbs {
  let dir = testURL.appendingPathComponent(verb)
  let files = (try? fm.contentsOfDirectory(atPath: dir.path))?
    .filter { $0.lowercased().hasSuffix(".jpg") } ?? []
  var n = 0, h1 = 0, h3 = 0
  for f in files {
    guard let img = load(dir.appendingPathComponent(f)) else { continue }
    let req = VNCoreMLRequest(model: vision)
    req.imageCropAndScaleOption = .centerCrop
    try? VNImageRequestHandler(cgImage: img, options: [:]).perform([req])
    let obs = (req.results as? [VNClassificationObservation]) ?? []
    guard let first = obs.first else { continue }
    n += 1
    if first.identifier == verb { h1 += 1 } else {
      confusion[verb, default: [:]][first.identifier, default: 0] += 1
    }
    if obs.prefix(3).contains(where: { $0.identifier == verb }) { h3 += 1 }
  }
  total += n; top1 += h1; top3 += h3
  perVerb.append((verb, n, h1, h3))
}

log("")
log("HELD-OUT GAMES (never seen in training): \(total) photos")
log(String(format: "  Right verb first:     %.1f%%", Double(top1) / Double(max(total, 1)) * 100))
log(String(format: "  Right verb in top 3:  %.1f%%", Double(top3) / Double(max(total, 1)) * 100))
log("")
log("  Verb                    photos   first   top 3   most often mistaken for")
for (verb, n, h1, h3) in perVerb {
  let worst = confusion[verb]?.max { $0.value < $1.value }
  let mistaken = worst.map { "\($0.key) (\($0.value))" } ?? ""
  log(String(
    format: "  %@ %6d  %5.0f%%  %5.0f%%   %@",
    verb.padding(toLength: 22, withPad: " ", startingAt: 0),
    n,
    Double(h1) / Double(max(n, 1)) * 100,
    Double(h3) / Double(max(n, 1)) * 100,
    mistaken
  ))
}
