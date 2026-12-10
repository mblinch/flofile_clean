import Cocoa
import FlutterMacOS
import Sparkle

/// Lets Sparkle's "Install and Relaunch" quit straight away: without this the
/// "Quit FloFile?" dialog stepped in mid-relaunch and the app froze.
final class FloSparkleDelegate: NSObject, SPUUpdaterDelegate {
  func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
    MainFlutterWindow.skipQuitConfirm = true
  }
}

@main
class AppDelegate: FlutterAppDelegate {
  // Sparkle keeps only a weak reference to its delegate.
  private static let sparkleDelegate = FloSparkleDelegate()

  private let updaterController = SPUStandardUpdaterController(
    startingUpdater: true,
    updaterDelegate: AppDelegate.sparkleDelegate,
    userDriverDelegate: nil
  )

  @IBAction func checkForUpdates(_ sender: Any?) {
    updaterController.checkForUpdates(sender)
  }

  @IBAction func openPreferences(_ sender: Any?) {
    invokePreferences("openPreferences")
  }

  @IBAction func menuNewSession(_ sender: Any?) {
    invokeMenu("newSession")
  }

  @IBAction func menuOpenFolder(_ sender: Any?) {
    invokeMenu("openFolder")
  }

  @IBAction func menuCloseSession(_ sender: Any?) {
    invokeMenu("closeSession")
  }

  @IBAction func menuSaveNext(_ sender: Any?) {
    invokeMenu("saveNext")
  }

  @IBAction func menuSavePrevious(_ sender: Any?) {
    invokeMenu("savePrevious")
  }

  @IBAction func menuSaveBurst(_ sender: Any?) {
    invokeMenu("saveBurst")
  }

  @IBAction func menuTransmit(_ sender: Any?) {
    invokeMenu("transmit")
  }

  @IBAction func menuRevealInFinder(_ sender: Any?) {
    invokeMenu("revealInFinder")
  }

  @IBAction func menuPastePreviousCaption(_ sender: Any?) {
    invokeMenu("pastePreviousCaption")
  }

  @IBAction func menuFocusFirebar(_ sender: Any?) {
    invokeMenu("focusFirebar")
  }

  @IBAction func menuEditIptc(_ sender: Any?) {
    invokeMenu("editIptc")
  }

  @IBAction func menuSelectAll(_ sender: Any?) {
    invokeMenu("selectAll")
  }

  @IBAction func menuKeyboardShortcuts(_ sender: Any?) {
    invokeMenu("keyboardShortcuts")
  }

  @IBAction func menuReportProblem(_ sender: Any?) {
    invokeMenu("reportProblem")
  }

  @IBAction func menuWindowSize1280(_ sender: Any?) {
    invokeMenu("setWindowSize", arguments: ["width": 1280, "height": 800])
  }

  @IBAction func menuWindowSize1400(_ sender: Any?) {
    invokeMenu("setWindowSize", arguments: ["width": 1400, "height": 900])
  }

  @IBAction func menuWindowSize1600(_ sender: Any?) {
    invokeMenu("setWindowSize", arguments: ["width": 1600, "height": 1000])
  }

  private var pendingIncomingPaths: [String] = []
  private var incomingChannel: FlutterMethodChannel?

