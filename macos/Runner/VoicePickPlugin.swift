import AVFoundation
import CoreAudio
import FlutterMacOS
import Speech

/// Microphone speech-to-text for voice picks (player / number / verb).
///
/// Apple Speech, on-device when the Mac supports it. Dart sends roster names
/// and verb labels as hints so the recognizer favours them.
///
/// Two ways to use it:
///  • One-shot: `start` … `stop` returns the transcript.
///  • Continuous (`start` with `continuous: true`): the mic stays open.
///    `flush` closes the current utterance and returns its text while a new
///    one starts at once, so nothing said is lost. If Apple ends an
///    utterance by itself (time limit, long silence) its text comes back as
///    `ended` and listening carries on.
/// While listening, the running transcript of the current utterance goes to
/// Dart as `partial`.
class VoicePickPlugin: NSObject, FlutterPlugin {
  /// One recognition request (one utterance).
  private final class Segment {
    let request: SFSpeechAudioBufferRecognitionRequest
    var task: SFSpeechRecognitionTask?
    var text = ""
    var done = false
    /// A `stop` / `flush` waiting for this utterance's final text.
    var waiter: FlutterResult?
    var timeout: DispatchWorkItem?
    /// Voiceprint of what was said in this utterance.
    let stats = VoiceStats()

    init(request: SFSpeechAudioBufferRecognitionRequest) {
      self.request = request
    }
  }

  private let channel: FlutterMethodChannel
  /// Rebuilt on every start, so it opens whichever microphone is the Mac's
  /// current input (built-in, headphones, AirPods, USB).
  private var audioEngine = AVAudioEngine()
  private var configObserver: NSObjectProtocol?
  private var restartWork: DispatchWorkItem?
  private var featureRate: Double = 0
  private var recognizer: SFSpeechRecognizer?
  private var hints: [String] = []
  private var continuous = false

  /// Utterance the mic is feeding now.
  private var current: Segment?
  /// Closed utterances still waiting for their final text.
  private var closing: [Segment] = []

  /// The audio tap runs on its own thread; it reads [liveRequest] under
  /// this lock.
  private let lock = NSLock()
  private var liveRequest: SFSpeechAudioBufferRecognitionRequest?
  private var liveStats: VoiceStats?
  /// Tap thread only.
  private var features: VoiceFeatureExtractor?
  /// Last time a mic level went to Dart (tap thread only).
  private var lastLevelAt: CFTimeInterval = 0

  init(channel: FlutterMethodChannel) {
    self.channel = channel
    super.init()
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "caption_writer/voice_pick",
      binaryMessenger: registrar.messenger
    )
    let instance = VoicePickPlugin(channel: channel)
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "start":
      let args = call.arguments as? [String: Any]
      let hints = (args?["hints"] as? [String]) ?? []
      let continuous = (args?["continuous"] as? Bool) ?? false
      authorize { [weak self] error in
        guard let self else { return }
        if let error {
          result(FlutterError(code: error, message: Self.message(for: error), details: nil))
          return
        }
        self.start(hints: hints, continuous: continuous, result: result)
      }
    case "flush":
      flush(result: result)
    case "stop":
      stop(result: result)
    case "cancel":
      cancel()
      result(nil)
    case "inputName":
      // The Mac's current microphone (what the bar listens on).
      result(Self.defaultInputName())
    case "openSoundSettings":
      if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension?input") {
        NSWorkspace.shared.open(url)
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func message(for code: String) -> String {
    switch code {
    case "speech-denied":
      return "Speech recognition is off for Flo File. Turn it on in System Settings → Privacy & Security → Speech Recognition."
    case "mic-denied":
      return "Microphone access is off for Flo File. Turn it on in System Settings → Privacy & Security → Microphone."
    default:
      return code
    }
  }

  private func authorize(_ done: @escaping (String?) -> Void) {
    SFSpeechRecognizer.requestAuthorization { status in
      DispatchQueue.main.async {
        guard status == .authorized else {
          done("speech-denied")
          return
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
          done(nil)
        case .notDetermined:
          AVCaptureDevice.requestAccess(for: .audio) { granted in
            DispatchQueue.main.async { done(granted ? nil : "mic-denied") }
          }
        default:
          done("mic-denied")
        }
      }
    }
  }

