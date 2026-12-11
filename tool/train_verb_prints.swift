// Trains a feature-print verb model (<Sport>Verbs.json) from contributors'
// shared prints and, optionally, your own labelled photo folders.
//
//   swiftc -O tool/train_verb_prints.swift -o /tmp/train_verb_prints
//   /tmp/train_verb_prints --sport hockey --out HockeyVerbs.json \
//       --prints "~/Library/Application Support/<bundle id>/Verb Models/Training Prints/hockey.jsonl" \
//       --images ~/Desktop/Training/hockey
//
// --prints: a .jsonl file from FloFile's "Download shared training prints"
//   (admin AI picker). Repeatable.
// --images: per-verb folders from tool/export_verb_training_set.dart; their
//   feature prints are made here, on this Mac. Repeatable.
// --test: per-verb folders kept out of training; the final model is scored
//   on them (to compare with a Create ML model scored on the same photos).
// --min-per-verb n: verbs with fewer examples are left out (default 20).
//
// It holds back 20% of each verb to measure accuracy, prints that, then
// trains on everything and writes the model. Drop the .json into the Verb
// Models folder (right-click the AI picker); FloFile uses the newest of
// <sport>verbs.json and <sport>verbs.mlmodel.
//
// The model is multinomial logistic regression on standardized prints: the
// same kind of classifier Create ML puts on top of the feature print.

import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import Vision

// MARK: Arguments

var sport = ""
var outPath = ""
var printFiles: [String] = []
var imageDirs: [String] = []
var testDirs: [String] = []
var minPerVerb = 20
do {
  var args = Array(CommandLine.arguments.dropFirst())
  func expand(_ path: String) -> String { (path as NSString).expandingTildeInPath }
  while !args.isEmpty {
    let flag = args.removeFirst()
    guard let value = args.first else { break }
    args.removeFirst()
    switch flag {
    case "--sport": sport = value.lowercased()
    case "--out": outPath = expand(value)
    case "--prints": printFiles.append(expand(value))
    case "--images": imageDirs.append(expand(value))
    case "--test": testDirs.append(expand(value))
    case "--min-per-verb": minPerVerb = Int(value) ?? minPerVerb
    default:
      FileHandle.standardError.write("Unknown option \(flag)\n".data(using: .utf8)!)
      exit(64)
    }
  }
}
guard !sport.isEmpty, !outPath.isEmpty, !(printFiles.isEmpty && imageDirs.isEmpty) else {
  print("usage: train_verb_prints --sport <sport> --out <Sport>Verbs.json "
    + "[--prints file.jsonl]... [--images folder]... [--min-per-verb n]")
  exit(64)
}
let sportGroup = sport == "wnba" ? "basketball" : sport

struct Example {
  let verb: String
  let revision: Int
  let values: [Float]
  let source: String
}

var examples: [Example] = []

// MARK: Shared prints

for file in printFiles {
  guard let text = try? String(contentsOfFile: file, encoding: .utf8) else {
    print("Could not read \(file)")
    exit(1)
  }
  var n = 0
  for line in text.split(separator: "\n") {
    guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
          let s = obj["sport"] as? String,
          (s == "wnba" ? "basketball" : s) == sportGroup,
          let verb = obj["verb"] as? String,
          let revision = (obj["revision"] as? NSNumber)?.intValue,
          let b64 = obj["print"] as? String,
          let data = Data(base64Encoded: b64) else { continue }
    let values = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    examples.append(Example(verb: verb, revision: revision, values: values,
                            source: (obj["uid"] as? String) ?? "shared"))
    n += 1
  }
  print("\(n) shared prints from \((file as NSString).lastPathComponent)")
}

// MARK: Your own photos

func loadImage(_ url: URL) -> CGImage? {
  guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
  let options: [CFString: Any] = [
    kCGImageSourceCreateThumbnailFromImageAlways: true,
    kCGImageSourceCreateThumbnailWithTransform: true,
    kCGImageSourceThumbnailMaxPixelSize: 1024,
  ]
  return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
}

