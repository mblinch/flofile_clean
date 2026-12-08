import ActivityKit
import Flutter
import Foundation

/// Shows FTP progress in the Dynamic Island / Lock Screen while photos
/// upload. Driven from Dart over `caption_writer/live_activity`.
final class FTPLiveActivity {
  static let shared = FTPLiveActivity()

  private var activity: Any?

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "caption_writer/live_activity",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      guard #available(iOS 16.2, *) else {
        result(nil)
        return
      }
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "update":
        // nil = shown; otherwise why iOS would not show it.
        result(self.update(args))
      case "end":
        self.end(args)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  @available(iOS 16.2, *)
  private func state(_ args: [String: Any], finished: Bool) -> FTPActivityAttributes.ContentState {
    FTPActivityAttributes.ContentState(
      sent: args["sent"] as? Int ?? 0,
      total: args["total"] as? Int ?? 0,
      failed: args["failed"] as? Int ?? 0,
      active: args["active"] as? Int ?? 0,
      currentProgress: args["progress"] as? Double ?? -1,
      currentName: args["name"] as? String ?? "",
      finished: finished
    )
  }

  /// Starts the activity on the first update of a batch.
  @available(iOS 16.2, *)
  private func update(_ args: [String: Any]) -> String? {
    let content = ActivityContent(state: state(args, finished: false), staleDate: nil)
    if let current = activity as? Activity<FTPActivityAttributes>,
      current.activityState == .active
    {
      Task { await current.update(content) }
      return nil
    }
    guard ActivityAuthorizationInfo().areActivitiesEnabled else {
      return "Live Activities are off for this app (Settings → Flo File → Live Activities)"
    }
    let attributes = FTPActivityAttributes(profile: args["profile"] as? String ?? "FTP")
    do {
      activity = try Activity.request(attributes: attributes, content: content, pushType: nil)
      return nil
    } catch {
      NSLog("FTP live activity failed to start: \(error)")
      return "Live Activity could not start: \(error.localizedDescription)"
    }
  }

  @available(iOS 16.2, *)
  private func end(_ args: [String: Any]) {
    guard let current = activity as? Activity<FTPActivityAttributes> else { return }
    activity = nil
    let content = ActivityContent(state: state(args, finished: true), staleDate: nil)
    Task {
      // Leave the result up for a minute, then remove it.
      await current.end(content, dismissalPolicy: .after(Date().addingTimeInterval(60)))
    }
  }
}