  private func start(hints: [String], continuous: Bool, result: @escaping FlutterResult) {
    cancel()
    guard
      let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        ?? SFSpeechRecognizer(),
      recognizer.isAvailable
    else {
      result(FlutterError(
        code: "unavailable",
        message: "Speech recognition is not available right now.",
        details: nil))
      return
    }
    // Privacy: speech is only ever turned into text on this Mac. Never fall
    // back to Apple's servers — no audio leaves the computer.
    guard recognizer.supportsOnDeviceRecognition else {
      result(FlutterError(
        code: "no-on-device",
        message: "On-device speech recognition isn’t available on this Mac, so the mic stays off (voice is never sent online). Turn on Dictation in System Settings → Keyboard to download it.",
        details: nil))
      return
    }
    self.recognizer = recognizer
    self.hints = Array(hints.prefix(100))
    self.continuous = continuous

    // A fresh engine picks up the current input device and its format; a
    // reused one keeps the old mic's format after headphones connect.
    if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
    stopAudio()
    audioEngine = AVAudioEngine()
    configObserver = NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange,
      object: audioEngine,
      queue: .main
    ) { [weak self] _ in
      // The input changed mid-listen (headphones on / off, or Bluetooth
      // headphones switching to their mic mode just after opening): the
      // engine has stopped. Restart it in place on the new format. Letting
      // go and reopening would flip Bluetooth back and forth forever.
      guard let self, self.current != nil else { return }
      self.restartWork?.cancel()
      let work = DispatchWorkItem { [weak self] in
        guard let self, self.current != nil else { return }
        self.stopAudio()
        do {
          try self.startEngineTap()
          self.channel.invokeMethod("deviceChanged", arguments: nil)
        } catch {
          self.cancel()
          self.channel.invokeMethod("ended", arguments: nil)
        }
      }
      self.restartWork = work
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }
    beginSegment()
    do {
      try startEngineTap()
    } catch {
      cancel()
      result(FlutterError(
        code: "audio",
        message: "Could not start the microphone: \(error.localizedDescription)",
        details: nil))
      return
    }
    result(["onDevice": recognizer.supportsOnDeviceRecognition])
  }

  /// Name of the Mac's default input, read from Core Audio's device list.
  /// This only reads a label: it never opens a microphone, so it can't
  /// bring up a permission prompt (the capture-device API can).
  private static func defaultInputName() -> String? {
    var device = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultInputDevice,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    guard AudioObjectGetPropertyData(
      AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
      device != 0
    else { return nil }
    var name: Unmanaged<CFString>?
    size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    address.mSelector = kAudioObjectPropertyName
    guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr,
      let name
    else { return nil }
    return name.takeRetainedValue() as String
  }

  /// Taps the current input in its current format and starts the engine.
  private func startEngineTap() throws {
    let input = audioEngine.inputNode
    // The hardware's own format. A Bluetooth headset in mic mode runs at
    // 16 or 24 kHz while the node can still claim 44.1 kHz; tapping with a
    // stated format then throws. A nil format takes whatever really arrives.
    let hardware = input.inputFormat(forBus: 0)
    guard hardware.sampleRate > 0, hardware.channelCount > 0 else {
      throw NSError(
        domain: "VoicePick", code: 1,
        userInfo: [NSLocalizedDescriptionKey: "No microphone found."])
    }
    features = nil
    featureRate = 0
    input.removeTap(onBus: 0)
    input.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
      guard let self else { return }
      self.lock.lock()
      let request = self.liveRequest
      let stats = self.liveStats
      self.lock.unlock()
      request?.append(buffer)
      self.sendLevel(buffer)
      // Voiceprint maths follows the rate the audio really has.
      let rate = buffer.format.sampleRate
      if self.featureRate != rate {
        self.featureRate = rate
        self.features = VoiceFeatureExtractor(sampleRate: rate)
      }
      if let stats, let extractor = self.features, let data = buffer.floatChannelData?[0] {
        stats.add(extractor.process(data, count: Int(buffer.frameLength)))
      }
    }
    audioEngine.prepare()
    try audioEngine.start()
  }

  /// Mic loudness 0…1 for the sound bars, about 25 times a second.
  private func sendLevel(_ buffer: AVAudioPCMBuffer) {
    let now = CACurrentMediaTime()
    guard now - lastLevelAt >= 0.04 else { return }
    lastLevelAt = now
    guard let data = buffer.floatChannelData?[0] else { return }
    let n = Int(buffer.frameLength)
    guard n > 0 else { return }
    var sum: Float = 0
    for i in 0..<n {
      let v = data[i]
      sum += v * v
    }
    let rms = sqrt(sum / Float(n))
    let db = 20 * log10(max(rms, 1e-7))
    // −55 dB (room hush) … −10 dB (close, loud speech).
    let level = Double(min(max((db + 55) / 45, 0), 1))
    DispatchQueue.main.async { [weak self] in
      self?.channel.invokeMethod("level", arguments: level)
    }
  }

  /// Open a new utterance and point the mic at it.
  private func beginSegment() {
    guard let recognizer else { return }
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.contextualStrings = hints
    request.taskHint = .dictation
    // Always on-device (checked in `start`): no audio leaves this Mac.
    request.requiresOnDeviceRecognition = true
    if #available(macOS 13.0, *) {
      request.addsPunctuation = false
    }
    let segment = Segment(request: request)
    lock.lock()
    liveRequest = request
    liveStats = segment.stats
    lock.unlock()
    current = segment
    segment.task = recognizer.recognitionTask(with: request) { [weak self, weak segment] res, err in
      DispatchQueue.main.async {
        guard let self, let segment else { return }
        if let res {
          segment.text = res.bestTranscription.formattedString
          if segment === self.current {
            self.channel.invokeMethod("partial", arguments: segment.text)
          }
        }
        if (res?.isFinal ?? false) || err != nil {
          self.finish(segment)
        }
      }
    }
  }

  /// An utterance has its final text (or failed / timed out).
  private func finish(_ segment: Segment) {
    guard !segment.done else { return }
    segment.done = true
    segment.timeout?.cancel()
    segment.timeout = nil
    closing.removeAll { $0 === segment }
    if let waiter = segment.waiter {
      segment.waiter = nil
      waiter(Self.payload(segment))
      return
    }
    guard segment === current else { return }
    // Apple ended the utterance itself (time limit / long silence).
    channel.invokeMethod("ended", arguments: Self.payload(segment))
    if continuous && audioEngine.isRunning {
      beginSegment()
    } else {
      current = nil
      stopAudio()
    }
  }

  /// Text plus the voiceprint of the utterance.
  private static func payload(_ segment: Segment) -> [String: Any] {
    var out = segment.stats.snapshot()
    out["text"] = segment.text
    return out
  }

  private func close(_ segment: Segment, waiter: @escaping FlutterResult) {
    if let old = segment.waiter { old(Self.payload(segment)) }
    segment.waiter = waiter
    closing.append(segment)
    segment.request.endAudio()
    // The final result normally lands well under a second after endAudio;
    // past that, go with the last partial text so the bar never stalls.
    let timeout = DispatchWorkItem { [weak self, weak segment] in
      guard let self, let segment else { return }
      self.finish(segment)
    }
    segment.timeout = timeout
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: timeout)
  }

  /// Continuous mode: end this utterance, keep listening into a new one.
  private func flush(result: @escaping FlutterResult) {
    guard let segment = current, audioEngine.isRunning else {
      result("")
      return
    }
    beginSegment()
    close(segment, waiter: result)
  }

  private func stop(result: @escaping FlutterResult) {
    guard let segment = current else {
      stopAudio()
      result("")
      return
    }
    current = nil
    lock.lock()
    liveRequest = nil
    liveStats = nil
    lock.unlock()
    stopAudio()
    close(segment, waiter: result)
  }

  private func stopAudio() {
    if audioEngine.isRunning {
      audioEngine.stop()
    }
    audioEngine.inputNode.removeTap(onBus: 0)
  }

  private func cancel() {
    restartWork?.cancel()
    lock.lock()
    liveRequest = nil
    liveStats = nil
    lock.unlock()
    stopAudio()
    var all = closing
    if let current { all.append(current) }
    current = nil
    closing.removeAll()
    for segment in all {
      segment.done = true
      segment.timeout?.cancel()
      segment.task?.cancel()
      segment.request.endAudio()
      if let waiter = segment.waiter {
        segment.waiter = nil
        waiter(Self.payload(segment))
      }
    }
  }
}