/// Same request as the app: center crop, this Mac's revision.
func featurePrint(_ image: CGImage) -> (Int, [Float])? {
  let request = VNGenerateImageFeaturePrintRequest()
  request.imageCropAndScaleOption = .centerCrop
  guard (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil,
        let obs = request.results?.first as? VNFeaturePrintObservation else { return nil }
  let count = obs.elementCount
  let values: [Float] = obs.data.withUnsafeBytes { raw in
    switch obs.elementType {
    case .float: return Array(raw.bindMemory(to: Float.self).prefix(count))
    case .double: return raw.bindMemory(to: Double.self).prefix(count).map { Float($0) }
    default: return []
    }
  }
  return values.isEmpty ? nil : (request.revision, values)
}

let fm = FileManager.default
func printsFromFolders(_ dir: String) -> [Example] {
  var out: [Example] = []
  let root = URL(fileURLWithPath: dir, isDirectory: true)
  guard let verbs = try? fm.contentsOfDirectory(
    at: root, includingPropertiesForKeys: [.isDirectoryKey]
  ) else {
    print("Could not read \(dir)")
    exit(1)
  }
  for verbDir in verbs where (try? verbDir.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
    let verb = verbDir.lastPathComponent
    let files = (try? fm.contentsOfDirectory(at: verbDir, includingPropertiesForKeys: nil)) ?? []
    for file in files where ["jpg", "jpeg"].contains(file.pathExtension.lowercased()) {
      autoreleasepool {
        guard let image = loadImage(file), let (rev, values) = featurePrint(image) else { return }
        out.append(Example(verb: verb, revision: rev, values: values, source: "local"))
        if out.count % 500 == 0 { print("  \(out.count) photos…") }
      }
    }
  }
  print("\(out.count) prints made from photos in \(dir)")
  return out
}
for dir in imageDirs { examples += printsFromFolders(dir) }

// MARK: One revision, enough examples

let byRevision = Dictionary(grouping: examples, by: \.revision)
guard let (revision, sameRevision) = byRevision.max(by: { $0.value.count < $1.value.count }) else {
  print("No examples for \(sport).")
  exit(1)
}
for (rev, list) in byRevision where rev != revision {
  print("Left out \(list.count) prints of revision \(rev) (training on revision \(revision)).")
}
let dims = sameRevision[0].values.count
var counts: [String: Int] = [:]
for e in sameRevision where e.values.count == dims { counts[e.verb, default: 0] += 1 }
let labels = counts.filter { $0.value >= minPerVerb }.keys.sorted()
for (verb, n) in counts.sorted(by: { $0.key < $1.key }) where n < minPerVerb {
  print("Left out \(verb): \(n) examples (fewer than \(minPerVerb)).")
}
guard labels.count >= 2 else {
  print("Need at least 2 verbs with \(minPerVerb)+ examples; have \(labels.count).")
  exit(1)
}
let labelIndex = Dictionary(uniqueKeysWithValues: labels.enumerated().map { ($1, $0) })
let usable = sameRevision.filter { labelIndex[$0.verb] != nil && $0.values.count == dims }
print("\nTraining on \(usable.count) examples, \(labels.count) verbs, \(dims) numbers each:")
func pad(_ s: String) -> String { s.padding(toLength: max(28, s.count), withPad: " ", startingAt: 0) }
for verb in labels { print("  \(pad(verb)) \(counts[verb]!)") }

// MARK: Training

struct Model {
  var mean: [Float]
  var scale: [Float]
  var weights: [Float]  // labels × dims, row-major
  var bias: [Float]
}

/// Softmax regression, full-batch Adam, L2, verbs weighted so rare ones
/// count as much as common ones.
func train(_ data: [Example], epochs: Int = 400) -> Model {
  let n = data.count, d = dims, k = labels.count
  var mean = [Float](repeating: 0, count: d)
  var sq = [Float](repeating: 0, count: d)
  for e in data { for i in 0..<d { mean[i] += e.values[i]; sq[i] += e.values[i] * e.values[i] } }
  var scale = [Float](repeating: 1, count: d)
  for i in 0..<d {
    mean[i] /= Float(n)
    let variance = max(sq[i] / Float(n) - mean[i] * mean[i], 1e-8)
    scale[i] = 1 / variance.squareRoot()
  }
  var x = [Float](repeating: 0, count: n * d)
  var y = [Int](repeating: 0, count: n)
  var classCount = [Float](repeating: 0, count: k)
  for (r, e) in data.enumerated() {
    for i in 0..<d { x[r * d + i] = (e.values[i] - mean[i]) * scale[i] }
    y[r] = labelIndex[e.verb]!
    classCount[y[r]] += 1
  }
  let sampleWeight = y.map { Float(n) / (Float(k) * classCount[$0]) }
  var w = [Float](repeating: 0, count: k * d)
  var b = [Float](repeating: 0, count: k)
  var mw = w, vw = w, mb = b, vb = b
  let lr: Float = 0.01, l2: Float = 1e-3, beta1: Float = 0.9, beta2: Float = 0.999
  var logits = [Float](repeating: 0, count: n * k)
  var gw = [Float](repeating: 0, count: k * d)
  for epoch in 1...epochs {
    // logits = x · wᵀ  (n×d · d×k)
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, Int32(n), Int32(k), Int32(d),
                1, x, Int32(d), w, Int32(d), 0, &logits, Int32(k))
    var gb = [Float](repeating: 0, count: k)
    for r in 0..<n {
      var top = -Float.infinity
      for j in 0..<k { logits[r * k + j] += b[j]; top = max(top, logits[r * k + j]) }
      var sum: Float = 0
      for j in 0..<k { let e = expf(logits[r * k + j] - top); logits[r * k + j] = e; sum += e }
      for j in 0..<k {
        var g = logits[r * k + j] / sum
        if j == y[r] { g -= 1 }
        g *= sampleWeight[r] / Float(n)
        logits[r * k + j] = g
        gb[j] += g
      }
    }
    // gw = gradᵀ · x  (k×n · n×d) + l2·w
    gw = w
    cblas_sgemm(CblasRowMajor, CblasTrans, CblasNoTrans, Int32(k), Int32(d), Int32(n),
                1, logits, Int32(k), x, Int32(d), l2, &gw, Int32(d))
    let t = Float(epoch)
    let c1 = 1 - powf(beta1, t), c2 = 1 - powf(beta2, t)
    for i in 0..<(k * d) {
      mw[i] = beta1 * mw[i] + (1 - beta1) * gw[i]
      vw[i] = beta2 * vw[i] + (1 - beta2) * gw[i] * gw[i]
      w[i] -= lr * (mw[i] / c1) / ((vw[i] / c2).squareRoot() + 1e-8)
    }
    for j in 0..<k {
      mb[j] = beta1 * mb[j] + (1 - beta1) * gb[j]
      vb[j] = beta2 * vb[j] + (1 - beta2) * gb[j] * gb[j]
      b[j] -= lr * (mb[j] / c1) / ((vb[j] / c2).squareRoot() + 1e-8)
    }
  }
  return Model(mean: mean, scale: scale, weights: w, bias: b)
}

