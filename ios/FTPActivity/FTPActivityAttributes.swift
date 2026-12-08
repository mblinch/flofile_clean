import ActivityKit
import Foundation

/// Shared by the app (which starts and updates the activity) and the
/// FTPActivity widget extension (which draws it on the Lock Screen and in
/// the Dynamic Island).
@available(iOS 16.1, *)
struct FTPActivityAttributes: ActivityAttributes {
  public struct ContentState: Codable, Hashable {
    /// Photos sent so far this batch.
    var sent: Int
    /// Photos in the batch.
    var total: Int
    /// Failed so far.
    var failed: Int
    /// Uploading right now (up to 2).
    var active: Int
    /// 0–1 for the photo shown, or -1 when none is uploading.
    var currentProgress: Double
    /// File name of the photo shown.
    var currentName: String
    /// True once the batch is over (final update before it ends).
    var finished: Bool
  }

  /// FTP profile label, e.g. "Getty".
  var profile: String
}
