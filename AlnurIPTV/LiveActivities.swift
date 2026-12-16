import Foundation
import UIKit
import Combine
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Vibration (haptic) feedback – Settings → Vibration turns it off.
enum Haptics {
    static var enabled: Bool { UserDefaults.standard.object(forKey: "haptics") as? Bool ?? true }
    static var log = false      // simulator test: write every haptic into the log
    @MainActor static func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light, _ why: String = "") {
        guard enabled else { return }
        UIImpactFeedbackGenerator(style: style).impactOccurred()
        if log { dlog("haptic tap \(why)") }
    }
    @MainActor static func success(_ why: String = "") {
        guard enabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        if log { dlog("haptic success \(why)") }
    }
    @MainActor static func error(_ why: String = "") {
        guard enabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        if log { dlog("haptic error \(why)") }
    }
    @MainActor static func select(_ why: String = "") {
        guard enabled else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        if log { dlog("haptic select \(why)") }
    }
}

/// Dynamic Island / Lock Screen Live Activities: download progress, recording, sleep timer.
/// Needs the widget extension (AlnurIPTVWidgets) inside the IPA; without it / on old iOS nothing happens.
@MainActor
final class LiveActivities {
    static let shared = LiveActivities()
    private var bag = Set<AnyCancellable>()
    private var lastDLUpdate = Date.distantPast
    private var lastDLState: String = ""

    private init() {}

    func startObserving() {
        LiveActions.handler = { action, ref in
            await MainActor.run { LiveActivities.shared.handle(action, ref) }
        }
        Downloads.shared.$entries
            .receive(on: DispatchQueue.main)
            .sink { [weak self] e in self?.downloadsChanged(e) }
            .store(in: &bag)
        dlog("live activities: enabled=\(enabled)")
    }

    var enabled: Bool {
        #if canImport(ActivityKit)
        if #available(iOS 16.2, *) { return ActivityAuthorizationInfo().areActivitiesEnabled }
        #endif
        return false
    }

    // MARK: buttons in the island
    func handle(_ action: String, _ ref: String) {
        dlog("live activity button: \(action) \(ref)")
        switch action {
        case "dl-pause": if let e = Downloads.shared.entries.first(where: { $0.id == ref }) { Downloads.shared.pause(e) }
        case "dl-resume": if let e = Downloads.shared.entries.first(where: { $0.id == ref }) { Downloads.shared.resume(e) }
        case "rec-stop": if let pc = PlayerController.current, pc.recording { pc.toggleRecording() } else { recording(on: false, title: "") }
        case "sleep-15":
            if let pc = PlayerController.current, let at = pc.sleepAt {
                pc.sleepAt = at.addingTimeInterval(15 * 60); sleep(until: pc.sleepAt, title: pc.current.displayName)
            }
        case "sleep-off": PlayerController.current?.setSleep(minutes: 0); sleep(until: nil, title: "")
        default: break
        }
    }

    // MARK: downloads
    private func downloadsChanged(_ entries: [DownloadEntry]) {
        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *) else { return }
        // the one that runs (or the paused one that has an island already)
        let mine = Activity<IPTVActivityAttributes>.activities.filter { $0.attributes.kind == "download" }
        let active = entries.first { $0.state == .running || $0.state == .waiting }
        for a in mine where a.attributes.ref != active?.id {
            guard let e = entries.first(where: { $0.id == a.attributes.ref }) else { end(a, after: 0); continue }
            switch e.state {
            case .done:
                if !a.content.state.done { update(a, dlState(e)); end(a, after: 6); }
            case .failed:
                end(a, after: 0)
            case .paused:
                if !a.content.state.paused { update(a, dlState(e)) }
            default: break
            }
        }
        guard let e = active else { return }
        let st = dlState(e)
        if let a = mine.first(where: { $0.attributes.ref == e.id }) {
            let key = "\(Int(e.progress * 100))-\(st.paused)"
            if key != lastDLState && Date().timeIntervalSince(lastDLUpdate) > 2 {
                lastDLState = key; lastDLUpdate = Date()
                update(a, st)
            }
        } else {
            start(kind: "download", ref: e.id, st)
        }
        #endif
    }

    @available(iOS 16.2, *)
    private func dlState(_ e: DownloadEntry) -> IPTVActivityAttributes.ContentState {
        var s = IPTVActivityAttributes.ContentState(title: e.item.displayName)
        s.progress = e.progress
        s.speed = e.speed.map { String(format: "%.1f MB/s", $0 / 1_048_576) } ?? ""
        s.paused = e.state == .paused
        s.done = e.state == .done
        return s
    }

    // MARK: recording / sleep timer
    func recording(on: Bool, title: String) {
        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *) else { return }
        let old = Activity<IPTVActivityAttributes>.activities.filter { $0.attributes.kind == "record" }
        old.forEach { end($0, after: 0) }
        if on {
            var s = IPTVActivityAttributes.ContentState(title: title)
            s.subtitle = "Recording"; s.start = Date()
            start(kind: "record", ref: "rec", s)
        }
        #endif
    }

    func sleep(until: Date?, title: String) {
        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *) else { return }
        let old = Activity<IPTVActivityAttributes>.activities.filter { $0.attributes.kind == "sleep" }
        if let until {
            var s = IPTVActivityAttributes.ContentState(title: "Sleep timer")
            s.subtitle = "\(title) stops in"; s.end = until
            if let a = old.first { update(a, s); old.dropFirst().forEach { end($0, after: 0) } }
            else { start(kind: "sleep", ref: "sleep", s) }
        } else {
            old.forEach { end($0, after: 0) }
        }
        #endif
    }

    /// player closed: recording and sleep timer islands go away
    func playerClosed() {
        recording(on: false, title: "")
        sleep(until: nil, title: "")
    }

    // MARK: ActivityKit helpers
    #if canImport(ActivityKit)
    @available(iOS 16.2, *)
    private func start(kind: String, ref: String, _ s: IPTVActivityAttributes.ContentState) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { dlog("live activity \(kind): not allowed (Settings)"); return }
        do {
            _ = try Activity.request(attributes: IPTVActivityAttributes(kind: kind, ref: ref),
                                     content: ActivityContent(state: s, staleDate: nil), pushType: nil)
            dlog("live activity start \(kind) \(ref)")
        } catch {
            dlog("live activity \(kind) failed: \(error.localizedDescription)")
        }
    }
    @available(iOS 16.2, *)
    private func update(_ a: Activity<IPTVActivityAttributes>, _ s: IPTVActivityAttributes.ContentState) {
        Task { await a.update(ActivityContent(state: s, staleDate: nil)) }
    }
    @available(iOS 16.2, *)
    private func end(_ a: Activity<IPTVActivityAttributes>, after sec: Double) {
        let kind = a.attributes.kind
        Task {
            await a.end(nil, dismissalPolicy: sec > 0 ? .after(Date().addingTimeInterval(sec)) : .immediate)
            dlog("live activity end \(kind)")
        }
    }
    #endif
}