func ranked(_ m: Model, _ v: [Float]) -> [Int] {
  let d = dims
  var scores = [Float](repeating: 0, count: labels.count)
  for j in 0..<labels.count {
    var z = m.bias[j]
    for i in 0..<d { z += m.weights[j * d + i] * (v[i] - m.mean[i]) * m.scale[i] }
    scores[j] = z
  }
  return scores.indices.sorted { scores[$0] > scores[$1] }
}

// Hold back 20% of each verb (seeded) to measure.
var seed: UInt64 = 7
func nextRandom() -> UInt64 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return seed >> 33 }
var trainSet: [Example] = [], testSet: [Example] = []
for verb in labels {
  var list = usable.filter { $0.verb == verb }
  for i in stride(from: list.count - 1, to: 0, by: -1) {
    list.swapAt(i, Int(nextRandom() % UInt64(i + 1)))
  }
  let hold = max(1, list.count / 5)
  testSet += list.prefix(hold)
  trainSet += list.dropFirst(hold)
}
let started = Date()
let trial = train(trainSet)
var top1 = 0, top3 = 0
var perVerb: [String: (right: Int, total: Int)] = [:]
for e in testSet {
  let order = ranked(trial, e.values)
  let truth = labelIndex[e.verb]!
  if order[0] == truth { top1 += 1 }
  if order.prefix(3).contains(truth) { top3 += 1 }
  var entry = perVerb[e.verb] ?? (0, 0)
  entry.total += 1
  if order[0] == truth { entry.right += 1 }
  perVerb[e.verb] = entry
}
let accuracy = Double(top1) / Double(testSet.count)
print(String(format: "\nHeld-back check (%d photos): right first %.1f%%, in top 3 %.1f%% (%.0fs)",
             testSet.count, accuracy * 100, Double(top3) / Double(testSet.count) * 100,
             Date().timeIntervalSince(started)))
for verb in labels {
  let r = perVerb[verb] ?? (0, 0)
  print("  \(pad(verb)) \(r.right) / \(r.total)")
}

// MARK: Final model on everything

let model = train(usable)
let d = dims

for dir in testDirs {
  let test = printsFromFolders(dir).filter {
    $0.revision == revision && labelIndex[$0.verb] != nil && $0.values.count == dims
  }
  guard !test.isEmpty else { continue }
  var right = 0, inTop3 = 0
  for e in test {
    let order = ranked(model, e.values)
    let truth = labelIndex[e.verb]!
    if order[0] == truth { right += 1 }
    if order.prefix(3).contains(truth) { inTop3 += 1 }
  }
  print(String(format: "Test folder %@ (%d photos): right first %.1f%%, in top 3 %.1f%%",
               (dir as NSString).lastPathComponent, test.count,
               Double(right) / Double(test.count) * 100,
               Double(inTop3) / Double(test.count) * 100))
}
let json: [String: Any] = [
  "format": "flofile-verb-prints",
  "version": 1,
  "sport": sport,
  "revision": revision,
  "dims": d,
  "labels": labels,
  "mean": model.mean,
  "scale": model.scale,
  "weights": (0..<labels.count).map { Array(model.weights[($0 * d)..<(($0 + 1) * d)]) },
  "bias": model.bias,
  "examples": usable.count,
  "heldBackAccuracy": accuracy,
  "trainedAt": ISO8601DateFormatter().string(from: Date()),
]
let data = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
try data.write(to: URL(fileURLWithPath: outPath))
print("\nWrote \(outPath) (\(data.count / 1024) KB). Drop it into FloFile's Verb Models folder.")
