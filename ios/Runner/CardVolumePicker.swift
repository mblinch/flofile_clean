import Darwin
import Flutter
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// iOS USB/SD card volume grant via UIDocumentPicker + security-scoped bookmark.
///
/// Apple will not let apps list OTG mounts as plain paths. This helper:
/// 1. Tries the last granted card bookmark (skips the picker when still mounted)
/// 2. Otherwise presents a folder picker, preferring that volume when known
/// 3. Keeps security-scoped access alive until Dart calls `releaseAccess`
/// 4. Recursively lists JPEGs under the entire granted URL (whole card when the
///    volume root was picked) — DCIM does not need to be picked separately
final class CardVolumePicker: NSObject, UIDocumentPickerDelegate,
  UIAdaptivePresentationControllerDelegate
{
  static let shared = CardVolumePicker()

  private let bookmarkDefaultsKey = "flofile.cardVolume.bookmark"
  private var channel: FlutterMethodChannel?
  private var pendingResult: FlutterResult?
  /// The exact URL object from the picker (or a bookmark resolved and started
  /// while the reader is mounted). Never rebuilt from a path string.
  private var activeScopedURL: URL?
  /// True when we successfully started scoped access for [activeScopedURL].
  private var holdingSecurityScope = false
  /// Where [activeScopedURL] came from: "picker", "pickerBookmark", "bookmark".
  private var scopeSource = "none"
  /// Result of startAccessing in didPickDocumentsAt. nil when not picked.
  private var pickStartOK: Bool?
  /// List / copy / import calls in flight (main thread only). Release waits
  /// until this reaches zero so the scope survives the whole ingest.
  private var busyCount = 0
  private var releaseDeferred = false
  /// JPEG URLs from the last listing. Copy must use these URL objects —
  /// reopening the path from Dart cannot read a security-scoped card.
  private var jpegURLsByPath: [String: URL] = [:]
  /// Same URLs keyed by lowercased file name, for when the Dart path string
  /// does not match `url.path` (standardized vs security-scoped path).
  private var jpegURLsByName: [String: [URL]] = [:]
  private let urlLock = NSLock()
  private var protectSamplesLogged = 0
  private let importQueue = DispatchQueue(
    label: "flofile.cardVolume.import",
    qos: .userInitiated
  )

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "caption_writer/card_volume",
      binaryMessenger: messenger
    )
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterMethodNotImplemented)
        return
      }
      switch call.method {
      case "resolveSavedCard":
        result(self.resolveSavedCardPath())
      case "hasSavedCard":
        result(self.savedCardStillMounted())
      case "pickCardVolume":
        DispatchQueue.main.async {
          self.presentPicker(result: result)
        }
      case "listJpegs":
        // Off the main thread. NSFileCoordinator deadlocks if the platform
        // channel blocks the main thread while the file provider waits for it.
        self.beginBusy()
        DispatchQueue.global(qos: .userInitiated).async {
          let entries = self.listJpegEntriesUnderActiveCard()
          DispatchQueue.main.async {
            self.endBusy()
            result(entries)
          }
        }
      case "copyCardFile":
        let args = call.arguments as? [String: Any]
        let source = args?["source"] as? String ?? ""
        let dest = args?["dest"] as? String ?? ""
        // startAccessingSecurityScopedResource is not thread-safe. The picker
        // starts it on main; a read on this worker fails with a permission
        // error unless this same thread starts access on the same URL first.
        self.beginBusy()
        DispatchQueue.global(qos: .userInitiated).async {
          let copied = self.copyCardFile(fromPath: source, toPath: dest)
          DispatchQueue.main.async {
            self.endBusy()
            result(copied)
          }
        }
      case "importLockedJpegs":
        let args = call.arguments as? [String: Any]
        let destFolder = args?["destFolder"] as? String ?? ""
        let items = args?["items"] as? [[String: Any]] ?? []
        // One serial queue for the whole batch. Each file claims the card
        // scope on this queue, reads into NSTemporaryDirectory, then moves
        // into the session folder.
        self.beginBusy()
        self.importQueue.async {
          let results = self.importLockedJpegs(items: items, destFolder: destFolder)
          DispatchQueue.main.async {
            self.endBusy()
            result(results)
          }
        }
      case "thumbnail":
        let path = (call.arguments as? [String: Any])?["path"] as? String ?? ""
        self.beginBusy()
        self.importQueue.async {
          let data = self.thumbnail(forPath: path)
          DispatchQueue.main.async {
            self.endBusy()
            result(data.map { FlutterStandardTypedData(bytes: $0) })
          }
        }
      case "probeFileLocked":
        guard let path = call.arguments as? String, !path.isEmpty else {
          result(false)
          return
        }
        result(self.probeFileLocked(atPath: path))
      case "releaseAccess":
        self.releaseAccess()
        result(nil)
      case "clearSavedCard":
        self.clearSavedCard()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// Re-open the last card volume if the bookmark still resolves and is listable.
  ///
  /// When the bookmark's startAccessing fails this returns nil so Dart shows
  /// the picker instead of reading the card with no scope.
  private func resolveSavedCardPath() -> String? {
    if busyCount > 0, let current = activeScopedURL {
      NSLog("CardVolumePicker: resolveSavedCard during ingest; keeping \(scopeSource) scope")
      return current.path
    }
    releaseAccess()
    guard let url = resolveBookmarkURL() else { return nil }
    let started = url.startAccessingSecurityScopedResource()
    NSLog("CardVolumePicker: bookmark startAccessing \(url.path) → \(started)")
    guard started else { return nil }
    // Confirm we can actually list (card still plugged in).
    do {
      _ = try FileManager.default.contentsOfDirectory(
        at: url,
        includingPropertiesForKeys: nil,
        options: [.skipsHiddenFiles]
      )
    } catch {
      NSLog("CardVolumePicker: resolveSavedCard list failed: \(error)")
      url.stopAccessingSecurityScopedResource()
      return nil
    }
    activeScopedURL = url
    holdingSecurityScope = true
    scopeSource = "bookmark"
    pickStartOK = nil
    return url.path
  }

  /// Saved bookmark still opens and lists. Leaves any active session alone.
  private func savedCardStillMounted() -> Bool {
    if activeScopedURL != nil { return true }
    guard let url = resolveBookmarkURL() else { return false }
    let started = url.startAccessingSecurityScopedResource()
    defer { if started { url.stopAccessingSecurityScopedResource() } }
    guard started else { return false }
    return (try? FileManager.default.contentsOfDirectory(
      at: url,
      includingPropertiesForKeys: nil,
      options: [.skipsHiddenFiles]
    )) != nil
  }

  private func beginBusy() {
    busyCount += 1
  }

  private func endBusy() {
    busyCount = max(0, busyCount - 1)
    if busyCount == 0 && releaseDeferred {
      releaseDeferred = false
      NSLog("CardVolumePicker: running deferred releaseAccess")
      releaseAccess()
    }
  }

  private func presentPicker(result: @escaping FlutterResult) {
    if pendingResult != nil {
      result(
        FlutterError(
          code: "already_picking",
          message: "Card picker already open",
          details: nil
        )
      )
      return
    }
    // Do not release here: the previous session is dropped in didPick once a
    // new URL is actually started, so nothing races a list or import.
    pendingResult = result

    let picker: UIDocumentPickerViewController
    if #available(iOS 14.0, *) {
      picker = UIDocumentPickerViewController(
        forOpeningContentTypes: [UTType.folder],
        asCopy: false
      )
    } else {
      picker = UIDocumentPickerViewController(
        documentTypes: ["public.folder"],
        in: .open
      )
    }
    picker.delegate = self
    picker.allowsMultipleSelection = false
    picker.shouldShowFileExtensions = true
    // directoryURL stays unset: a bookmark-resolved hint can hand back a URL
    // that does not carry this pick's sandbox grant.
    picker.presentationController?.delegate = self

    guard let host = topViewController() else {
      finish(nil)
      return
    }
    host.present(picker, animated: true)
  }

  private func finish(_ path: String?) {
    let callback = pendingResult
    pendingResult = nil
    callback?(path)
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController,
    didPickDocumentsAt urls: [URL]
  ) {
    guard let url = urls.first else {
      finish(nil)
      return
    }
    // Start on main, on the picker's own URL object, and hold it until Dart
    // calls releaseAccess after the import. Worker threads start/stop on
    // this same object, which only bumps the refcount.
    var scoped = url
    var started = url.startAccessingSecurityScopedResource()
    var source = "picker"
    NSLog(
      "CardVolumePicker: picked \(url.path) isFileURL=\(url.isFileURL) dir=\(url.hasDirectoryPath) startAccessing=\(started)"
    )
    if !started, let viaBookmark = bookmarkRoundTrip(url) {
      let retried = viaBookmark.startAccessingSecurityScopedResource()
      NSLog(
        "CardVolumePicker: picker bookmark round-trip \(viaBookmark.path) startAccessing=\(retried)"
      )
      if retried {
        scoped = viaBookmark
        started = true
        source = "pickerBookmark"
      }
    }

    // Drop the previous session only after the new URL is started.
    releaseAccess(force: true)
    activeScopedURL = scoped
    holdingSecurityScope = started
    scopeSource = source
    pickStartOK = started
    if started {
      saveBookmark(for: scoped)
    } else {
      NSLog("CardVolumePicker: startAccessing FAILED for picked card \(url.path)")
    }
    finish(scoped.path)
  }

  /// Bookmark the picker URL and resolve it again. Some providers only hand
  /// out a startable grant on the resolved URL.
  private func bookmarkRoundTrip(_ url: URL) -> URL? {
    do {
      let data = try url.bookmarkData(
        options: [],
        includingResourceValuesForKeys: nil,
        relativeTo: nil
      )
      var stale = false
      return try URL(
        resolvingBookmarkData: data,
        options: [],
        relativeTo: nil,
        bookmarkDataIsStale: &stale
      )
    } catch {
      NSLog("CardVolumePicker: picker bookmark round-trip failed: \(error)")
      return nil
    }
  }

  /// Text for per-row errors: whether the card is open and how it was granted.
  private func scopeDiagnostics(cardScope: Bool) -> String {
    let pick = pickStartOK.map { $0 ? "true" : "false" } ?? "n/a"
    return
      "card open=\(activeScopedURL != nil) source=\(scopeSource) pickStart=\(pick) held=\(holdingSecurityScope) cardScope=\(cardScope)"
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finish(nil)
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    // Swipe-dismiss without didPick / cancel.
    if pendingResult != nil {
      finish(nil)
    }
  }

  /// Walk the granted card while security scope stays held.
  ///
  /// FileManager on a background queue — not NSFileCoordinator. Coordinating a
  /// file-provider folder from this process returns an empty listing (and can
  /// deadlock if it runs on the platform thread). If the picked folder lists
  /// empty, try DCIM / M4ROOT and one nested volume folder.
  ///
  /// Each entry is `["path", "locked", "size"]`. `locked` is camera Protect.
  private func listJpegEntriesUnderActiveCard() -> [[String: Any]] {
    guard let root = activeScopedURL else {
      NSLog("CardVolumePicker: listJpegs with no active scoped URL")
      return []
    }

    // Keep the picker URL's security scope for the whole scan and the copies
    // that follow. Never stopAccess in this method.
    if !holdingSecurityScope {
      _ = beginSecurityScope(for: root)
    }

    urlLock.lock()
    jpegURLsByPath.removeAll()
    jpegURLsByName.removeAll()
    protectSamplesLogged = 0
    urlLock.unlock()

    var found: [String: ProtectSignals] = [:]
    mergeJpegEntries(dfsJpegs(at: root), into: &found)
    NSLog(
      "CardVolumePicker: DFS pass at \(root.lastPathComponent) → \(found.count)"
    )

    if found.isEmpty {
      mergeJpegEntries(enumerateJpegs(at: root), into: &found)
      NSLog(
        "CardVolumePicker: enumerator pass at \(root.lastPathComponent) → \(found.count)"
      )
    }

    if found.isEmpty {
      for name in ["DCIM", "dcim", "M4ROOT", "m4root"] {
        let sub = directoryURL(root).appendingPathComponent(name, isDirectory: true)
        let before = found.count
        mergeJpegEntries(dfsJpegs(at: sub), into: &found)
        if found.count == before {
          mergeJpegEntries(enumerateJpegs(at: sub), into: &found)
        }
        NSLog(
          "CardVolumePicker: explicit \(name) fallback → \(found.count) total"
        )
      }
    }

    // Picked the reader location whose child is the volume, not DCIM itself.
    if found.isEmpty {
      let children = listChildren(root)
      NSLog("CardVolumePicker: root child count \(children.count)")
      for child in children where isDirectory(child) {
        let name = child.lastPathComponent
        let lower = name.lowercased()
        if lower == "dcim" || lower == "m4root" {
          mergeJpegEntries(dfsJpegs(at: child), into: &found)
          NSLog("CardVolumePicker: child \(name) → \(found.count) total")
          continue
        }
        if isSkippedDirectoryName(lower) { continue }
        for marker in ["DCIM", "dcim", "M4ROOT", "m4root"] {
          let sub = child.appendingPathComponent(marker, isDirectory: true)
          let before = found.count
          mergeJpegEntries(dfsJpegs(at: sub), into: &found)
          if found.count != before {
            NSLog(
              "CardVolumePicker: nested \(name)/\(marker) → \(found.count) total"
            )
          }
        }
      }
    }

    let lockedByPath = finalizeLocked(found, root: root)
    let out = found.keys.sorted().map { path -> [String: Any] in
      let size = cachedURL(for: path).flatMap { fileSize(at: $0) } ?? 0
      return ["path": path, "locked": lockedByPath[path] == true, "size": size]
    }
    let lockedCount = out.filter { ($0["locked"] as? Bool) == true }.count
    NSLog(
      "CardVolumePicker: listed \(out.count) JPEGs (\(lockedCount) locked) under \(root.path) (scope held=\(holdingSecurityScope))"
    )
    return out
  }

  private func mergeJpegEntries(
    _ entries: [[String: Any]],
    into found: inout [String: ProtectSignals]
  ) {
    for entry in entries {
      guard let path = entry["path"] as? String, !path.isEmpty else { continue }
      if found[path] == nil, let signals = entry["signals"] as? ProtectSignals {
        found[path] = signals
      }
    }
  }

  /// Raw camera-Protect observations. Locked is decided after the whole card
  /// is listed — a signal that is true for every file is the file provider
  /// hiding attributes, not Protect.
  private struct ProtectSignals {
    var userImmutable = false
    var systemImmutable = false
    var ufImmutable = false
    var nsImmutable = false
    var ownerWriteCleared = false
    var ownerWriteSet = false
    /// nil when the provider did not answer.
    var isWritable: Bool? = nil
  }

  private struct FlagAttrBuf {
    var length: UInt32 = 0
    var flags: UInt32 = 0
  }

  /// DCF Protect is the FAT/exFAT read-only attribute — not MakerNotes.
  ///
  /// The iOS Files provider usually does not put that bit in `st_flags` or the
  /// POSIX mode (every JPEG looks writable, so a locked-only ingest copies
  /// nothing). Read each URL resource on its own so one missing key does not
  /// drop the others. `isUserImmutable` is how this provider surfaces Protect
  /// when lstat cannot.
  private func cameraProtectSignals(at fileURL: URL) -> ProtectSignals {
    var signals = ProtectSignals()
    let path = fileURL.path

    var st = stat()
    if lstat(path, &st) == 0 {
      let flags = st.st_flags
      if (flags & UInt32(UF_IMMUTABLE)) != 0 || (flags & UInt32(SF_IMMUTABLE)) != 0 {
        signals.ufImmutable = true
      }
      if (st.st_mode & S_IWUSR) == 0 {
        signals.ownerWriteCleared = true
      } else {
        signals.ownerWriteSet = true
      }
    }
    if immutableFlags(atPath: path) {
      signals.ufImmutable = true
    }

    // Separate fetches: a combined resourceValues(forKeys:) throws away every
    // key when the provider rejects one of them.
    if boolResource(fileURL, key: .isUserImmutableKey) == true {
      signals.userImmutable = true
    }
    if boolResource(fileURL, key: .isSystemImmutableKey) == true {
      signals.systemImmutable = true
    }
    if let writable = boolResource(fileURL, key: .isWritableKey) {
      signals.isWritable = writable
    }

    if let attrs = try? FileManager.default.attributesOfItem(atPath: path) {
      if (attrs[.immutable] as? Bool) == true {
        signals.nsImmutable = true
      }
      if let perms = attrs[.posixPermissions] as? NSNumber {
        if (perms.uint16Value & 0o200) == 0 {
          signals.ownerWriteCleared = true
        } else {
          signals.ownerWriteSet = true
        }
      }
    }

    if protectSamplesLogged < 6 {
      protectSamplesLogged += 1
      NSLog(
        "CardVolumePicker: protect sample \(fileURL.lastPathComponent) userImm=\(signals.userImmutable) sysImm=\(signals.systemImmutable) uf=\(signals.ufImmutable) nsImm=\(signals.nsImmutable) ownerCleared=\(signals.ownerWriteCleared) writable=\(String(describing: signals.isWritable))"
      )
    }
    return signals
  }

  /// True / false when the key is a Bool. nil when the provider omits it.
  private func boolResource(_ url: URL, key: URLResourceKey) -> Bool? {
    if let values = try? url.resourceValues(forKeys: [key]) {
      switch key {
      case .isUserImmutableKey:
        if let value = values.isUserImmutable { return value }
      case .isSystemImmutableKey:
        if let value = values.isSystemImmutable { return value }
      case .isWritableKey:
        if let value = values.isWritable { return value }
      default:
        break
      }
    }
    var object: AnyObject?
    do {
      try (url as NSURL).getResourceValue(&object, forKey: key)
    } catch {
      return nil
    }
    return object as? Bool
  }

  /// Decide Protect after every JPEG is observed.
  ///
  /// Immutable keys are per-file and win outright. Owner-write and isWritable
  /// are used only when the card actually differs between files, or when a
  /// throwaway file can be created on the card (the scope itself is writable,
  /// so a JPEG that still says not-writable is Protect — including a card
  /// where every keeper is protected). A scope that cannot create a file does
  /// not turn every JPEG into a locked photo.
  private func finalizeLocked(
    _ found: [String: ProtectSignals],
    root: URL
  ) -> [String: Bool] {
    let anyImmutable = found.values.contains {
      $0.userImmutable || $0.systemImmutable || $0.ufImmutable || $0.nsImmutable
    }
    let anyOwnerSet = found.values.contains { $0.ownerWriteSet }
    let anyOwnerCleared = found.values.contains { $0.ownerWriteCleared }
    let ownerDiffers = anyOwnerSet && anyOwnerCleared
    let anyWritableFile = found.values.contains { $0.isWritable == true }
    let anyNotWritableFile = found.values.contains { $0.isWritable == false }
    let writableDiffers = anyWritableFile && anyNotWritableFile

    var scopeCanWrite = false
    if anyNotWritableFile && !writableDiffers && !anyImmutable {
      scopeCanWrite = probeDirectoryWritable(root)
    }

    var locked: [String: Bool] = [:]
    for (path, signals) in found {
      var isLocked =
        signals.userImmutable || signals.systemImmutable || signals.ufImmutable
        || signals.nsImmutable
      if ownerDiffers && signals.ownerWriteCleared {
        isLocked = true
      }
      if signals.isWritable == false && (writableDiffers || scopeCanWrite) {
        isLocked = true
      }
      locked[path] = isLocked
    }
    let lockedCount = locked.values.filter { $0 }.count
    NSLog(
      "CardVolumePicker: protect summary jpegs=\(found.count) immutableHits=\(anyImmutable) ownerDiffers=\(ownerDiffers) writableDiffers=\(writableDiffers) scopeCanWrite=\(scopeCanWrite) locked=\(lockedCount)"
    )
    return locked
  }

  /// Create and delete a dotfile on the card. Success means the security scope
  /// can write, so per-file `isWritable == false` is camera Protect rather than
  /// a read-only grant.
  private func probeDirectoryWritable(_ root: URL) -> Bool {
    let dirs = [
      directoryURL(root),
      directoryURL(root).appendingPathComponent("DCIM", isDirectory: true),
    ]
    for dir in dirs {
      let probe = dir.appendingPathComponent(".flofile_write_probe")
      do {
        try Data([0x46]).write(to: probe, options: .atomic)
        try? FileManager.default.removeItem(at: probe)
        NSLog(
          "CardVolumePicker: directory write probe succeeded in \(dir.lastPathComponent)"
        )
        return true
      } catch {
        NSLog(
          "CardVolumePicker: directory write probe failed in \(dir.lastPathComponent): \(error)"
        )
      }
    }
    return false
  }

  private func probeFileLocked(atPath path: String) -> Bool {
    let signals = cameraProtectSignals(at: URL(fileURLWithPath: path))
    return signals.userImmutable || signals.systemImmutable || signals.ufImmutable
      || signals.nsImmutable || signals.ownerWriteCleared
  }

  /// `getattrlist` flags. File-provider URLs often omit `st_flags` from lstat
  /// while still reporting UF_IMMUTABLE here (camera Protect / FAT read-only).
  private func immutableFlags(atPath path: String) -> Bool {
    var attrList = attrlist()
    memset(&attrList, 0, MemoryLayout<attrlist>.size)
    attrList.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
    attrList.commonattr = attrgroup_t(ATTR_CMN_FLAGS)
    var buffer = FlagAttrBuf()
    let size = MemoryLayout<FlagAttrBuf>.size
    let result = withUnsafeMutablePointer(to: &buffer) { ptr -> Int32 in
      ptr.withMemoryRebound(to: UInt8.self, capacity: size) { raw in
        getattrlist(path, &attrList, raw, size, 0)
      }
    }
    if result != 0 { return false }
    let flags = buffer.flags
    return (flags & UInt32(UF_IMMUTABLE)) != 0 || (flags & UInt32(SF_IMMUTABLE)) != 0
  }

  private func fileSize(at fileURL: URL) -> Int {
    if let vals = try? fileURL.resourceValues(forKeys: [.fileSizeKey]),
      let size = vals.fileSize
    {
      return size
    }
    if let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
      let size = attrs[.size] as? NSNumber
    {
      return size.intValue
    }
    return 0
  }

  /// One `startAccessingSecurityScopedResource` on the calling thread.
  /// Stop only when start returned true, and only on this same thread.
  private struct ScopeClaim {
    let url: URL?
    let started: Bool

    func release() {
      guard started, let url else { return }
      url.stopAccessingSecurityScopedResource()
      NSLog(
        "CardVolumePicker: stopAccessing on \(Thread.isMainThread ? "main" : "worker") \(url.lastPathComponent)"
      )
    }
  }

  /// Claim scope on the calling thread for the exact URL object from the
  /// picker or the JPEG listing. Does not touch the ingest-long main claim.
  private func claimAccess(_ url: URL?) -> ScopeClaim {
    guard let url else { return ScopeClaim(url: nil, started: false) }
    let started = url.startAccessingSecurityScopedResource()
    NSLog(
      "CardVolumePicker: startAccessing on \(Thread.isMainThread ? "main" : "worker") \(url.lastPathComponent) → \(started)"
    )
    return ScopeClaim(url: url, started: started)
  }

  /// Copy one card JPEG into the app sandbox while this thread holds scope.
  ///
  /// The picker calls `startAccessingSecurityScopedResource` on the main
  /// thread. That call is not thread-safe: a worker read of the same URL
  /// fails with a permission error. This method starts access again on the
  /// worker, on the listing URL (and the card root), and stops on this thread.
  ///
  /// While that scope is held, try in order:
  /// 1. `Data(contentsOf:)` with no file coordinator
  /// 2. `FileManager.copyItem` from that same URL
  /// 3. `NSFileCoordinator` reading with options `[]` (never `.forUploading`)
  ///
  /// If those fail, retry the direct read and copy on main, which still holds
  /// the picker's scope. A cache miss re-finds the JPEG under `activeScopedURL`
  /// and never builds `URL(fileURLWithPath:)` for `/private/var`.
  private func copyCardFile(fromPath: String, toPath: String) -> Bool {
    guard !fromPath.isEmpty, !toPath.isEmpty else { return false }

    let rootClaim = claimAccess(activeScopedURL)
    defer { rootClaim.release() }

    guard let srcURL = resolveSourceURL(fromPath) else {
      NSLog("CardVolumePicker: copy failed, no security-scoped URL for \(fromPath)")
      return false
    }
    let fileClaim = claimAccess(srcURL)
    defer { fileClaim.release() }

    guard prepareDest(destPath: toPath, name: srcURL.lastPathComponent) else {
      return false
    }
    let destURL = URL(fileURLWithPath: toPath)
    NSLog(
      "CardVolumePicker: copy \(srcURL.lastPathComponent) on \(Thread.isMainThread ? "main" : "worker") rootAccess=\(rootClaim.started) fileAccess=\(fileClaim.started) path=\(srcURL.path)"
    )

    if readCardFile(from: srcURL, to: destURL) { return true }

    // Worker start can return false when main already holds the only token.
    // Data and copyItem then have to run on main. Coordinator stays off main:
    // it deadlocks if it blocks the thread the file provider needs.
    if !Thread.isMainThread {
      NSLog(
        "CardVolumePicker: worker read failed for \(srcURL.lastPathComponent); retrying Data and copyItem on main"
      )
      var copied = false
      DispatchQueue.main.sync {
        let mainRoot = self.claimAccess(self.activeScopedURL)
        defer { mainRoot.release() }
        let mainFile = self.claimAccess(srcURL)
        defer { mainFile.release() }
        copied = self.tryDirectData(srcURL, destURL)
          || self.tryCopyItem(srcURL, destURL)
      }
      if copied { return true }
    }

    NSLog(
      "CardVolumePicker: copy failed \(srcURL.lastPathComponent) path=\(srcURL.path)"
    )
    return false
  }

  /// Import every requested card JPEG into [destFolder].
  ///
  /// Runs on [importQueue]. Each file is read into the app's own temp folder
  /// while the card scope is held on this thread, checked for bytes, then
  /// moved into the session folder. Read and write failures are reported
  /// separately with the NSError text. Each result is also sent to Dart as
  /// `importProgress` so the ingest list updates per row.
  private func importLockedJpegs(
    items: [[String: Any]],
    destFolder: String
  ) -> [[String: Any]] {
    let destDir = URL(fileURLWithPath: destFolder, isDirectory: true)
    let destClaim = claimAccess(destDir)
    defer { destClaim.release() }

    let tempDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
      .appendingPathComponent("flofile_card_import", isDirectory: true)
    try? FileManager.default.createDirectory(
      at: tempDir,
      withIntermediateDirectories: true
    )
    NSLog(
      "CardVolumePicker: import \(items.count) files → \(destFolder) destScope=\(destClaim.started) card=\(activeScopedURL?.path ?? "nil")"
    )

    var out: [[String: Any]] = []
    for item in items {
      let source = item["source"] as? String ?? ""
      let dest = item["dest"] as? String ?? ""
      let payload = autoreleasepool {
        importOne(source: source, dest: dest, tempDir: tempDir)
      }
      out.append(payload)
      DispatchQueue.main.async {
        self.channel?.invokeMethod("importProgress", arguments: payload)
      }
    }
    return out
  }

  /// Small JPEG preview of a card photo for the review grid. Uses the
  /// camera's embedded EXIF thumbnail when present, so it reads little.
  private func thumbnail(forPath path: String) -> Data? {
    guard !path.isEmpty else { return nil }
    let rootClaim = claimAccess(activeScopedURL)
    defer { rootClaim.release() }
    guard let srcURL = resolveSourceURL(path) else { return nil }
    let fileClaim = claimAccess(srcURL)
    defer { fileClaim.release() }
    // Fast path: the EXIF thumbnail near the start of the file.
    if let handle = try? FileHandle(forReadingFrom: srcURL) {
      defer { try? handle.close() }
      if let head = try? handle.read(upToCount: 196_608),
        let thumb = embeddedJpegThumbnail(in: head)
      {
        return thumb
      }
    }
    guard let source = CGImageSourceCreateWithURL(srcURL as CFURL, nil) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: 320,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
      return nil
    }
    return UIImage(cgImage: image).jpegData(compressionQuality: 0.75)
  }

  private func importOne(source: String, dest: String, tempDir: URL) -> [String: Any] {
    let name = (source as NSString).lastPathComponent
    func fail(_ stage: String, _ message: String) -> [String: Any] {
      NSLog("CardVolumePicker: import \(name) \(stage) failed: \(message)")
      return [
        "source": source, "dest": dest, "ok": false, "stage": stage,
        "error": "\(stage): \(message)",
      ]
    }
    guard !source.isEmpty, !dest.isEmpty else {
      return fail("Read", "empty source or destination path")
    }

    let rootClaim = claimAccess(activeScopedURL)
    defer { rootClaim.release() }
    guard let srcURL = resolveSourceURL(source) else {
      return fail(
        "Read",
        "file not found on card (\(scopeDiagnostics(cardScope: rootClaim.started)))"
      )
    }
    let fileClaim = claimAccess(srcURL)
    defer { fileClaim.release() }

    let tempURL = tempDir.appendingPathComponent(
      UUID().uuidString + "-" + srcURL.lastPathComponent
    )
    defer { try? FileManager.default.removeItem(at: tempURL) }

    var readErrors: [String] = []
    let bytes = readCardFileToTemp(srcURL, tempURL, errors: &readErrors)
    if bytes <= 0 {
      return fail(
        "Read",
        readErrors.joined(separator: " | ")
          + " [\(scopeDiagnostics(cardScope: rootClaim.started)) fileScope=\(fileClaim.started)]"
      )
    }

    let destURL = URL(fileURLWithPath: dest)
    var writeErrors: [String] = []
    if moveTempIntoDest(tempURL, destURL, bytes: bytes, errors: &writeErrors) {
      NSLog("CardVolumePicker: import \(name) ok (\(bytes) bytes)")
      return ["source": source, "dest": dest, "ok": true, "bytes": bytes]
    }
    return fail("Write", writeErrors.joined(separator: " | "))
  }

  /// Read [srcURL] into [tempURL]. Returns the byte count, or 0 with each
  /// attempt's error in [errors].
  private func readCardFileToTemp(
    _ srcURL: URL,
    _ tempURL: URL,
    errors: inout [String]
  ) -> Int {
    func keep(_ data: Data, _ how: String) -> Int {
      guard !data.isEmpty else {
        errors.append("\(how): 0 bytes")
        return 0
      }
      guard data.count >= 3, data[0] == 0xFF, data[1] == 0xD8 else {
        let head = data.prefix(4).map { String(format: "%02X", $0) }.joined(separator: " ")
        errors.append("\(how): not a JPEG (\(data.count) bytes, starts \(head))")
        return 0
      }
      do {
        try data.write(to: tempURL, options: .atomic)
      } catch {
        errors.append("\(how) temp write: \(describe(error))")
        return 0
      }
      let size = fileSize(at: tempURL)
      if size <= 0 {
        errors.append("\(how): temp file empty")
        return 0
      }
      NSLog("CardVolumePicker: read \(srcURL.lastPathComponent) via \(how) (\(size) bytes)")
      return size
    }

    do {
      let data = try Data(contentsOf: srcURL, options: .mappedIfSafe)
      let n = keep(data, "Data")
      if n > 0 { return n }
    } catch {
      errors.append("Data: \(describe(error))")
    }

    do {
      let handle = try FileHandle(forReadingFrom: srcURL)
      defer { try? handle.close() }
      let data = try handle.readToEnd() ?? Data()
      let n = keep(data, "FileHandle")
      if n > 0 { return n }
    } catch {
      errors.append("FileHandle: \(describe(error))")
    }

    try? FileManager.default.removeItem(at: tempURL)
    do {
      try FileManager.default.copyItem(at: srcURL, to: tempURL)
      if hasJpegHeader(tempURL) {
        let size = fileSize(at: tempURL)
        if size > 0 { return size }
        errors.append("copyItem: 0 bytes")
      } else {
        errors.append("copyItem: not a JPEG")
      }
      try? FileManager.default.removeItem(at: tempURL)
    } catch {
      errors.append("copyItem: \(describe(error))")
    }

    var coordinated = 0
    var coordError: NSError?
    var blockError: String?
    NSFileCoordinator().coordinate(
      readingItemAt: srcURL,
      options: [],
      error: &coordError
    ) { readURL in
      if self.isZipOrDirectory(readURL) {
        blockError = "Coordinator: gave \(readURL.lastPathComponent), not a JPEG"
        return
      }
      do {
        let data = try Data(contentsOf: readURL, options: .mappedIfSafe)
        coordinated = keep(data, "Coordinator")
      } catch {
        blockError = "Coordinator read: \(self.describe(error))"
      }
    }
    if coordinated > 0 { return coordinated }
    if let blockError { errors.append(blockError) }
    if let coordError { errors.append("Coordinator: \(describe(coordError))") }
    return 0
  }

  /// Move the verified temp copy into the session folder. Falls back to
  /// copyItem, then a plain Data write, and checks the final size.
  private func moveTempIntoDest(
    _ tempURL: URL,
    _ destURL: URL,
    bytes: Int,
    errors: inout [String]
  ) -> Bool {
    let fm = FileManager.default
    if fm.fileExists(atPath: destURL.path) {
      errors.append("\(destURL.lastPathComponent) already exists in session folder")
      return false
    }
    do {
      try fm.createDirectory(
        at: destURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
    } catch {
      errors.append("session folder: \(describe(error))")
      return false
    }

    func landed(_ how: String) -> Bool {
      let size = fileSize(at: destURL)
      if size == bytes { return true }
      errors.append("\(how): session file has \(size) of \(bytes) bytes")
      try? fm.removeItem(at: destURL)
      return false
    }

    do {
      try fm.moveItem(at: tempURL, to: destURL)
      if landed("move") { return true }
    } catch {
      errors.append("move: \(describe(error))")
    }
    if fm.fileExists(atPath: tempURL.path) {
      do {
        try fm.copyItem(at: tempURL, to: destURL)
        if landed("copy") { return true }
      } catch {
        errors.append("copy: \(describe(error))")
      }
      do {
        let data = try Data(contentsOf: tempURL)
        try data.write(to: destURL, options: .atomic)
        if landed("write") { return true }
      } catch {
        errors.append("write: \(describe(error))")
      }
    }
    return false
  }

  private func describe(_ error: Error) -> String {
    let ns = error as NSError
    var text = "\(ns.domain) \(ns.code) \(ns.localizedDescription)"
    if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
      text += " (underlying \(underlying.domain) \(underlying.code) \(underlying.localizedDescription))"
    }
    return text
  }

  private func prepareDest(destPath: String, name: String) -> Bool {
    let destURL = URL(fileURLWithPath: destPath)
    if FileManager.default.fileExists(atPath: destURL.path) {
      NSLog("CardVolumePicker: dest already exists \(destURL.lastPathComponent)")
      return false
    }
    do {
      try FileManager.default.createDirectory(
        at: destURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
      return true
    } catch {
      logCopyError("dest folder \(name)", error)
      return false
    }
  }

  /// Data, then copyItem, then a coordinator read. Scope is already held.
  private func readCardFile(from srcURL: URL, to destURL: URL) -> Bool {
    if tryDirectData(srcURL, destURL) { return true }
    if tryCopyItem(srcURL, destURL) { return true }
    if tryCoordinatedRead(srcURL, destURL) { return true }
    return false
  }

  private func tryDirectData(_ srcURL: URL, _ destURL: URL) -> Bool {
    clearDest(destURL)
    do {
      let data = try Data(contentsOf: srcURL)
      if data.count < 3 || data[0] != 0xFF || data[1] != 0xD8 {
        NSLog(
          "CardVolumePicker: Data(contentsOf:) \(srcURL.lastPathComponent) is not a JPEG (\(data.count) bytes)"
        )
        return false
      }
      try data.write(to: destURL, options: .atomic)
      if fileSize(at: destURL) > 0 {
        NSLog(
          "CardVolumePicker: Data(contentsOf:) copied \(srcURL.lastPathComponent) (\(data.count) bytes)"
        )
        return true
      }
      NSLog(
        "CardVolumePicker: Data(contentsOf:) wrote an empty file for \(srcURL.lastPathComponent)"
      )
      clearDest(destURL)
      return false
    } catch {
      logCopyError("Data(contentsOf:) \(srcURL.lastPathComponent)", error)
      clearDest(destURL)
      return false
    }
  }

  private func tryCopyItem(_ srcURL: URL, _ destURL: URL) -> Bool {
    clearDest(destURL)
    do {
      try FileManager.default.copyItem(at: srcURL, to: destURL)
      let size = fileSize(at: destURL)
      if size > 0 && hasJpegHeader(destURL) {
        NSLog(
          "CardVolumePicker: copyItem copied \(srcURL.lastPathComponent) (\(size) bytes)"
        )
        return true
      }
      NSLog(
        "CardVolumePicker: copyItem wrote \(size) bytes for \(srcURL.lastPathComponent), not a JPEG"
      )
      clearDest(destURL)
      return false
    } catch {
      logCopyError("copyItem \(srcURL.lastPathComponent)", error)
      clearDest(destURL)
      return false
    }
  }

  /// In-place read. `.forUploading` is not used; it zips USB file-provider JPEGs.
  private func tryCoordinatedRead(_ srcURL: URL, _ destURL: URL) -> Bool {
    clearDest(destURL)
    var copied = false
    var coordError: NSError?
    let coordinator = NSFileCoordinator()
    coordinator.coordinate(
      readingItemAt: srcURL,
      options: [],
      error: &coordError
    ) { readURL in
      NSLog(
        "CardVolumePicker: coordinate [] gave \(readURL.lastPathComponent) path=\(readURL.path)"
      )
      if self.isZipOrDirectory(readURL) {
        NSLog(
          "CardVolumePicker: coordinated read returned \(readURL.lastPathComponent), not a JPEG"
        )
        return
      }
      if self.tryDirectData(readURL, destURL) {
        copied = true
        return
      }
      if self.tryCopyItem(readURL, destURL) {
        copied = true
      }
    }
    if copied { return true }
    if let coordError {
      logCopyError("coordinate [] \(srcURL.lastPathComponent)", coordError)
    } else {
      NSLog(
        "CardVolumePicker: coordinate [] \(srcURL.lastPathComponent) finished without a file"
      )
    }
    clearDest(destURL)
    return false
  }

  private func clearDest(_ destURL: URL) {
    if FileManager.default.fileExists(atPath: destURL.path) {
      try? FileManager.default.removeItem(at: destURL)
    }
  }

  private func hasJpegHeader(_ url: URL) -> Bool {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
    defer { try? handle.close() }
    guard let header = try? handle.read(upToCount: 3), header.count >= 3 else {
      return false
    }
    return header[0] == 0xFF && header[1] == 0xD8
  }

  private func isZipOrDirectory(_ url: URL) -> Bool {
    if url.pathExtension.lowercased() == "zip" { return true }
    if let values = try? url.resourceValues(forKeys: [.isDirectoryKey]),
      values.isDirectory == true
    {
      return true
    }
    return false
  }

  private func logCopyError(_ context: String, _ error: Error) {
    let ns = error as NSError
    NSLog(
      "CardVolumePicker: \(context) failed domain=\(ns.domain) code=\(ns.code) \(ns.localizedDescription)"
    )
    if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
      NSLog(
        "CardVolumePicker: \(context) underlying domain=\(underlying.domain) code=\(underlying.code) \(underlying.localizedDescription)"
      )
    }
  }

  private var listingResourceKeys: [URLResourceKey] {
    [
      .isRegularFileKey,
      .isDirectoryKey,
      .isHiddenKey,
      .isUserImmutableKey,
      .isSystemImmutableKey,
      .isWritableKey,
      .fileSizeKey,
    ]
  }

  /// File-provider folder URLs often have `hasDirectoryPath == false`. Listing
  /// those as files returns nothing. A new URL with the same path still reads
  /// while the picker's security scope is held.
  private func directoryURL(_ url: URL) -> URL {
    if url.hasDirectoryPath { return url }
    return URL(fileURLWithPath: url.path, isDirectory: true)
  }

  private func listChildren(_ url: URL) -> [URL] {
    var tried = Set<String>()
    var empty: [URL]?
    // Prefer a directory URL. A file-shaped security-scoped URL can "succeed"
    // with zero children and hide DCIM.
    let candidates = url.hasDirectoryPath ? [url] : [directoryURL(url), url]
    for candidate in candidates {
      if !tried.insert(candidate.absoluteString).inserted { continue }
      do {
        let kids = try FileManager.default.contentsOfDirectory(
          at: candidate,
          includingPropertiesForKeys: listingResourceKeys,
          options: []
        )
        NSLog(
          "CardVolumePicker: contentsOfDirectory \(candidate.lastPathComponent) → \(kids.count)"
        )
        if !kids.isEmpty { return kids }
        empty = kids
      } catch {
        NSLog(
          "CardVolumePicker: contentsOfDirectory failed at \(candidate.path): \(error)"
        )
      }
    }
    return empty ?? []
  }

  private func isDirectory(_ url: URL) -> Bool {
    if let values = try? url.resourceValues(forKeys: [.isDirectoryKey]),
      let directory = values.isDirectory
    {
      return directory
    }
    var flag = ObjCBool(false)
    if FileManager.default.fileExists(atPath: url.path, isDirectory: &flag) {
      return flag.boolValue
    }
    return url.hasDirectoryPath
  }

  private func isSkippedDirectoryName(_ lower: String) -> Bool {
    lower == ".trash"
      || lower == "@eadir"
      || lower == "thmbnl"
      || lower == "private"
      || lower.hasPrefix(".spotlight")
  }

  /// Junk folders on the card (DCIM/PRIVATE, thumbnails). Do not match the
  /// iOS prefix `/private/var/...` — every security-scoped URL contains it,
  /// and a substring check drops the whole card.
  private func isCameraJunk(relativeTo root: URL, fileURL: URL) -> Bool {
    let relative = cardRelativePath(fileURL, root: root)
    for part in relative.split(separator: "/") {
      if isSkippedDirectoryName(part.lowercased()) { return true }
    }
    return false
  }

  private func cardRelativePath(_ fileURL: URL, root: URL) -> String {
    func norm(_ path: String) -> String {
      if path.hasPrefix("/private/var/") {
        return String(path.dropFirst("/private".count))
      }
      return path
    }
    let rootPath = norm(root.standardizedFileURL.path)
    let filePath = norm(fileURL.standardizedFileURL.path)
    let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
    if filePath.hasPrefix(prefix) {
      return String(filePath.dropFirst(prefix.count))
    }
    return ""
  }

  private func enumerateJpegs(at start: URL) -> [[String: Any]] {
    let url = directoryURL(start)
    guard let enumerator = FileManager.default.enumerator(
      at: url,
      includingPropertiesForKeys: listingResourceKeys,
      options: [],
      errorHandler: { badURL, error in
        NSLog("CardVolumePicker: enumerator error \(badURL.path): \(error)")
        return true
      }
    ) else {
      NSLog("CardVolumePicker: enumerator nil at \(url.path)")
      return []
    }

    var out: [[String: Any]] = []
    var visitedDirs = 0
    var visitedFiles = 0
    let root = activeScopedURL ?? start
    for case let fileURL as URL in enumerator {
      if isDirectory(fileURL) {
        visitedDirs += 1
        if isSkippedDirectoryName(fileURL.lastPathComponent.lowercased()) {
          enumerator.skipDescendants()
        }
        continue
      }
      visitedFiles += 1
      if let entry = jpegEntryIfWanted(fileURL, root: root) {
        out.append(entry)
      }
    }
    NSLog(
      "CardVolumePicker: enum visited dirs=\(visitedDirs) files=\(visitedFiles) jpegs=\(out.count) at \(url.lastPathComponent)"
    )
    return out
  }

  /// Depth-first `contentsOfDirectory` with no file coordinator.
  private func dfsJpegs(at start: URL) -> [[String: Any]] {
    var out: [[String: Any]] = []
    var stack: [URL] = [directoryURL(start)]
    var visited = Set<String>()
    let root = activeScopedURL ?? start

    while let dir = stack.popLast() {
      if !visited.insert(dir.path).inserted { continue }
      for child in listChildren(dir) {
        if isDirectory(child) {
          if isSkippedDirectoryName(child.lastPathComponent.lowercased()) {
            continue
          }
          stack.append(directoryURL(child))
        } else if let entry = jpegEntryIfWanted(child, root: root) {
          out.append(entry)
        }
      }
    }
    return out
  }

  /// jpg / JPG / jpeg / JPEG (ExFAT is often case-preserving).
  private func jpegEntryIfWanted(_ fileURL: URL, root: URL) -> [String: Any]? {
    let ext = fileURL.pathExtension.lowercased()
    guard ext == "jpg" || ext == "jpeg" else { return nil }
    if isCameraJunk(relativeTo: root, fileURL: fileURL) { return nil }

    let path = fileURL.path
    let signals = cameraProtectSignals(at: fileURL)
    rememberJPEG(fileURL)
    return [
      "path": path,
      "signals": signals,
    ]
  }

  private func rememberJPEG(_ url: URL) {
    urlLock.lock()
    defer { urlLock.unlock() }
    for key in pathKeyVariants(url.path) {
      jpegURLsByPath[key] = url
    }
    let name = url.lastPathComponent.lowercased()
    var matches = jpegURLsByName[name] ?? []
    if !matches.contains(where: { $0.path == url.path }) {
      matches.append(url)
    }
    jpegURLsByName[name] = matches
  }

  /// Path strings that should hit the same listing URL. Includes `/private`
  /// and Unicode normalization so a Dart path still finds the cached object.
  private func pathKeyVariants(_ path: String) -> [String] {
    var keys: [String] = []
    func add(_ value: String) {
      if !value.isEmpty && !keys.contains(value) { keys.append(value) }
    }
    add(path)
    add((path as NSString).standardizingPath)
    let standard = URL(fileURLWithPath: path).standardizedFileURL.path
    add(standard)
    if standard.hasPrefix("/private/var/") {
      add(String(standard.dropFirst("/private".count)))
    } else if standard.hasPrefix("/var/") {
      add("/private" + standard)
    }
    let base = keys
    for key in base {
      add(key.precomposedStringWithCanonicalMapping)
      add(key.decomposedStringWithCanonicalMapping)
    }
    return keys
  }

  private func cachedURL(for path: String) -> URL? {
    urlLock.lock()
    defer { urlLock.unlock() }
    for key in pathKeyVariants(path) {
      if let url = jpegURLsByPath[key] { return url }
    }
    return nil
  }

  /// Listing URL for [path]. Never builds `URL(fileURLWithPath:)` for a
  /// `/private/var` security-scoped path — that object is not readable.
  private func resolveSourceURL(_ path: String) -> URL? {
    if let url = cachedURL(for: path) { return url }
    guard let root = activeScopedURL else {
      NSLog("CardVolumePicker: no cached URL and no active card for \(path)")
      return nil
    }
    let cachedCount = jpegURLCount()
    NSLog(
      "CardVolumePicker: no cached URL for \(path) (cached=\(cachedCount)); resolving under \(root.lastPathComponent)"
    )
    if let found = locateJpeg(matching: path, under: root) {
      rememberJPEG(found)
      NSLog(
        "CardVolumePicker: resolved \(found.lastPathComponent) from scoped card"
      )
      return found
    }
    NSLog("CardVolumePicker: could not resolve \(path) under scoped card")
    return nil
  }

  private func jpegURLCount() -> Int {
    urlLock.lock()
    defer { urlLock.unlock() }
    return jpegURLsByPath.count
  }

  /// Find the JPEG again from the security-scoped card URL by relative path,
  /// then by file name. Child URLs come from directory listings so they keep
  /// the card's security scope.
  private func locateJpeg(matching path: String, under root: URL) -> URL? {
    let name = (path as NSString).lastPathComponent
    guard !name.isEmpty else { return nil }
    let suffixes = relativeSuffixes(of: path)

    let named = cachedURLs(named: name)
    if let hit = pickNamedURL(named, suffixes: suffixes) { return hit }

    for suffix in suffixes where suffix.contains("/") {
      if let hit = childJPEG(root, relative: suffix) { return hit }
    }
    return searchJPEG(named: name, relativeSuffixes: suffixes, under: root)
  }

  private func cachedURLs(named name: String) -> [URL] {
    urlLock.lock()
    defer { urlLock.unlock() }
    return jpegURLsByName[name.lowercased()] ?? []
  }

  private func pickNamedURL(_ matches: [URL], suffixes: [String]) -> URL? {
    if matches.count == 1 { return matches[0] }
    guard matches.count > 1 else { return nil }
    let root = activeScopedURL
    for url in matches {
      let rel = cardRelativePath(url, root: root ?? url.deletingLastPathComponent())
      if suffixes.contains(where: { suffix in
        rel.caseInsensitiveCompare(suffix) == .orderedSame
          || rel.lowercased().hasSuffix(suffix.lowercased())
      }) {
        return url
      }
    }
    return nil
  }

  /// Path tails that identify the JPEG under the card root: `DCIM/…/name`,
  /// the folder under DCIM, and the file name.
  private func relativeSuffixes(of path: String) -> [String] {
    let parts = path.split(separator: "/").map(String.init)
    guard !parts.isEmpty else { return [] }
    var out: [String] = []
    func add(_ value: String) {
      if !value.isEmpty && !out.contains(value) { out.append(value) }
    }
    if let idx = parts.lastIndex(where: {
      $0.caseInsensitiveCompare("DCIM") == .orderedSame
        || $0.caseInsensitiveCompare("M4ROOT") == .orderedSame
    }) {
      add(parts[idx...].joined(separator: "/"))
      if idx + 1 < parts.count {
        add(parts[(idx + 1)...].joined(separator: "/"))
      }
    }
    if parts.count >= 3 { add(parts.suffix(3).joined(separator: "/")) }
    if parts.count >= 2 { add(parts.suffix(2).joined(separator: "/")) }
    if let name = parts.last { add(name) }
    return out
  }

  /// Append [relative] onto the scoped root and take the child URL from a
  /// directory listing so the security scope stays attached.
  ///
  /// Start at [root] itself. `URL(fileURLWithPath:)` on a `/private/var`
  /// file-provider path is not security-scoped and cannot be the copy source.
  private func childJPEG(_ root: URL, relative: String) -> URL? {
    let parts = relative.split(separator: "/").map(String.init)
    guard let name = parts.last else { return nil }
    var dir = root
    if parts.count > 1 {
      for part in parts.dropLast() {
        guard let next = matchChild(named: part, in: dir, directory: true) else {
          return nil
        }
        dir = next
      }
    }
    return matchChild(named: name, in: dir, directory: false)
  }

  /// Children of a security-scoped card URL. Does not rebuild `/private/var`
  /// with `URL(fileURLWithPath:)`, which drops the scope.
  private func scopedChildren(_ url: URL) -> [URL] {
    let path = url.path
    if path.hasPrefix("/private/var/") || path.hasPrefix("/var/") {
      do {
        let kids = try FileManager.default.contentsOfDirectory(
          at: url,
          includingPropertiesForKeys: listingResourceKeys,
          options: []
        )
        NSLog(
          "CardVolumePicker: scoped list \(url.lastPathComponent) → \(kids.count)"
        )
        return kids
      } catch {
        let ns = error as NSError
        NSLog(
          "CardVolumePicker: scoped list \(url.lastPathComponent) failed domain=\(ns.domain) code=\(ns.code) \(ns.localizedDescription)"
        )
        return []
      }
    }
    return listChildren(url)
  }

  private func matchChild(named name: String, in dir: URL, directory: Bool) -> URL? {
    for child in scopedChildren(dir) {
      guard child.lastPathComponent.caseInsensitiveCompare(name) == .orderedSame else {
        continue
      }
      if directory {
        if isDirectory(child) { return child }
        continue
      }
      let ext = child.pathExtension.lowercased()
      if ext == "jpg" || ext == "jpeg" { return child }
    }
    return nil
  }

  private func searchJPEG(
    named name: String,
    relativeSuffixes suffixes: [String],
    under root: URL
  ) -> URL? {
    // The picker's URL object, not a path rebuilt under /private/var.
    var stack: [URL] = [root]
    var visited = Set<String>()
    var nameHits: [URL] = []
    let scopeRoot = activeScopedURL ?? root
    while let dir = stack.popLast() {
      if !visited.insert(dir.path).inserted { continue }
      for child in scopedChildren(dir) {
        if isDirectory(child) {
          if isSkippedDirectoryName(child.lastPathComponent.lowercased()) { continue }
          stack.append(child)
          continue
        }
        guard child.lastPathComponent.caseInsensitiveCompare(name) == .orderedSame else {
          continue
        }
        let ext = child.pathExtension.lowercased()
        guard ext == "jpg" || ext == "jpeg" else { continue }
        let rel = cardRelativePath(child, root: scopeRoot)
        if suffixes.contains(where: { suffix in
          rel.caseInsensitiveCompare(suffix) == .orderedSame
            || rel.lowercased().hasSuffix(suffix.lowercased())
        }) {
          return child
        }
        nameHits.append(child)
      }
    }
    if nameHits.count == 1 { return nameHits[0] }
    return nil
  }

  @discardableResult
  private func beginSecurityScope(for url: URL) -> Bool {
    let accessed = url.startAccessingSecurityScopedResource()
    NSLog(
      "CardVolumePicker: startAccessing \(url.lastPathComponent) → \(accessed)"
    )
    if !accessed {
      NSLog("CardVolumePicker: startAccessing FAILED for \(url.path)")
    }
    holdingSecurityScope = accessed
    return accessed
  }

  /// Stop the card scope. While a list / copy / import is running the stop
  /// is deferred until it finishes, unless [force] (a new pick replacing it).
  private func releaseAccess(force: Bool = false) {
    if busyCount > 0 && !force {
      NSLog("CardVolumePicker: releaseAccess deferred (\(busyCount) card calls running)")
      releaseDeferred = true
      return
    }
    if let url = activeScopedURL {
      if holdingSecurityScope {
        url.stopAccessingSecurityScopedResource()
      }
      NSLog("CardVolumePicker: released \(scopeSource) scope \(url.lastPathComponent)")
      activeScopedURL = nil
      holdingSecurityScope = false
      scopeSource = "none"
      pickStartOK = nil
    }
    urlLock.lock()
    jpegURLsByPath.removeAll()
    jpegURLsByName.removeAll()
    urlLock.unlock()
  }

  private func clearSavedCard() {
    UserDefaults.standard.removeObject(forKey: bookmarkDefaultsKey)
    releaseAccess()
  }

  private func saveBookmark(for url: URL) {
    do {
      // iOS security-scoped bookmarks use empty options (unlike macOS).
      let data = try url.bookmarkData(
        options: [],
        includingResourceValuesForKeys: nil,
        relativeTo: nil
      )
      UserDefaults.standard.set(data, forKey: bookmarkDefaultsKey)
    } catch {
      NSLog("CardVolumePicker: bookmark save failed: \(error)")
    }
  }

  private func resolveBookmarkURL() -> URL? {
    guard let data = UserDefaults.standard.data(forKey: bookmarkDefaultsKey) else {
      return nil
    }
    do {
      var stale = false
      let url = try URL(
        resolvingBookmarkData: data,
        options: [],
        relativeTo: nil,
        bookmarkDataIsStale: &stale
      )
      if stale {
        // Refresh bookmark when possible.
        saveBookmark(for: url)
      }
      return url
    } catch {
      NSLog("CardVolumePicker: bookmark resolve failed: \(error)")
      return nil
    }
  }

  private func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let window = scenes
      .flatMap(\.windows)
      .first(where: \.isKeyWindow)
      ?? scenes.first?.windows.first
    var top = window?.rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }
}
