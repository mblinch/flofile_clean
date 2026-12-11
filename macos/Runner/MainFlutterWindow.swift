import Cocoa
import FlutterMacOS
import UniformTypeIdentifiers

class MainFlutterWindow: NSWindow, NSWindowDelegate {
  private let enforcedMinContentSize = NSSize(width: 1280, height: 800)
  private static var jerseyChannel: FlutterMethodChannel?
  private static var lifecycleChannel: FlutterMethodChannel?
  private weak var flutterViewController: FlutterViewController?
  private var jerseyMonitor: Any?
  private var windowControlChannel: FlutterMethodChannel?
  private var filePickerChannel: FlutterMethodChannel?
  private var updaterChannel: FlutterMethodChannel?
  // Off by default: the caption screen no longer has modifier+digit jersey
  // or verb-number shortcuts. Only the legacy keyboard-fire dialog turns it on.
  static var jerseyShortcutsEnabled = false
  static var skipQuitConfirm = false

  static func requestQuitConfirmation(completion: @escaping (Bool) -> Void) {
    guard let channel = lifecycleChannel else {
      completion(true)
      return
    }
    channel.invokeMethod("confirmQuit", arguments: nil) { result in
      if let confirmed = result as? Bool {
        completion(confirmed)
      } else {
        completion(false)
      }
    }
  }

