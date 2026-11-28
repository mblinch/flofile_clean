import Cocoa
import FlutterMacOS
import Sparkle

@main
class AppDelegate: FlutterAppDelegate {
  private let updaterController = SPUStandardUpdaterController(
    startingUpdater: true,
    updaterDelegate: nil,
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

  override func applicationDidFinishLaunching(_ notification: Notification) {
    super.applicationDidFinishLaunching(notification)
    // Check for updates shortly after launch so the window is up first
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
      self?.updaterController.checkForUpdates(nil)
    }
  }

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if MainFlutterWindow.skipQuitConfirm {
      return .terminateNow
    }
    MainFlutterWindow.requestQuitConfirmation { confirmed in
      if confirmed {
        MainFlutterWindow.skipQuitConfirm = true
        NSApp.reply(toApplicationShouldTerminate: true)
      } else {
        NSApp.reply(toApplicationShouldTerminate: false)
      }
    }
    return .terminateLater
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
