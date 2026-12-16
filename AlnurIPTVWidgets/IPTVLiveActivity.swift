import SwiftUI
import WidgetKit
import ActivityKit
import AppIntents

@main
struct AlnurIPTVWidgets: WidgetBundle {
    var body: some Widget {
        IPTVLiveActivity()
    }
}

/// Dynamic Island + Lock Screen: download progress, recording time, sleep timer.
struct IPTVLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: IPTVActivityAttributes.self) { ctx in
            LockView(kind: ctx.attributes.kind, ref: ctx.attributes.ref, s: ctx.state)
                .padding(14)
                .activityBackgroundTint(Color.black.opacity(0.78))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { ctx in
            let k = ctx.attributes.kind, s = ctx.state, ref = ctx.attributes.ref
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Badge(kind: k, done: s.done).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    BigValue(kind: k, s: s).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.title).font(.headline).lineLimit(1)
                        Text(subtitle(k, s)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        if k == "download" {
                            ProgressView(value: s.progress).tint(s.paused ? .orange : .blue)
                        }
                        Buttons(kind: k, ref: ref, s: s)
                    }
                }
            } compactLeading: {
                Badge(kind: k, done: s.done, small: true).padding(.leading, 2)
            } compactTrailing: {
                SmallValue(kind: k, s: s)
            } minimal: {
                Badge(kind: k, done: s.done, small: true)
            }
            .keylineTint(color(k))
        }
    }
}

private func color(_ k: String) -> Color {
    switch k {
    case "record": return .red
    case "sleep": return .indigo
    default: return .blue
    }
}

private func subtitle(_ k: String, _ s: IPTVActivityAttributes.ContentState) -> String {
    switch k {
    case "download":
        if s.done { return "Downloaded ✓" }
        if s.paused { return "Paused · \(Int(s.progress * 100))%" }
        return s.speed.isEmpty ? "Downloading…" : "Downloading · \(s.speed)"
    case "record": return s.subtitle.isEmpty ? "Recording" : s.subtitle
    default: return s.subtitle.isEmpty ? "Player closes in" : s.subtitle
    }
}

private struct Badge: View {
    let kind: String
    var done = false
    var small = false
    var body: some View {
        let icon = kind == "record" ? "record.circle.fill" : kind == "sleep" ? "moon.fill" : (done ? "checkmark.circle.fill" : "arrow.down.circle.fill")
        Image(systemName: icon)
            .font(small ? .body : .title)
            .foregroundStyle(done ? .green : color(kind))
    }
}

/// compact right side: 62 % · 12:30 · 24:59
private struct SmallValue: View {
    let kind: String
    let s: IPTVActivityAttributes.ContentState
    var body: some View {
        switch kind {
        case "record":
            Text(timerInterval: s.start...Date.distantFuture, countsDown: false)
                .font(.system(size: 15, weight: .semibold)).monospacedDigit().foregroundStyle(.red)
                .multilineTextAlignment(.trailing).frame(width: 56, alignment: .trailing)
        case "sleep":
            if let e = s.end {
                Text(timerInterval: Date()...max(e, Date()), countsDown: true)
                    .font(.system(size: 15, weight: .semibold)).monospacedDigit().foregroundStyle(.indigo)
                    .multilineTextAlignment(.trailing).frame(width: 52, alignment: .trailing)
            }
        default:
            Text(s.done ? "✓" : "\(Int(s.progress * 100))%")
                .font(.system(size: 15, weight: .semibold)).monospacedDigit()
                .foregroundStyle(s.done ? .green : .blue)
                .lineLimit(1).fixedSize()
        }
    }
}

private struct BigValue: View {
    let kind: String
    let s: IPTVActivityAttributes.ContentState
    var body: some View {
        switch kind {
        case "record":
            Text(timerInterval: s.start...Date.distantFuture, countsDown: false)
                .font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(.red).frame(maxWidth: 90, alignment: .trailing)
        case "sleep":
            if let e = s.end {
                Text(timerInterval: Date()...max(e, Date()), countsDown: true)
                    .font(.title2.weight(.semibold)).monospacedDigit().frame(maxWidth: 80, alignment: .trailing)
            }
        default:
            Text(s.done ? "✓" : "\(Int(s.progress * 100))%").font(.title3.weight(.semibold)).monospacedDigit()
                .foregroundStyle(s.done ? .green : .blue)
        }
    }
}

/// Pause / Resume · Stop recording · +15 min / Cancel timer (buttons need iOS 17; older iOS: tap opens the app)
private struct Buttons: View {
    let kind: String
    let ref: String
    let s: IPTVActivityAttributes.ContentState
    var body: some View {
        if #available(iOS 17.0, *), !s.done {
            HStack(spacing: 10) {
                switch kind {
                case "download":
                    Button(intent: LiveActionIntent(action: s.paused ? "dl-resume" : "dl-pause", ref: ref)) {
                        Label(s.paused ? "Resume" : "Pause", systemImage: s.paused ? "play.fill" : "pause.fill").frame(maxWidth: .infinity)
                    }
                case "record":
                    Button(intent: LiveActionIntent(action: "rec-stop", ref: ref)) {
                        Label("Stop recording", systemImage: "stop.fill").foregroundStyle(.red).frame(maxWidth: .infinity)
                    }
                default:
                    Button(intent: LiveActionIntent(action: "sleep-15", ref: ref)) {
                        Text("+15 min").frame(maxWidth: .infinity)
                    }
                    Button(intent: LiveActionIntent(action: "sleep-off", ref: ref)) {
                        Text("Cancel timer").frame(maxWidth: .infinity)
                    }
                }
            }
            .buttonStyle(.bordered)
            .tint(.white)
            .font(.subheadline.weight(.semibold))
        }
    }
}

private struct LockView: View {
    let kind: String
    let ref: String
    let s: IPTVActivityAttributes.ContentState
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Badge(kind: kind, done: s.done)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title).font(.headline).foregroundStyle(.white).lineLimit(1)
                    Text(subtitle(kind, s)).font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                }
                Spacer()
                BigValue(kind: kind, s: s).foregroundStyle(.white)
            }
            if kind == "download" && !s.done { ProgressView(value: s.progress).tint(s.paused ? .orange : .blue) }
            Buttons(kind: kind, ref: ref, s: s)
        }
    }
}