  /// By default a click on an inactive window only brings it forward and
  /// never reaches Flutter, so title-bar controls (the mode toggle) seem to
  /// miss the first click — while hover still lights them up, because
  /// mouse tracking is on in every state. Flutter has no setting for this,
  /// so the view's class answers acceptsFirstMouse with YES.
  private static func acceptFirstMouse(on view: NSView) {
    let cls: AnyClass = type(of: view)
    let sel = #selector(NSView.acceptsFirstMouse(for:))
    guard let method = class_getInstanceMethod(cls, sel) else { return }
    let block: @convention(block) (AnyObject, NSEvent?) -> Bool = { _, _ in true }
    class_replaceMethod(
      cls, sel, imp_implementationWithBlock(block), method_getTypeEncoding(method))
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    // Default (in-key-window) drops hover moves; the photo loupe tracks the cursor.
    flutterViewController.mouseTrackingMode = FlutterMouseTrackingMode(rawValue: 3)!
    self.flutterViewController = flutterViewController
    // Match Nocturne so the window is dark until the FloFile splash paints.
    let boot = NSColor(srgbRed: 16.0 / 255.0, green: 19.0 / 255.0, blue: 21.0 / 255.0, alpha: 1)
    self.backgroundColor = boot
    flutterViewController.backgroundColor = boot
    self.contentViewController = flutterViewController
    Self.acceptFirstMouse(on: flutterViewController.view)
    self.delegate = self
    
    // Set specific window size for the app
    let windowSize = NSSize(width: 1400, height: 900)
    let screenSize = NSScreen.main?.frame.size ?? NSSize(width: 1920, height: 1080)
    let windowOrigin = NSPoint(
      x: (screenSize.width - windowSize.width) / 2,
      y: (screenSize.height - windowSize.height) / 2
    )
    
    self.setFrame(NSRect(origin: windowOrigin, size: windowSize), display: true)
    
    // Unified title bar: Flutter draws into the title-bar strip (traffic
    // lights stay). Dart pads content left so controls clear the buttons.
    self.styleMask.insert(.fullSizeContentView)
    self.titlebarAppearsTransparent = true
    self.titleVisibility = .hidden
    self.title = "FloFile Beta"
    self.isMovableByWindowBackground = false
    
    // Enforce minimum supported resolution for the app UI.
    // Convert a 1280x800 content rect into frame size so title bar/chrome are
    // accounted for and the actual Flutter content never drops below 1280x800.
    self.contentMinSize = enforcedMinContentSize
    let minFrame = self.frameRect(
      forContentRect: NSRect(origin: .zero, size: enforcedMinContentSize)
    )
    self.minSize = minFrame.size
    _enforceMinimumFrameNow(minFrame.size)

    RegisterGeneratedPlugins(registry: flutterViewController)

    ColorManagedPreviewPlugin.register(
      with: flutterViewController.registrar(forPlugin: "ColorManagedPreviewPlugin"))
    MacSpellCheckPlugin.register(
      with: flutterViewController.registrar(forPlugin: "MacSpellCheckPlugin"))
    JerseyOcrPlugin.register(
      with: flutterViewController.registrar(forPlugin: "JerseyOcrPlugin"))
    VoicePickPlugin.register(
      with: flutterViewController.registrar(forPlugin: "VoicePickPlugin"))
    VerbClassifierPlugin.register(
      with: flutterViewController.registrar(forPlugin: "VerbClassifierPlugin"))
    MacAuthKeychainPlugin.register(
      with: flutterViewController.registrar(forPlugin: "MacAuthKeychainPlugin"))

    // Dart picks Light or Dark; the window follows so the traffic lights
    // and title-bar strip are drawn for the right background.
    let appearance = FlutterMethodChannel(
      name: "caption_writer/appearance",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    appearance.setMethodCallHandler { [weak self] call, result in
      guard call.method == "setLight", let light = call.arguments as? Bool else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
      let bg = light
        ? NSColor(srgbRed: 0xF6 / 255.0, green: 0xF6 / 255.0, blue: 0xF7 / 255.0, alpha: 1)
        : NSColor(srgbRed: 16.0 / 255.0, green: 19.0 / 255.0, blue: 21.0 / 255.0, alpha: 1)
      self?.backgroundColor = bg
      result(nil)
    }

    // Dart drives the "update available" nag; Sparkle still installs.
    let updater = FlutterMethodChannel(
      name: "caption_writer/updater",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    updater.setMethodCallHandler { call, result in
      switch call.method {
      case "showUpdater":
        (NSApp.delegate as? AppDelegate)?.checkForUpdates(nil)
        result(nil)
      case "installRelaunch":
        AppDelegate.updateDriver.relaunchNow()
        result(nil)
      case "installLater":
        AppDelegate.updateDriver.installLater()
        result(nil)
      case "installCancel":
        AppDelegate.updateDriver.cancel()
        result(nil)
      case "installAcknowledge":
        AppDelegate.updateDriver.acknowledge()
        result(nil)
      case "setBadge":
        NSApp.dockTile.badgeLabel = call.arguments as? String
        result(nil)
      case "requestAttention":
        NSApp.requestUserAttention(.informationalRequest)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.updaterChannel = updater
    FloUpdateDriver.channel = updater

    _installJerseyShortcutChannel(flutterViewController)
    _installJerseyEventMonitor()
    _installWindowControlChannel(flutterViewController)
    _installFilePickerChannel(flutterViewController)
    _installLifecycleChannel(flutterViewController)

    super.awakeFromNib()
  }

  /// Turns on the native Flutter accessibility bridge (internal engine flag).
  ///
  /// Must run after the embedder engine handle exists — calling from
  /// awakeFromNib hits `FlutterEngineUpdateSemanticsEnabled` with an invalid
  /// handle. Dart invokes this via `caption_writer/lifecycle` → enableSemantics.
  private func _enableFlutterSemantics() {
    guard let engine = flutterViewController?.engine else { return }
    // FlutterEngine.semanticsEnabled is internal; KVC reaches the setter that
    // builds AccessibilityBridge + UpdateSemanticsEnabled.
    engine.setValue(true, forKey: "semanticsEnabled")
    NotificationCenter.default.post(
      name: Notification.Name(
        "NSApplicationDidChangeAccessibilityEnhancedUserInterfaceNotification"
      ),
      object: nil,
      userInfo: ["AXEnhancedUserInterface": true]
    )
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if MainFlutterWindow.skipQuitConfirm {
      return true
    }
    MainFlutterWindow.requestQuitConfirmation { confirmed in
      if confirmed {
        MainFlutterWindow.skipQuitConfirm = true
        NSApp.terminate(nil)
      }
    }
    return false
  }

  private func _installLifecycleChannel(_ flutterViewController: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "caption_writer/lifecycle",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "enableSemantics" {
        self?._enableFlutterSemantics()
        result(nil)
        return
      }
      result(FlutterMethodNotImplemented)
    }
    MainFlutterWindow.lifecycleChannel = channel
  }

  private func _installJerseyShortcutChannel(_ flutterViewController: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "caption_writer/jersey_shortcuts",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    MainFlutterWindow.jerseyChannel = channel
    channel.setMethodCallHandler { call, result in
      if call.method == "setEnabled" {
        MainFlutterWindow.jerseyShortcutsEnabled = (call.arguments as? Bool) ?? true
        result(nil)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func _installJerseyEventMonitor() {
    // The returned token must be retained, otherwise the monitor is removed.
    jerseyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
      if MainFlutterWindow.consumeOptionDigit(event) { return nil }
      return event
    }
  }

  private func _installWindowControlChannel(_ flutterViewController: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "window_control",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    windowControlChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(code: "window_unavailable", message: nil, details: nil))
        return
      }

      if call.method == "startWindowDrag" {
        if let event = NSApp.currentEvent {
          self.performDrag(with: event)
        }
        result(nil)
        return
      }

      if call.method == "toggleZoom" {
        // Title-bar double-click: maximize to the screen's visible frame, or
        // restore the previous size if already zoomed.
        self.zoom(nil)
        result(nil)
        return
      }

      guard call.method == "setContentSize",
            let args = call.arguments as? [String: Any],
            let width = (args["width"] as? NSNumber)?.doubleValue,
            let height = (args["height"] as? NSNumber)?.doubleValue else {
        result(FlutterMethodNotImplemented)
        return
      }

      let contentSize = NSSize(
        width: max(width, self.enforcedMinContentSize.width),
        height: max(height, self.enforcedMinContentSize.height)
      )
      let nextFrameSize = self.frameRect(
        forContentRect: NSRect(origin: .zero, size: contentSize)
      ).size
      var nextFrame = self.frame
      nextFrame.origin.x -= (nextFrameSize.width - nextFrame.width) / 2
      nextFrame.origin.y -= (nextFrameSize.height - nextFrame.height) / 2
      nextFrame.size = nextFrameSize
      if let screen = self.screen {
        nextFrame = self.constrainFrameRect(nextFrame, to: screen)
      }
      self.setFrame(nextFrame, display: true, animate: true)
      result(nil)
    }
  }

  /// NSOpenPanel for `.app` bundles — avoids AppleScript deadlocks with Flutter dialogs.
  private func _installFilePickerChannel(_ flutterViewController: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "caption_writer/file_picker",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    filePickerChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "pickApplication" else {
        result(FlutterMethodNotImplemented)
        return
      }
      DispatchQueue.main.async {
        self?._pickApplication(result: result)
      }
    }
  }

  private func _pickApplication(result: @escaping FlutterResult) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.canCreateDirectories = false
    panel.treatsFilePackagesAsDirectories = false
    panel.message = "Choose Photoshop"
    panel.prompt = "Choose"
    panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
    if #available(macOS 11.0, *) {
      panel.allowedContentTypes = [.application]
    } else {
      panel.allowedFileTypes = ["app"]
    }

