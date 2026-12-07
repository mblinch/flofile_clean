import Flutter
import ImageCaptureCore
import UIKit

/// Imports protected (locked) JPEGs straight off a camera plugged into the
/// phone over USB (Canon, Nikon, Sony in PTP/MTP mode) via ImageCaptureCore.
///
/// Cameras in mass-storage mode mount as a volume instead and go through
/// [CardVolumePicker]. Card readers are skipped here for the same reason.
///
/// Channel `caption_writer/camera_ingest`:
/// - `findCameras` {timeoutMs} → [{id, name}] or FlutterError("denied")
/// - `listJpegs` {id} → [{path, size, locked}] (path is a `camera://` key)
/// - `importJpegs` {destFolder, items:[{source, dest}]} → outcomes, plus
///   `importProgress` callbacks per file (same shape as the card channel)
/// - `release` → closes the camera session
final class CameraIngest: NSObject, ICDeviceBrowserDelegate, ICCameraDeviceDelegate {
  static let shared = CameraIngest()

  private var channel: FlutterMethodChannel?
  private let browser = ICDeviceBrowser()
  private var browsing = false
  private var enumerated = false
  private var cameras: [ICCameraDevice] = []
  private var enumerateWaiters: [() -> Void] = []
  private var openWaiters: [String: [(String?) -> Void]] = [:]
  private var catalogWaiters: [String: [() -> Void]] = [:]
  private var catalogReady = Set<String>()
  /// `camera://…` key → file from the last listing.
  private var filesByKey: [String: ICCameraFile] = [:]
  private let importQueue = DispatchQueue(
    label: "flofile.cameraIngest.import",
    qos: .userInitiated
  )

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "caption_writer/camera_ingest",
      binaryMessenger: messenger
    )
    self.channel = channel
    browser.delegate = self
    browser.browsedDeviceTypeMask = ICDeviceTypeMask(
      rawValue: ICDeviceTypeMask.camera.rawValue
        | ICDeviceLocationTypeMask.local.rawValue
    ) ?? .camera
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterMethodNotImplemented)
        return
      }
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "findCameras":
        let timeoutMs = args?["timeoutMs"] as? Int ?? 2500
        self.findCameras(timeoutMs: timeoutMs, result: result)
      case "listJpegs":
        self.listJpegs(id: args?["id"] as? String ?? "", result: result)
      case "importJpegs":
        let destFolder = args?["destFolder"] as? String ?? ""
        let items = args?["items"] as? [[String: Any]] ?? []
        let files = self.filesByKey
        self.importQueue.async {
          let out = self.importJpegs(items: items, destFolder: destFolder, files: files)
          DispatchQueue.main.async { result(out) }
        }
      case "release":
        self.release()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  // MARK: - Discovery

  private func findCameras(timeoutMs: Int, result: @escaping FlutterResult) {
    authorize { [weak self] granted in
      guard let self else { return }
      guard granted else {
        result(FlutterError(
          code: "denied",
          message: "Allow Flo File to access connected cameras in Settings.",
          details: nil
        ))
        return
      }
      if !self.browsing {
        self.browsing = true
        self.enumerated = false
        self.browser.start()
      }
      var answered = false
      let answer: () -> Void = { [weak self] in
        guard let self, !answered else { return }
        answered = true
        result(self.cameraPayload())
      }
      if self.enumerated && !self.usableCameras().isEmpty {
        answer()
        return
      }
      self.enumerateWaiters.append {
        // A camera often enumerates a beat after the browser says it's done.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
          if !self.usableCameras().isEmpty { answer() }
        }
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(timeoutMs)) {
        answer()
      }
    }
  }

  private func authorize(_ done: @escaping (Bool) -> Void) {
    let status = browser.contentsAuthorizationStatus
    if status == .authorized {
      done(true)
      return
    }
    if status == .denied || status == .restricted {
      done(false)
      return
    }
    browser.requestContentsAuthorization { status in
      DispatchQueue.main.async { done(status == .authorized) }
    }
  }

  /// PTP cameras only; card readers and mass-storage cameras go through Files.
  private func usableCameras() -> [ICCameraDevice] {
    cameras.filter { camera in
      camera.transportType == ICDeviceTransport.transportTypeUSB.rawValue && !camera.isAccessRestrictedAppleDevice
    }
  }

  private func cameraPayload() -> [[String: Any]] {
    usableCameras().map { camera in
      ["id": camera.uuidString ?? camera.name ?? "camera", "name": camera.name ?? "Camera"]
    }
  }

  private func camera(id: String) -> ICCameraDevice? {
    usableCameras().first { ($0.uuidString ?? $0.name ?? "camera") == id }
  }

  // MARK: - Listing

  private func listJpegs(id: String, result: @escaping FlutterResult) {
    guard let camera = camera(id: id) else {
      result(FlutterError(code: "gone", message: "Camera disconnected", details: nil))
      return
    }
    let key = id
    camera.delegate = self
    let afterOpen: (String?) -> Void = { [weak self] error in
      guard let self else { return }
      if let error {
        result(FlutterError(code: "session", message: error, details: nil))
        return
      }
      self.waitForCatalog(camera, key: key) {
        result(self.jpegEntries(camera, key: key))
      }
    }
    if camera.hasOpenSession {
      afterOpen(nil)
      return
    }
    openWaiters[key, default: []].append(afterOpen)
    camera.requestOpenSession()
    // Camera asleep or busy: don't hang the ingest screen forever.
    DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
      self?.finishOpen(key: key, error: "Camera did not respond. Wake it and try again.")
    }
  }

  private func waitForCatalog(_ camera: ICCameraDevice, key: String, _ done: @escaping () -> Void) {
    if catalogReady.contains(key) || camera.contentCatalogPercentCompleted >= 100 {
      done()
      return
    }
    var fired = false
    let once: () -> Void = {
      guard !fired else { return }
      fired = true
      done()
    }
    catalogWaiters[key, default: []].append(once)
    // Big cards can take a while to catalog over PTP; return what we have.
    DispatchQueue.main.asyncAfter(deadline: .now() + 90, execute: once)
  }

  private func jpegEntries(_ camera: ICCameraDevice, key: String) -> [[String: Any]] {
    filesByKey.removeAll()
    var out: [[String: Any]] = []
    let items = camera.mediaFiles ?? []
    for (index, item) in items.enumerated() {
      guard let file = item as? ICCameraFile, let name = file.name else { continue }
      let ext = (name as NSString).pathExtension.lowercased()
      guard ext == "jpg" || ext == "jpeg" else { continue }
      let path = "camera://\(key)/\(index)/\(name)"
      filesByKey[path] = file
      out.append([
        "path": path,
        "size": Int(file.fileSize),
        "locked": file.isLocked,
      ])
    }
    NSLog("CameraIngest: \(camera.name ?? "camera") \(out.count) JPEGs, \(out.filter { $0["locked"] as? Bool == true }.count) locked")
    return out
  }

  // MARK: - Import

  /// Runs on [importQueue]; one file at a time (PTP is a single pipe).
  private func importJpegs(
    items: [[String: Any]],
    destFolder: String,
    files: [String: ICCameraFile]
  ) -> [[String: Any]] {
    var out: [[String: Any]] = []
    for item in items {
      let source = item["source"] as? String ?? ""
      let dest = item["dest"] as? String ?? ""
      let payload = importOne(source: source, dest: dest, file: files[source])
      out.append(payload)
      DispatchQueue.main.async {
        self.channel?.invokeMethod("importProgress", arguments: payload)
      }
    }
    return out
  }

  private func importOne(source: String, dest: String, file: ICCameraFile?) -> [String: Any] {
    func fail(_ message: String) -> [String: Any] {
      NSLog("CameraIngest: \(source) failed: \(message)")
      return ["source": source, "dest": dest, "ok": false, "error": message]
    }
    guard let file else { return fail("Read: photo no longer on camera") }
    let destURL = URL(fileURLWithPath: dest)
    let dir = destURL.deletingLastPathComponent()
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

    let done = DispatchSemaphore(value: 0)
    var savedName: String?
    var downloadError: Error?
    let options: [ICDownloadOption: Any] = [
      .downloadsDirectoryURL: dir,
      .saveAsFilename: destURL.lastPathComponent,
      .overwrite: true,
    ]
    _ = file.requestDownload(options: options) { filename, error in
      savedName = filename
      downloadError = error
      done.signal()
    }
    if done.wait(timeout: .now() + 120) == .timedOut {
      return fail("Read: camera timed out")
    }
    if let downloadError {
      return fail("Read: \(downloadError.localizedDescription)")
    }
    // The camera may refuse the name; move whatever it saved into place.
    if let savedName, savedName != destURL.lastPathComponent {
      let saved = dir.appendingPathComponent(savedName)
      do {
        if FileManager.default.fileExists(atPath: dest) {
          try FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.moveItem(at: saved, to: destURL)
      } catch {
        return fail("Write: \(error.localizedDescription)")
      }
    }
    guard FileManager.default.fileExists(atPath: dest) else {
      return fail("Write: download finished but file is missing")
    }
    return ["source": source, "dest": dest, "ok": true]
  }

  private func release() {
    filesByKey.removeAll()
    for camera in cameras where camera.hasOpenSession {
      camera.requestCloseSession()
    }
  }

  private func finishOpen(key: String, error: String?) {
    let waiters = openWaiters.removeValue(forKey: key) ?? []
    waiters.forEach { $0(error) }
  }

  private func key(for device: ICDevice) -> String {
    device.uuidString ?? device.name ?? "camera"
  }

  // MARK: - ICDeviceBrowserDelegate

  func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
    DispatchQueue.main.async {
      guard let camera = device as? ICCameraDevice else { return }
      if !self.cameras.contains(where: { $0 === camera }) {
        self.cameras.append(camera)
      }
      NSLog("CameraIngest: found \(camera.name ?? "?") transport=\(camera.transportType ?? "?")")
      if !moreComing { self.fireEnumerated() }
    }
  }

  func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
    DispatchQueue.main.async {
      self.cameras.removeAll { $0 === device }
      let key = self.key(for: device)
      self.catalogReady.remove(key)
      self.finishOpen(key: key, error: "Camera disconnected")
    }
  }

  private func fireEnumerated() {
    enumerated = true
    let waiters = enumerateWaiters
    enumerateWaiters.removeAll()
    waiters.forEach { $0() }
  }

  // MARK: - ICDeviceDelegate

  func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
    DispatchQueue.main.async {
      self.finishOpen(key: self.key(for: device), error: error?.localizedDescription)
    }
  }

  func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {
    DispatchQueue.main.async { self.catalogReady.remove(self.key(for: device)) }
  }

  func didRemove(_ device: ICDevice) {
    DispatchQueue.main.async {
      let key = self.key(for: device)
      self.catalogReady.remove(key)
      self.finishOpen(key: key, error: "Camera disconnected")
    }
  }

  // MARK: - ICCameraDeviceDelegate

  func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
    DispatchQueue.main.async {
      let key = self.key(for: device)
      self.catalogReady.insert(key)
      let waiters = self.catalogWaiters.removeValue(forKey: key) ?? []
      waiters.forEach { $0() }
    }
  }

  func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {}
  func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}
  func cameraDevice(
    _ camera: ICCameraDevice,
    didReceiveThumbnail thumbnail: CGImage?,
    for item: ICCameraItem,
    error: Error?
  ) {}
  func cameraDevice(
    _ camera: ICCameraDevice,
    didReceiveMetadata metadata: [AnyHashable: Any]?,
    for item: ICCameraItem,
    error: Error?
  ) {}
  func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}
  func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
  func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}
  func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}
  func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}

  /// Skip thumbnails/metadata we never use; keeps the PTP pipe free.
  func cameraDevice(_ cameraDevice: ICCameraDevice, shouldGetThumbnailOf item: ICCameraItem) -> Bool {
    false
  }

  func cameraDevice(_ cameraDevice: ICCameraDevice, shouldGetMetadataOf item: ICCameraItem) -> Bool {
    false
  }
}