  override func applicationDidFinishLaunching(_ notification: Notification) {
    super.applicationDidFinishLaunching(notification)
    // Only the Dart side checks for updates (one prompt). Sparkle's own
    // scheduled check showed a second alert; this also overrides a "check
    // automatically" answer saved by older builds.
    updaterController.updater.automaticallyChecksForUpdates = false
    // Launch update check lives in Dart (AppUpdateCoordinator): it shows the
    // takeover + banner and calls checkForUpdates via caption_writer/updater.
    // Install channel + flush launch-opened files once Flutter is ready.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
      self?.ensureIncomingFilesChannel()
      self?.flushPendingIncomingFiles()
    }
  }

  override func application(_ sender: NSApplication, openFile filename: String) -> Bool {
    return ingestIncomingFiles([filename])
  }

  override func application(_ sender: NSApplication, openFiles filenames: [String]) {
    if ingestIncomingFiles(filenames) {
      sender.reply(toOpenOrPrint: .success)
    } else {
      sender.reply(toOpenOrPrint: .failure)
    }
  }

  @discardableResult
  private func ingestIncomingFiles(_ filenames: [String]) -> Bool {
    let supported = Set(["jpg", "jpeg", "png", "tif", "tiff"])
    var delivered: [String] = []
    for filename in filenames {
      let ext = (filename as NSString).pathExtension.lowercased()
      guard supported.contains(ext) else { continue }
      let url = URL(fileURLWithPath: filename)
      do {
        let dest = try copyIncomingFile(from: url)
        delivered.append(dest.path)
      } catch {
        NSLog("IncomingFiles: failed to copy \(url.lastPathComponent): \(error)")
      }
    }
    guard !delivered.isEmpty else { return false }
    deliverIncomingPaths(delivered)
    return true
  }

  private func copyIncomingFile(from url: URL) throws -> URL {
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
    try FileManager.default.copyItem(at: url, to: dest)
    return dest
  }

  @discardableResult
  private func ensureIncomingFilesChannel() -> FlutterMethodChannel? {
    if let existing = incomingChannel { return existing }
    guard let messenger = flutterMessenger else { return nil }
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
    incomingChannel = channel
    return channel
  }

  private func deliverIncomingPaths(_ paths: [String]) {
    guard !paths.isEmpty else { return }
    guard let channel = ensureIncomingFilesChannel() else {
      pendingIncomingPaths.append(contentsOf: paths)
      return
    }
    channel.invokeMethod("openFiles", arguments: paths)
  }

  private func flushPendingIncomingFiles() {
    guard !pendingIncomingPaths.isEmpty else { return }
    let paths = pendingIncomingPaths
    pendingIncomingPaths.removeAll()
    deliverIncomingPaths(paths)
  }

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if MainFlutterWindow.skipQuitConfirm {
      AppDelegate.armQuitWatchdog()
      return .terminateNow
    }
    MainFlutterWindow.requestQuitConfirmation { confirmed in
      if confirmed {
        MainFlutterWindow.skipQuitConfirm = true
        AppDelegate.armQuitWatchdog()
        NSApp.reply(toApplicationShouldTerminate: true)
      } else {
        NSApp.reply(toApplicationShouldTerminate: false)
      }
    }
    return .terminateLater
  }

  /// Flutter's shutdown waits for every Dart I/O task to finish. A folder
  /// read stuck on a slow or sleeping drive (or a pending disk-access
  /// prompt) never finishes, so quitting hung with a spinning wheel and
  /// Sparkle could never install an update. Once quitting is decided, give
  /// the normal shutdown 3 s, then exit regardless.
  private static var quitWatchdogArmed = false

  static func armQuitWatchdog() {
    guard !quitWatchdogArmed else { return }
    quitWatchdogArmed = true
    DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 3) {
      _exit(0)
    }
  }

  override func applicationWillTerminate(_ notification: Notification) {
    AppDelegate.armQuitWatchdog()
    super.applicationWillTerminate(notification)
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  private func invokePreferences(_ method: String) {
    guard let messenger = flutterMessenger else { return }
    FlutterMethodChannel(
      name: "caption_writer/preferences",
      binaryMessenger: messenger
    ).invokeMethod(method, arguments: nil)
  }

  private func invokeMenu(_ method: String, arguments: Any? = nil) {
    guard let messenger = flutterMessenger else { return }
    FlutterMethodChannel(
      name: "caption_writer/menu",
      binaryMessenger: messenger
    ).invokeMethod(method, arguments: arguments)
  }

  private var flutterMessenger: FlutterBinaryMessenger? {
    guard let window = mainFlutterWindow as? MainFlutterWindow,
          let flutterVC = window.contentViewController as? FlutterViewController
    else { return nil }
    return flutterVC.engine.binaryMessenger
  }
}
