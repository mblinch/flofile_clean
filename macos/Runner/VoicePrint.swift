import Accelerate
import Foundation

/// Running voiceprint for one utterance: the average shape of the voice
/// (MFCCs, which follow the speaker's vocal tract) and how much it moves,
/// over the frames that hold speech. Dart compares it with the voiceprint
/// made at Voice setup to tell whether it's the user talking.
final class VoiceStats {
  static let dims = 19

  private let lock = NSLock()
  private var count = 0
  private var sum = [Double](repeating: 0, count: VoiceStats.dims)
  private var sumSq = [Double](repeating: 0, count: VoiceStats.dims)

  func add(_ frames: [[Float]]) {
    guard !frames.isEmpty else { return }
    lock.lock()
    for f in frames {
      for i in 0..<VoiceStats.dims {
        let v = Double(f[i])
        sum[i] += v
        sumSq[i] += v * v
      }
      count += 1
    }
    lock.unlock()
  }

  /// `print`: means then spreads (2 × dims); `frames`: speech frames (10 ms).
  func snapshot() -> [String: Any] {
    lock.lock()
    defer { lock.unlock() }
    guard count > 0 else { return ["print": [Double](), "frames": 0] }
    let n = Double(count)
    var out = [Double]()
    out.reserveCapacity(VoiceStats.dims * 2)
    for i in 0..<VoiceStats.dims { out.append(sum[i] / n) }
    for i in 0..<VoiceStats.dims {
      let mean = sum[i] / n
      out.append(sqrt(max(sumSq[i] / n - mean * mean, 0)))
    }
    return ["print": out, "frames": count]
  }
}

/// Turns mic audio into MFCC frames (25 ms windows every 10 ms), keeping only
/// frames well above the room's noise floor. Runs on the audio tap thread.
final class VoiceFeatureExtractor {
  private let frameLen: Int
  private let hop: Int
  private let fftSize: Int
  private let log2n: vDSP_Length
  private let fft: FFTSetup
  private let window: [Float]
  private let melCount: Int
  /// melCount × bins, row-major.
  private let mel: [Float]
  private let bins: Int
  /// dims × melCount, row-major (DCT-II rows 1…dims).
  private let dct: [Float]

  private var pending: [Float] = []
  private var lastSample: Float = 0
  private var noiseDb: Float = -50

  init?(sampleRate: Double) {
    guard sampleRate >= 8000 else { return nil }
    frameLen = Int(sampleRate * 0.025)
    hop = Int(sampleRate * 0.010)
    var size = 1
    var log2 = 0
    while size < frameLen {
      size <<= 1
      log2 += 1
    }
    fftSize = size
    log2n = vDSP_Length(log2)
    guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return nil }
    fft = setup
    var w = [Float](repeating: 0, count: frameLen)
    vDSP_hamm_window(&w, vDSP_Length(frameLen), 0)
    window = w
    bins = size / 2 + 1

    let mc = 40
    // Triangular mel filters, 80 Hz … 7.6 kHz.
    func toMel(_ f: Double) -> Double { 2595 * log10(1 + f / 700) }
    func fromMel(_ m: Double) -> Double { 700 * (pow(10, m / 2595) - 1) }
    let lo = toMel(80)
    let hi = toMel(min(7600, sampleRate / 2 - 100))
    let edges = (0..<(mc + 2)).map { fromMel(lo + (hi - lo) * Double($0) / Double(mc + 1)) }
    let binHz = sampleRate / Double(size)
    var bank = [Float](repeating: 0, count: mc * bins)
    for m in 0..<mc {
      let (a, b, c) = (edges[m], edges[m + 1], edges[m + 2])
      for k in 0..<bins {
        let f = Double(k) * binHz
        var wgt = 0.0
        if f > a && f <= b { wgt = (f - a) / (b - a) } else if f > b && f < c { wgt = (c - f) / (c - b) }
        bank[m * bins + k] = Float(wgt)
      }
    }
    mel = bank
    var d = [Float](repeating: 0, count: VoiceStats.dims * mc)
    for k in 0..<VoiceStats.dims {
      for m in 0..<mc {
        d[k * mc + m] = Float(cos(Double.pi * Double(k + 1) * (Double(m) + 0.5) / Double(mc)))
      }
    }
    dct = d
    melCount = mc
  }

  deinit {
    vDSP_destroy_fftsetup(fft)
  }

  /// Feeds mono samples; returns the MFCC frames that hold speech.
  func process(_ samples: UnsafePointer<Float>, count: Int) -> [[Float]] {
    pending.reserveCapacity(pending.count + count)
    for i in 0..<count {
      let s = samples[i]
      pending.append(s - 0.97 * lastSample)
      lastSample = s
    }
    var out: [[Float]] = []
    var start = 0
    var frame = [Float](repeating: 0, count: fftSize)
    var real = [Float](repeating: 0, count: fftSize / 2)
    var imag = [Float](repeating: 0, count: fftSize / 2)
    var power = [Float](repeating: 0, count: bins)
    var melE = [Float](repeating: 0, count: melCount)
    while pending.count - start >= frameLen {
      for i in 0..<frameLen { frame[i] = pending[start + i] * window[i] }
      for i in frameLen..<fftSize { frame[i] = 0 }
      start += hop

      var energy: Float = 0
      vDSP_measqv(frame, 1, &energy, vDSP_Length(frameLen))
      let db = 10 * log10(max(energy, 1e-12))
      // Noise floor: drops fast to quiet frames, rises slowly.
      if db < noiseDb {
        noiseDb = 0.8 * noiseDb + 0.2 * db
      } else {
        noiseDb += 0.0005 * (db - noiseDb)
      }
      guard db > noiseDb + 6, db > -80 else { continue }

      real.withUnsafeMutableBufferPointer { rp in
        imag.withUnsafeMutableBufferPointer { ip in
          var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
          frame.withUnsafeBufferPointer { fp in
            fp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fftSize / 2) {
              vDSP_ctoz($0, 2, &split, 1, vDSP_Length(fftSize / 2))
            }
          }
          vDSP_fft_zrip(fft, &split, 1, log2n, FFTDirection(FFT_FORWARD))
        }
      }
      power[0] = real[0] * real[0]
      power[bins - 1] = imag[0] * imag[0]
      for k in 1..<(fftSize / 2) { power[k] = real[k] * real[k] + imag[k] * imag[k] }

      // Mel energies, then log.
      vDSP_mmul(mel, 1, power, 1, &melE, 1, vDSP_Length(melCount), 1, vDSP_Length(bins))
      for m in 0..<melCount { melE[m] = log(max(melE[m], 1e-10)) }
      var c = [Float](repeating: 0, count: VoiceStats.dims)
      vDSP_mmul(dct, 1, melE, 1, &c, 1, vDSP_Length(VoiceStats.dims), 1, vDSP_Length(melCount))
      out.append(c)
    }
    if start > 0 { pending.removeFirst(start) }
    return out
  }
}
