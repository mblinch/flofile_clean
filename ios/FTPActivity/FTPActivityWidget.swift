import ActivityKit
import SwiftUI
import WidgetKit

@main
struct FTPActivityBundle: WidgetBundle {
  var body: some Widget {
    if #available(iOS 16.1, *) {
      FTPActivityWidget()
    }
  }
}

private let accent = Color(red: 0.353, green: 0.557, blue: 0.671)  // #5A8EAB
private let ok = Color(red: 0.498, green: 0.839, blue: 0.627)  // #7FD6A0
private let danger = Color(red: 0.941, green: 0.443, blue: 0.404)  // #F07167

@available(iOS 16.1, *)
struct FTPActivityWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: FTPActivityAttributes.self) { context in
      LockScreenView(state: context.state, profile: context.attributes.profile)
        .activityBackgroundTint(Color(red: 0.043, green: 0.055, blue: 0.063).opacity(0.92))
        .activitySystemActionForegroundColor(.white)
    } dynamicIsland: { context in
      let s = context.state
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Label {
            Text("\(s.sent)/\(s.total)")
              .font(.headline.monospacedDigit())
          } icon: {
            Image(systemName: s.finished ? "checkmark.circle.fill" : "arrow.up.circle.fill")
              .foregroundColor(s.finished ? ok : accent)
          }
        }
        DynamicIslandExpandedRegion(.trailing) {
          if s.failed > 0 {
            Label("\(s.failed)", systemImage: "exclamationmark.triangle.fill")
              .font(.subheadline.monospacedDigit())
              .foregroundColor(danger)
          } else if s.active > 0 {
            Text("\(s.active) sending")
              .font(.subheadline)
              .foregroundColor(.secondary)
          }
        }
        DynamicIslandExpandedRegion(.bottom) {
          CurrentFileView(state: s)
        }
      } compactLeading: {
        Image(systemName: s.finished ? "checkmark" : "arrow.up")
          .foregroundColor(s.finished ? ok : accent)
          .font(.caption.weight(.bold))
      } compactTrailing: {
        HStack(spacing: 4) {
          Text("\(s.sent)/\(s.total)")
            .font(.caption.monospacedDigit().weight(.semibold))
          if !s.finished && s.currentProgress >= 0 {
            ProgressRing(value: s.currentProgress)
              .frame(width: 14, height: 14)
          }
        }
      } minimal: {
        if s.finished {
          Image(systemName: "checkmark").foregroundColor(ok)
        } else if s.currentProgress >= 0 {
          ProgressRing(value: s.currentProgress)
        } else {
          Image(systemName: "arrow.up").foregroundColor(accent)
        }
      }
    }
  }
}

@available(iOS 16.1, *)
private struct LockScreenView: View {
  let state: FTPActivityAttributes.ContentState
  let profile: String

  private var sending: Int { max(0, state.total - state.sent - state.failed) }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .center, spacing: 12) {
        // Current photo's progress as a ring, or the final result.
        ZStack {
          ProgressRing(value: state.finished ? 1 : max(0, state.currentProgress), lineWidth: 4)
            .opacity(state.finished || state.currentProgress >= 0 ? 1 : 0.35)
          Image(systemName: state.finished
                ? (state.failed > 0 ? "exclamationmark" : "checkmark")
                : "arrow.up")
            .font(.system(size: 15, weight: .bold))
            .foregroundColor(state.finished ? (state.failed > 0 ? danger : ok) : .white)
        }
        .frame(width: 40, height: 40)

        VStack(alignment: .leading, spacing: 2) {
          Text(state.finished ? "FTP done" : "Sending to \(profile)")
            .font(.system(size: 15, weight: .semibold))
            .lineLimit(1)
          Text(subtitle)
            .font(.system(size: 12, weight: .medium).monospacedDigit())
            .foregroundColor(.white.opacity(0.6))
            .lineLimit(1)
        }

        Spacer(minLength: 8)

        VStack(alignment: .trailing, spacing: 0) {
          Text("\(state.sent)")
            .font(.system(size: 26, weight: .bold).monospacedDigit())
            + Text("/\(state.total)")
            .font(.system(size: 15, weight: .semibold).monospacedDigit())
            .foregroundColor(.white.opacity(0.5))
          Text("sent")
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(.white.opacity(0.5))
        }
      }

      BatchBar(state: state)
        .frame(height: 6)

      HStack(spacing: 14) {
        Stat(icon: "arrow.up", value: state.finished ? 0 : sending, label: "Sending", tint: accent)
        Stat(icon: "checkmark", value: state.sent, label: "Sent", tint: ok)
        Stat(icon: "exclamationmark.triangle.fill", value: state.failed, label: "Failed", tint: danger)
        Spacer()
      }
    }
    .padding(16)
    .foregroundColor(.white)
  }

  private var subtitle: String {
    if state.finished {
      return state.failed > 0
        ? "\(state.failed) failed · open Flo File to resend"
        : "All \(state.total) photos sent"
    }
    if state.currentProgress >= 0 && !state.currentName.isEmpty {
      return "\(state.currentName) · \(Int((state.currentProgress * 100).rounded()))%"
    }
    return "Connecting…"
  }
}