    // Application-modal panel (not a sheet) so it doesn't deadlock against an
    // open Flutter Preferences dialog.
    panel.begin { response in
      if response == .OK, let url = panel.url {
        result(url.path)
      } else {
        result(nil)
      }
    }
  }

  /// Swallow modifier+digit before AppKit can beep or insert ¡™£ / !@#.
  /// Ctrl = home jersey, Cmd or Option = away jersey, Shift = verb number.
  @discardableResult
  static func consumeOptionDigit(_ event: NSEvent) -> Bool {
    guard jerseyShortcutsEnabled else { return false }
    guard event.type == .keyDown else { return false }
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    let option = flags.contains(.option)
    let control = flags.contains(.control)
    let command = flags.contains(.command)
    let shift = flags.contains(.shift)
    guard let digit = digitFromEvent(event) else { return false }

    // Shift+# (alone) → verb by assigned number in current category.
    if shift && !option && !control && !command {
      // Swallow repeats so holding the key doesn't toggle the verb.
      if event.isARepeat { return true }
      jerseyChannel?.invokeMethod("verbDigit", arguments: ["digit": digit])
      return true
    }

    // Exactly one of option/control/command → jersey shortcut.
    guard [option, control, command].filter({ $0 }).count == 1 else { return false }
    if event.isARepeat { return true }
    jerseyChannel?.invokeMethod(
      "jerseyDigit",
      arguments: ["digit": digit, "isHome": control]
    )
    return true
  }

  private static func digitFromEvent(_ event: NSEvent) -> String? {
    if let chars = event.charactersIgnoringModifiers {
      let trimmed = chars.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.count == 1, let ch = trimmed.first, ch >= "0", ch <= "9" {
        return String(ch)
      }
    }
    switch event.keyCode {
    case 29, 82: return "0"
    case 18, 83: return "1"
    case 19, 84: return "2"
    case 20, 85: return "3"
    case 21, 86: return "4"
    case 23, 87: return "5"
    case 22, 88: return "6"
    case 26, 89: return "7"
    case 28, 91: return "8"
    case 25, 92: return "9"
    default: return nil
    }
  }

  override func sendEvent(_ event: NSEvent) {
    if MainFlutterWindow.consumeOptionDigit(event) { return }
    super.sendEvent(event)
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if MainFlutterWindow.consumeOptionDigit(event) { return true }
    return super.performKeyEquivalent(with: event)
  }

  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    var constrained = super.constrainFrameRect(frameRect, to: screen)
    let minFrame = self.frameRect(
      forContentRect: NSRect(origin: .zero, size: enforcedMinContentSize)
    ).size
    constrained.size.width = max(constrained.size.width, minFrame.width)
    constrained.size.height = max(constrained.size.height, minFrame.height)
    return constrained
  }

  private func _enforceMinimumFrameNow(_ minFrameSize: NSSize) {
    var current = self.frame
    let targetWidth = max(current.size.width, minFrameSize.width)
    let targetHeight = max(current.size.height, minFrameSize.height)
    guard targetWidth != current.size.width || targetHeight != current.size.height else {
      return
    }
    current.origin.y -= (targetHeight - current.size.height)
    current.size.width = targetWidth
    current.size.height = targetHeight
    self.setFrame(current, display: true)
  }
}
