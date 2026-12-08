import Flutter
import UIKit
import UniformTypeIdentifiers

/// Tag → FTP "Also save to" folder: a folder the user picks in Files, usually
/// inside Dropbox or Google Drive. Files written there are uploaded by that
/// app's File Provider.
///
/// The folder is kept as a security-scoped bookmark so the picker only shows
/// once. Every write goes through NSFileCoordinator so the provider sees it.
final class CloudFolder: NSObject, UIDocumentPickerDelegate,
  UIAdaptivePresentationControllerDelegate
{
  static let shared = CloudFolder()

  private let bookmarkKey = "flofile.cloudFolder.bookmark"
  private let nameKey = "flofile.cloudFolder.name"
  private var pendingResult: FlutterResult?
  private let queue = DispatchQueue(label: "flofile.cloudFolder", qos: .userInitiated)

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "caption_writer/cloud_folder",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterMethodNotImplemented)
        return
      }
      switch call.method {
      case "pick":
        DispatchQueue.main.async { self.presentPicker(result: result) }
      case "savedName":
        result(self.savedName())
      case "clear":
        UserDefaults.standard.removeObject(forKey: self.bookmarkKey)
        UserDefaults.standard.removeObject(forKey: self.nameKey)
        result(nil)
      case "copyFiles":
        let args = call.arguments as? [String: Any]
        let subfolder = args?["subfolder"] as? String ?? ""
        let paths = args?["paths"] as? [String] ?? []
        self.queue.async {
          let outcome = self.copyFiles(paths: paths, subfolder: subfolder)
          DispatchQueue.main.async { result(outcome) }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  // MARK: - Picker

  private func presentPicker(result: @escaping FlutterResult) {
    if pendingResult != nil {
      result(FlutterError(code: "already_picking", message: "Picker already open", details: nil))
      return
    }
    pendingResult = result
    let picker: UIDocumentPickerViewController
    if #available(iOS 14.0, *) {
      picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.folder], asCopy: false)
    } else {
      picker = UIDocumentPickerViewController(documentTypes: ["public.folder"], in: .open)
    }
    picker.delegate = self
    picker.allowsMultipleSelection = false
    picker.presentationController?.delegate = self
    guard let host = topViewController() else {
      finish(nil)
      return
    }
    host.present(picker, animated: true)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let url = urls.first else {
      finish(nil)
      return
    }
    let started = url.startAccessingSecurityScopedResource()
    defer { if started { url.stopAccessingSecurityScopedResource() } }
    do {
      let data = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
      UserDefaults.standard.set(data, forKey: bookmarkKey)
      let name = displayName(for: url)
      UserDefaults.standard.set(name, forKey: nameKey)
      finish(name)
    } catch {
      NSLog("CloudFolder: bookmark failed \(error)")
      finish(FlutterError(code: "bookmark", message: error.localizedDescription, details: nil))
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finish(nil)
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    finish(nil)
  }

  private func finish(_ value: Any?) {
    let callback = pendingResult
    pendingResult = nil
    callback?(value)
  }

  /// "Dropbox › Photos › Games" style label from the picked URL.
  private func displayName(for url: URL) -> String {
    let parts = url.pathComponents.filter { $0 != "/" }
    let tail = parts.suffix(3)
    let provider = providerName(for: url)
    let path = tail.joined(separator: " › ")
    if let provider, !path.lowercased().contains(provider.lowercased()) {
      return "\(provider) › \(url.lastPathComponent)"
    }
    return path.isEmpty ? url.lastPathComponent : path
  }

  private func providerName(for url: URL) -> String? {
    let lower = url.path.lowercased()
    if lower.contains("dropbox") { return "Dropbox" }
    if lower.contains("google") || lower.contains("drive") { return "Google Drive" }
    if lower.contains("mobile documents") || lower.contains("icloud") { return "iCloud Drive" }
    return nil
  }

  private func savedName() -> String? {
    guard UserDefaults.standard.data(forKey: bookmarkKey) != nil else { return nil }
    return UserDefaults.standard.string(forKey: nameKey) ?? "Cloud folder"
  }

  // MARK: - Copy

  private func resolveFolder() -> URL? {
    guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
    var stale = false
    guard
      let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
    else { return nil }
    if stale {
      let started = url.startAccessingSecurityScopedResource()
      if let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
        UserDefaults.standard.set(fresh, forKey: bookmarkKey)
      }
      if started { url.stopAccessingSecurityScopedResource() }
    }
    return url
  }

  /// Copies each local file into `<folder>/<subfolder>/`. A file already there
  /// with the same size is counted as done. Returns one map per path.
  private func copyFiles(paths: [String], subfolder: String) -> [[String: Any]] {
    guard let root = resolveFolder() else {
      return paths.map { ["path": $0, "ok": false, "error": "Choose the cloud folder again"] }
    }
    let started = root.startAccessingSecurityScopedResource()
    defer { if started { root.stopAccessingSecurityScopedResource() } }

    let fm = FileManager.default
    var dest = root
    for part in subfolder.split(separator: "/") where !part.isEmpty {
      dest.appendPathComponent(String(part), isDirectory: true)
    }

    var dirError: Error?
    var coordError: NSError?
    NSFileCoordinator(filePresenter: nil).coordinate(
      writingItemAt: dest, options: .forMerging, error: &coordError
    ) { url in
      do {
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
      } catch {
        dirError = error
      }
    }
    if let err = coordError ?? (dirError as NSError?) {
      return paths.map { ["path": $0, "ok": false, "error": "Folder: \(err.localizedDescription)"] }
    }

    var out: [[String: Any]] = []
    for path in paths {
      let source = URL(fileURLWithPath: path)
      let target = dest.appendingPathComponent(source.lastPathComponent)
      let sourceSize = (try? fm.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? -1
      var writeError: Error?
      var fileCoordError: NSError?
      NSFileCoordinator(filePresenter: nil).coordinate(
        writingItemAt: target, options: .forReplacing, error: &fileCoordError
      ) { url in
        do {
          if fm.fileExists(atPath: url.path) {
            let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
            if size == sourceSize { return }
            try fm.removeItem(at: url)
          }
          try fm.copyItem(at: source, to: url)
        } catch {
          writeError = error
        }
      }
      if let err = fileCoordError ?? (writeError as NSError?) {
        out.append(["path": path, "ok": false, "error": err.localizedDescription])
      } else {
        out.append(["path": path, "ok": true])
      }
    }
    return out
  }

  private func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let window = scenes.flatMap { $0.windows }.first { $0.isKeyWindow } ?? scenes.first?.windows.first
    var top = window?.rootViewController
    while let presented = top?.presentedViewController { top = presented }
    return top
  }
}
