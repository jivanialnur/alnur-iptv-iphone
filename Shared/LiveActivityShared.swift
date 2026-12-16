import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif
#if canImport(AppIntents)
import AppIntents
#endif

/// Live Activity (Dynamic Island / Lock Screen) – shared by the app and the widget extension.
/// kind: "download" · "record" · "sleep"
@available(iOS 16.1, *)
struct IPTVActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var title: String
        var subtitle: String = ""
        var progress: Double = 0          // download 0…1
        var speed: String = ""            // "4.2 MB/s"
        var start: Date = Date()          // recording start
        var end: Date? = nil              // sleep timer end
        var paused: Bool = false
        var done: Bool = false
    }
    var kind: String
    var ref: String                       // download id / channel id
}

/// Buttons in the Live Activity (iOS 17+). The intent runs inside the APP (LiveActivityIntent),
/// which sets `LiveActions.handler` at start; in the widget extension it is never performed.
enum LiveActions {
    static var handler: ((String, String) async -> Void)?
}

#if canImport(AppIntents)
@available(iOS 17.0, *)
struct LiveActionIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Alnur IPTV action"
    static var isDiscoverable: Bool = false
    @Parameter(title: "Action") var action: String
    @Parameter(title: "Ref") var ref: String
    init() {}
    init(action: String, ref: String) { self.action = action; self.ref = ref }
    func perform() async throws -> some IntentResult {
        await LiveActions.handler?(action, ref)
        return .result()
    }
}
#endif
