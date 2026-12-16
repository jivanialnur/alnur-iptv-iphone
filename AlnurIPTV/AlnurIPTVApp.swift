import SwiftUI
import AVFoundation
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    static var mask: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        if UserDefaults.standard.object(forKey: "uitest_login") != nil || UserDefaults.standard.object(forKey: "uitest_play") != nil
            || UserDefaults.standard.object(forKey: "uitest_tab") != nil || UserDefaults.standard.bool(forKey: "uitest_log")
            || UserDefaults.standard.object(forKey: "uitest_search") != nil {
            TestLog.enabled = true
            HangWatch.start()
        }
        _ = Downloads.shared
        Haptics.log = TestLog.enabled
        Task { @MainActor in LiveActivities.shared.startObserving() }
        URLCache.shared = URLCache(memoryCapacity: 30 * 1024 * 1024, diskCapacity: 300 * 1024 * 1024)
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        if identifier == Downloads.sessionID { Downloads.shared.backgroundDone = completionHandler }
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        AppDelegate.mask
    }
}

/// Browsing is portrait only; the player may turn to landscape.
enum Orientation {
    @MainActor static func set(_ mask: UIInterfaceOrientationMask, prefer: UIInterfaceOrientationMask) {
        AppDelegate.mask = mask
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for w in scene.windows {
                var vc = w.rootViewController
                while let v = vc {
                    v.setNeedsUpdateOfSupportedInterfaceOrientations()
                    vc = v.presentedViewController
                }
            }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: prefer)) { e in dlog("rotate error: \(e.localizedDescription)") }
        }
    }
}

@main
struct AlnurIPTVApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var app = AppState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .tint(AppTheme.accent(app.settings.accent))
                .onAppear {
                    if let t = UserDefaults.standard.string(forKey: "uitest_theme") {
                        let p = t.split(separator: ",").map(String.init)
                        app.settings.theme = p[0]; if p.count > 1 { app.settings.accent = p[1] }
                        app.saveSettings()
                    }
                    if let k = UserDefaults.standard.string(forKey: "uitest_keys") {
                        // e.g. "subdl=testkey,tmdb=testkey"
                        for kv in k.split(separator: ",") {
                            let p = kv.split(separator: "=", maxSplits: 1).map(String.init)
                            guard p.count == 2 else { continue }
                            switch p[0] { case "subdl": app.settings.subdlKey = p[1]; case "os": app.settings.osKey = p[1]
                                          case "tmdb": app.settings.tmdbKey = p[1]; default: break }
                        }
                        app.saveSettings()
                    }
                    AppTheme.apply(app.settings)
                }
        }
    }
}
