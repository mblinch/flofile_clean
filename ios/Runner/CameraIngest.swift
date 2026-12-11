import Flutter
import ImageCaptureCore
import ImageIO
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
/// - native → Dart `cameraAttached` {id, name} when a camera is plugged in
///   while the app runs (only once access was granted, so launch never
///   prompts for it)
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
  private var closeWaiters: [String: [() -> Void]] = [:]
  private var fileWaiters: [String: [() -> Void]] = [:]
  /// `camera://…` key → file from the last listing.
  private var filesByKey: [String: ICCameraFile] = [:]
  /// Cameras already announced via `cameraAttached` (cleared on unplug).
  private var announced = Set<String>()
  /// Thumbnails go over the camera's single PTP pipe one at a time, and
  /// never alongside downloads (that made downloads fail with -9934).
  private let thumbQueue = DispatchQueue(
    label: "flofile.cameraIngest.thumbs",
    qos: .userInitiated
  )
  /// Bumped when an import starts; queued thumbnail work then skips.
  private var thumbGeneration = 0
  private let thumbLock = NSLock()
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
      case "thumbnail":
        let path = args?["path"] as? String ?? ""
        guard let file = self.filesByKey[path] else {
          result(nil)
          return
        }
        self.thumbnail(of: file) { data in
          DispatchQueue.main.async {
            result(data.map { FlutterStandardTypedData(bytes: $0) })
          }
        }
      case "connectedCameras":
        // No prompt: only report what we may already see.
        if self.browser.contentsAuthorizationStatus == .authorized {
          self.startBrowsing()
          result(self.cameraPayload())
        } else {
          result([])
        }
      case "release":
        self.release()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    // Watch for cameras from launch so plugging one in asks for access (and
    // then offers an import) right away, on any screen.
    let status = browser.contentsAuthorizationStatus
    if status != .denied && status != .restricted {
      startBrowsing()
    }
  }

  /// Preview for the review grid. Reads the head of the file and pulls out
  /// the EXIF thumbnail every camera JPEG carries; falls back to asking
  /// ImageCaptureCore for one. Serial on [thumbQueue]; skipped once an
  /// import has started.
  private func thumbnail(of file: ICCameraFile, done: @escaping (Data?) -> Void) {
    thumbLock.lock()
    let generation = thumbGeneration
    thumbLock.unlock()
    thumbQueue.async { [weak self] in
      guard let self else { return done(nil) }
      self.thumbLock.lock()
      let stale = generation != self.thumbGeneration
      self.thumbLock.unlock()
      if stale { return done(nil) }

      let headLength = min(file.fileSize > 0 ? file.fileSize : 196_608, 196_608)
      var head: Data?
      let readDone = DispatchSemaphore(value: 0)
      file.requestReadData(atOffset: 0, length: headLength) { data, error in
        if data == nil {
          NSLog("CameraIngest: head read failed \(file.name ?? "?") error=\(String(describing: error))")
        }
        head = data
        readDone.signal()
      }
      _ = readDone.wait(timeout: .now() + 8)
      if let head, let thumb = embeddedJpegThumbnail(in: head) {
        return done(thumb)
      }

      var fallback: Data?
      let thumbDone = DispatchSemaphore(value: 0)
      file.requestThumbnailData(options: [.imageSourceThumbnailMaxPixelSize: 320]) { data, error in
        if data == nil {
          NSLog("CameraIngest: thumbnail request failed \(file.name ?? "?") error=\(String(describing: error))")
        }
        fallback = data
        thumbDone.signal()
      }
      _ = thumbDone.wait(timeout: .now() + 8)
      done(fallback)
    }
  }

  private func startBrowsing() {
    guard !browsing else { return }
    browsing = true
    enumerated = false
    browser.start()
  }

  private func announce(_ camera: ICCameraDevice) {
    guard camera.transportType == ICDeviceTransport.transportTypeUSB.rawValue,
      !camera.isAccessRestrictedAppleDevice
    else { return }
    let key = self.key(for: camera)
    guard announced.insert(key).inserted else { return }
    // First camera ever: iOS asks for access now, not at the first Import.
    authorize { [weak self] granted in
      guard let self else { return }
      guard granted else {
        self.announced.remove(key)
        return
      }
      self.sendAttached(key: key, name: camera.name ?? "Camera")
    }
  }

  private func sendAttached(key: String, name: String) {
    channel?.invokeMethod(
      "cameraAttached",
      arguments: ["id": key, "name": name]
    )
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
      self.startBrowsing()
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
    camera.delegate = self
    openSession(camera, key: id) { [weak self] error in
      guard let self else { return }
      if let error {
        result(FlutterError(code: "session", message: error, details: nil))
        return
      }
      self.collect(camera, key: id, reconnected: false, result: result)
    }
  }

  /// Waits for the catalog, then for files to actually arrive. If the list
  /// is still empty, closes the session and opens a fresh one once (what
  /// Photos effectively does: a Sony a1 II often shows its files only on
  /// the second session).
  private func collect(
    _ camera: ICCameraDevice,
    key: String,
    reconnected: Bool,
    result: @escaping FlutterResult
  ) {
    waitForCatalog(camera, key: key) {
      self.waitForFiles(camera, key: key, seconds: reconnected ? 8 : 4) {
        let entries = self.jpegEntries(camera, key: key)
        if !entries.isEmpty {
          result(entries)
          return
        }
        if reconnected {
          result(FlutterError(
            code: "empty",
            message: self.emptyReason(camera),
            details: self.emptyDetails(camera, reconnected: true)
          ))
          return
        }
        NSLog("CameraIngest: \(camera.name ?? "camera") empty on first session; reconnecting")
        self.reconnect(camera, key: key) { error in
          if let error {
            result(FlutterError(code: "session", message: error, details: nil))
            return
          }
          self.collect(camera, key: key, reconnected: true, result: result)
        }
      }
    }
  }

  /// Opens a session (or reuses an open one). Times out after 20 s.
  private func openSession(
    _ camera: ICCameraDevice,
    key: String,
    _ done: @escaping (String?) -> Void
  ) {
    if camera.hasOpenSession {
      done(nil)
      return
    }
    var fired = false
    let once: (String?) -> Void = { error in
      guard !fired else { return }
      fired = true
      done(error)
    }
    openWaiters[key, default: []].append(once)
    camera.requestOpenSession()
    // Camera asleep or busy: don't hang the ingest screen forever.
    DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
      once("Camera did not respond. Wake it and try again.")
    }
  }

  /// Closes the session, then opens a new one.
  private func reconnect(
    _ camera: ICCameraDevice,
    key: String,
    _ done: @escaping (String?) -> Void
  ) {
    catalogReady.remove(key)
    filesByKey.removeAll()
    var fired = false
    let reopen: () -> Void = { [weak self] in
      guard let self, !fired else { return }
      fired = true
      // Give the camera a moment between sessions.
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
        self.openSession(camera, key: key, done)
      }
    }
    guard camera.hasOpenSession else {
      reopen()
      return
    }
    closeWaiters[key, default: []].append(reopen)
    camera.requestCloseSession()
    DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: reopen)
  }

  /// Returns once the camera has listed files, or after [seconds].
  private func waitForFiles(
    _ camera: ICCameraDevice,
    key: String,
    seconds: Double,
    _ done: @escaping () -> Void
  ) {
    if !allFiles(camera).isEmpty {
      done()
      return
    }
    var fired = false
    let once: () -> Void = {
      guard !fired else { return }
      fired = true
      // Let the rest of a burst of additions land.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: done)
    }
    fileWaiters[key, default: []].append(once)
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: once)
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

  /// Every file the camera has listed: the flat `mediaFiles` list plus a
  /// walk of the folder tree, in case a body only fills in one of them.
  private func allFiles(_ camera: ICCameraDevice) -> [ICCameraFile] {
    var seen = Set<ObjectIdentifier>()
    var out: [ICCameraFile] = []
    func add(_ item: ICCameraItem) {
      if let file = item as? ICCameraFile {
        if seen.insert(ObjectIdentifier(file)).inserted { out.append(file) }
      } else if let folder = item as? ICCameraFolder {
        folder.contents?.forEach(add)
      }
    }
    camera.mediaFiles?.forEach(add)
    camera.contents?.forEach(add)
    return out
  }

  private func jpegEntries(_ camera: ICCameraDevice, key: String) -> [[String: Any]] {
    filesByKey.removeAll()
    var out: [[String: Any]] = []
    for (index, file) in allFiles(camera).enumerated() {
      guard let name = file.name else { continue }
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

  /// What the camera reported, for the crash/diagnostics report.
  private func emptyDetails(_ camera: ICCameraDevice, reconnected: Bool) -> [String: Any] {
    let files = allFiles(camera)
    let exts = Set(files.compactMap { $0.name }.map {
      ($0 as NSString).pathExtension.uppercased()
    }).sorted()
    let topFolders = (camera.contents ?? []).filter { $0 is ICCameraFolder }.count
    return [
      "camera": camera.name ?? "?",
      "files": files.count,
      "mediaFiles": camera.mediaFiles?.count ?? -1,
      "topLevelItems": camera.contents?.count ?? -1,
      "topLevelFolders": topFolders,
      "types": exts.joined(separator: ","),
      "catalogPercent": camera.contentCatalogPercentCompleted,
      "reconnected": reconnected,
      "hasOpenSession": camera.hasOpenSession,
      "capabilities": camera.capabilities.count,
    ]
  }

  /// Why a camera listing found no JPEGs, worded for the photographer.
  private func emptyReason(_ camera: ICCameraDevice) -> String {
    let name = camera.name ?? "The camera"
    let files = allFiles(camera).compactMap { $0.name }
    let exts = Set(files.map { ($0 as NSString).pathExtension.uppercased() }).sorted()
    NSLog("CameraIngest: \(name) no JPEGs; \(files.count) files, types \(exts), catalog \(camera.contentCatalogPercentCompleted)%")
    if files.isEmpty {
      let sony = name.lowercased().contains("ilce") || name.lowercased().contains("sony")
      if sony {
        return "\(name) isn't sharing any photos with the iPhone. Check USB Connection Mode is MTP, USB Power Supply is Off and PC Remote is Off, then unplug and plug back in. Still stuck? Set USB Connection Mode to Mass Storage and pick the camera in Files."
      }
      return "\(name) isn't sharing any photos with the iPhone. Set the camera's USB mode to MTP/PTP, make sure a card is in, then unplug and plug back in."
    }
    let list = exts.filter { !$0.isEmpty }.joined(separator: ", ")
    return "Found \(files.count) files on \(name) (\(list)) but no JPEGs. Flo File imports JPEGs: set the camera's file format to JPEG or RAW+JPEG."
  }

  // MARK: - Import

  /// Runs on [importQueue]; one file at a time (PTP is a single pipe).
  private func importJpegs(
    items: [[String: Any]],
    destFolder: String,
    files: [String: ICCameraFile]
  ) -> [[String: Any]] {
    // Stop queued thumbnails and wait out the one in flight, so downloads
    // have the camera to themselves.
    thumbLock.lock()
    thumbGeneration += 1
    thumbLock.unlock()
    thumbQueue.sync {}

    var out: [[String: Any]] = []
    for item in items {
      let source = item["source"] as? String ?? ""
      let dest = item["dest"] as? String ?? ""
      var payload = importOne(source: source, dest: dest, file: files[source])
      // Cameras sometimes refuse a transfer right after another (-9934
      // "download failed"); a short pause and a retry usually gets it.
      for delay in [0.6, 1.5] where payload["ok"] as? Bool != true {
        Thread.sleep(forTimeInterval: delay)
        payload = importOne(source: source, dest: dest, file: files[source])
      }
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
      self.announce(camera)
      if !moreComing { self.fireEnumerated() }
    }
  }

  func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
    DispatchQueue.main.async {
      self.cameras.removeAll { $0 === device }
      let key = self.key(for: device)
      if self.announced.remove(key) != nil {
        self.channel?.invokeMethod("cameraDetached", arguments: ["id": key])
      }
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
    DispatchQueue.main.async {
      let key = self.key(for: device)
      self.catalogReady.remove(key)
      let waiters = self.closeWaiters.removeValue(forKey: key) ?? []
      waiters.forEach { $0() }
    }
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

  func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
    DispatchQueue.main.async {
      guard items.contains(where: { $0 is ICCameraFile }) else { return }
      let waiters = self.fileWaiters.removeValue(forKey: self.key(for: camera)) ?? []
      waiters.forEach { $0() }
    }
  }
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

/// The EXIF thumbnail (a small JPEG) inside the first bytes of a camera
/// JPEG, or nil. Shared with [CardVolumePicker].
func embeddedJpegThumbnail(in data: Data) -> Data? {
  let bytes = [UInt8](data)
  guard bytes.count > 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { return nil }
  var start: Int?
  var i = 2
  while i + 2 < bytes.count {
    if bytes[i] == 0xFF, bytes[i + 1] == 0xD8, bytes[i + 2] == 0xFF {
      start = i
      break
    }
    i += 1
  }
  guard let start else { return nil }
  var j = start + 2
  while j + 1 < bytes.count {
    if bytes[j] == 0xFF, bytes[j + 1] == 0xD9 {
      let thumb = Data(bytes[start...(j + 1)])
      guard let image = UIImage(data: thumb) else { return nil }
      return uprightThumbnail(image, orientation: exifOrientation(in: data)) ?? thumb
    }
    j += 1
  }
  return nil
}

/// EXIF orientation of the main image (1 = upright) from the file head.
private func exifOrientation(in head: Data) -> UInt32 {
  guard let source = CGImageSourceCreateWithData(head as CFData, nil),
    let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
  else { return 1 }
  if let value = props[kCGImagePropertyOrientation] as? UInt32 { return value }
  if let value = props[kCGImagePropertyOrientation] as? Int { return UInt32(value) }
  return 1
}

/// The EXIF thumbnail is stored as shot (sensor-up); turn portrait shots
/// upright so the review grid shows them the right way round.
private func uprightThumbnail(_ image: UIImage, orientation: UInt32) -> Data? {
  guard orientation > 1, orientation <= 8, let cg = image.cgImage else { return nil }
  let map: [UInt32: UIImage.Orientation] = [
    2: .upMirrored, 3: .down, 4: .downMirrored, 5: .leftMirrored,
    6: .right, 7: .rightMirrored, 8: .left,
  ]
  let oriented = UIImage(cgImage: cg, scale: 1, orientation: map[orientation] ?? .up)
  let format = UIGraphicsImageRendererFormat()
  format.scale = 1
  let upright = UIGraphicsImageRenderer(size: oriented.size, format: format).image { _ in
    oriented.draw(in: CGRect(origin: .zero, size: oriented.size))
  }
  return upright.jpegData(compressionQuality: 0.8)
}