/// Whole batch: sent (green), failed (red), current photo (accent).
@available(iOS 16.1, *)
private struct BatchBar: View {
  let state: FTPActivityAttributes.ContentState

  var body: some View {
    GeometryReader { geo in
      let total = max(1, Double(state.total))
      let w = geo.size.width
      let sentW = w * Double(state.sent) / total
      let failW = w * Double(state.failed) / total
      let curW = state.finished ? 0 : w * max(0, state.currentProgress) / total
      ZStack(alignment: .leading) {
        Capsule().fill(Color.white.opacity(0.12))
        HStack(spacing: 0) {
          Rectangle().fill(ok).frame(width: sentW)
          Rectangle().fill(accent).frame(width: curW)
          Spacer(minLength: 0)
          Rectangle().fill(danger).frame(width: failW)
        }
        .clipShape(Capsule())
      }
    }
  }
}

private struct Stat: View {
  let icon: String
  let value: Int
  let label: String
  let tint: Color

  var body: some View {
    HStack(spacing: 4) {
      Image(systemName: icon)
        .font(.system(size: 10, weight: .bold))
        .foregroundColor(value > 0 ? tint : .white.opacity(0.35))
      Text("\(value)")
        .font(.system(size: 13, weight: .bold).monospacedDigit())
        .foregroundColor(value > 0 ? .white : .white.opacity(0.35))
      Text(label)
        .font(.system(size: 12, weight: .medium))
        .foregroundColor(.white.opacity(0.5))
    }
  }
}

@available(iOS 16.1, *)
private struct CurrentFileView: View {
  let state: FTPActivityAttributes.ContentState

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      if state.finished {
        Text(state.failed > 0 ? "\(state.failed) failed — open Flo File to resend" : "All photos sent")
          .font(.caption)
          .foregroundColor(state.failed > 0 ? danger : .secondary)
      } else {
        HStack {
          Text(state.currentName.isEmpty ? "Waiting…" : state.currentName)
            .font(.caption)
            .lineLimit(1)
          Spacer()
          if state.currentProgress >= 0 {
            Text("\(Int((state.currentProgress * 100).rounded()))%")
              .font(.caption.monospacedDigit())
          }
        }
        .foregroundColor(.secondary)
        ProgressView(value: max(0, min(1, state.currentProgress)))
          .tint(accent)
        // Whole batch, thin.
        ProgressView(value: state.total == 0 ? 0 : Double(state.sent) / Double(state.total))
          .tint(ok)
          .scaleEffect(x: 1, y: 0.5, anchor: .center)
      }
    }
  }
}

private struct ProgressRing: View {
  let value: Double
  var lineWidth: CGFloat = 2.5

  var body: some View {
    ZStack {
      Circle().stroke(Color.white.opacity(0.2), lineWidth: lineWidth)
      Circle()
        .trim(from: 0, to: max(0.02, min(1, value)))
        .stroke(accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
        .rotationEffect(.degrees(-90))
    }
  }
}
