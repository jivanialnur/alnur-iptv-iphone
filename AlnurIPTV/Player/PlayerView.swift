import SwiftUI
import UIKit
import VLCKit
import MediaPlayer
import AVFoundation

/// iPhone system volume (instant, same as the side buttons). An MPVolumeView must be on screen for this;
/// it is kept invisible and also hides the big system volume pop-up.
final class SystemVolume {
    private var kvo: NSKeyValueObservation?
    /// called with the new volume (0…1) whenever it changes – side buttons or our swipe
    func observe(_ onChange: @escaping (Float) -> Void) {
        try? AVAudioSession.sharedInstance().setActive(true)
        kvo = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { _, ch in
            if let v = ch.newValue { DispatchQueue.main.async { onChange(v) } }
        }
    }
    let view: MPVolumeView = {
        let v = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 1, height: 1))
        v.alpha = 0.01
        v.isUserInteractionEnabled = false
        return v
    }()
    private var slider: UISlider? { view.subviews.compactMap { $0 as? UISlider }.first }
    var value: Float {
        get { slider?.value ?? AVAudioSession.sharedInstance().outputVolume }
        set {
            guard let s = slider else { return }
            s.value = min(max(newValue, 0), 1)
            s.sendActions(for: .valueChanged)
        }
    }
}

struct VolumeHost: UIViewRepresentable {
    let volume: SystemVolume
    func makeUIView(context: Context) -> UIView {
        let c = UIView(frame: .zero)
        c.isUserInteractionEnabled = false
        c.addSubview(volume.view)
        return c
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

struct VLCVideoView: UIViewRepresentable {
    let pc: PlayerController
    func makeUIView(context: Context) -> UIView {
        let v = PiPVideoView()
        v.backgroundColor = .black
        v.pipMediaController = pc
        pc.videoView = v
        v.onPiPReady = { [weak pc] c in DispatchQueue.main.async { pc?.pipReady(c) } }
        pc.player.drawable = v
        return v
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

struct PlayerScreen: View {
    @StateObject private var pc: PlayerController
    @EnvironmentObject private var app: AppState
    @State private var showControls = true
    @State private var hint: String?
    @State private var dragMode = 0          // 1 brightness (left), 2 volume (right), 3 screen size (middle)
    @State private var dragStartValue: Float = 0
    @State private var dragStartBoost = 100
    @State private var scrubbing = false
    @State private var scrub: Double = 0
    @State private var hideTask: Task<Void, Never>?
    @State private var sysVolume = SystemVolume()
    @State private var showGuide = false
    @State private var showSubSearch = false
    @State private var isLandscape = true
    @State private var showSound = false
    @State private var showTotal = UserDefaults.standard.bool(forKey: "showTotalTime")
    @State private var locked = false          // 🔒 screen lock: all touches ignored
    @State private var showUnlock = false

    init(app: AppState, request: PlayRequest) {
        _pc = StateObject(wrappedValue: PlayerController(app: app, queue: request.queue, index: request.index))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Group {
                    Color.black
                    VolumeHost(volume: sysVolume).frame(width: 1, height: 1).allowsHitTesting(false)
                    VLCVideoView(pc: pc)

                    // gestures: tap = show/hide · swipe up/down: left = brightness, right = volume, middle = bigger / smaller / close
                    // movies / episodes: double tap left / right = −10 / +10 s, hold right = 2x speed (like YouTube)
                    HStack(spacing: 0) {
                        tapZone(0)
                        tapZone(1)
                        tapZone(2)
                    }
                    .gesture(swipe(geo.size))
                }
                .ignoresSafeArea()

                if let s = pc.status, pc.error == nil {
                    VStack(spacing: 10) {
                        ProgressView().tint(.white).scaleEffect(1.4)
                        Text(s).foregroundStyle(.white).font(.subheadline)
                    }
                    .allowsHitTesting(false)
                }

                if let e = pc.error { errorBox(e) }
                if let n = pc.nextIn { nextBox(n) }

                if let hint {
                    IconMessage(hint)
                        .rollingNumber(hint)
                        .font(.headline).foregroundStyle(.white)
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .glass(Capsule(), interactive: false)
                        .environment(\.colorScheme, .dark)
                        .allowsHitTesting(false)
                }

                if let m = pc.message {
                    VStack {
                        IconMessage(m).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .glass(Capsule(), interactive: false)
                            .environment(\.colorScheme, .dark)
                            .padding(.top, 70)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }

                if showControls && !showSound && !locked { controls(landscape: geo.size.width > geo.size.height, size: geo.size) }

                if locked { lockLayer }

                if showSound {
                    // tap outside closes; the video keeps playing behind
                    Color.black.opacity(0.001).ignoresSafeArea()
                        .onTapGesture { withAnimation(.easeInOut(duration: 0.25)) { showSound = false } }
                    let land = geo.size.width > geo.size.height
                    VStack {
                        if !land { Spacer() }
                        HStack {
                            if land { Spacer() }
                            SoundPanel(app: app) { pc.applySound() } onClose: {
                                withAnimation(.easeInOut(duration: 0.25)) { showSound = false }
                            }
                            .frame(width: land ? 340 : nil)
                            .frame(maxHeight: land ? .infinity : nil)
                            .padding(land ? .trailing : .horizontal, 12)
                            .padding(.vertical, land ? 12 : 8)
                        }
                    }
                    .transition(.move(edge: land ? .trailing : .bottom).combined(with: .opacity))
                }
            }
            .onAppear { pc.viewSize = geo.size; isLandscape = geo.size.width > geo.size.height }
            .onChange(of: geo.size) { s in
                pc.viewSize = s; isLandscape = s.width > s.height
                if pc.aspect == .fill { pc.applyAspect() }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .animation(.easeInOut(duration: 0.2), value: pc.message)
        .sheet(isPresented: $showGuide) { GuideSheet(pc: pc).presentationDetents([.medium, .large]) }
        .sheet(isPresented: $showSubSearch) { SubSearchSheet(pc: pc).presentationDetents([.medium, .large]) }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            pc.start()
            scheduleHide()
            if UserDefaults.standard.bool(forKey: "uitest_rec") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) { pc.toggleRecording() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 14) { pc.toggleRecording() }
            }
            if UserDefaults.standard.bool(forKey: "uitest_sound_panel") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) { showSound = true }
            }
            if let seq = UserDefaults.standard.string(forKey: "uitest_taps") {
                for (n, d) in seq.split(separator: ",").enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 10 + Double(n) * 0.4) {
                        if d == "hold" { startFast(); DispatchQueue.main.asyncAfter(deadline: .now() + 3) { endFast() } }
                        else { doubleTap(d == "right" ? 2 : 0) }
                    }
                }
            }
            if UserDefaults.standard.bool(forKey: "uitest_gestures") { dlog("gesture test: \(PlayerGestures.selfTest())") }
            if UserDefaults.standard.bool(forKey: "uitest_lock") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) { lockScreen() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) { dlog("lock state: locked=\(locked) controls=\(showControls)") }
            }
            if UserDefaults.standard.bool(forKey: "uitest_airplay") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) { pc.sendToTV() }
            }
            let sm = UserDefaults.standard.integer(forKey: "uitest_sleep")
            if sm > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { pc.setSleep(minutes: sm) } }
            if let seq = UserDefaults.standard.string(forKey: "uitest_swipes") {
                for (n, d) in seq.split(separator: ",").enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 6 + Double(n) * 3) {
                        middleSwipe(up: d == "up", down: d == "down", landscape: isLandscape)
                        dlog("after swipe: landscape=\(isLandscape) aspect=\(pc.aspect.title)")
                    }
                }
            }
            let pa = UserDefaults.standard.double(forKey: "uitest_portrait_after")
            if pa > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + pa) { toPortrait() } }
            sysVolume.observe { v in
                // side button down while boosted: the boost goes first
                if v < 0.99, app.settings.soundBoost > 100, dragMode != 2 {
                    app.settings.soundBoost = 100; app.saveSettings(); pc.applyBoost()
                }
                showHint((v == 0 ? "🔇 " : "🔊 ") + "\(Int((v * 100).rounded()))%")
            }
        }
        .onDisappear {
            pc.stop()
            UIApplication.shared.isIdleTimerDisabled = false
            Orientation.set(.portrait, prefer: .portrait)
        }
    }

    // MARK: overlay (glass controls like the Windows player)
    private func controls(landscape: Bool, size: CGSize) -> some View {
        VStack(spacing: 0) {
            // top: back · title / category · actions
            HStack(alignment: .center, spacing: 10) {
                GlassIcon(system: landscape ? "chevron.down" : "xmark", label: landscape ? "Portrait" : "Close") { landscape ? toPortrait() : close() }
                VStack(alignment: .leading, spacing: 1) {
                    Text(titleText).font(.headline).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    let cat = pc.categoryName
                    if !cat.isEmpty { Text(cat.uppercased()).font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.75)).lineLimit(1) }
                }
                .layoutPriority(1)
                .shadow(radius: 3)
                Spacer(minLength: 6)
                if landscape {
                    // full labels if they fit, otherwise icons only – text never breaks into letters
                    ViewThatFits(in: .horizontal) {
                        topActions(labels: true)
                        topActions(labels: false)
                    }
                } else {
                    if pc.recording { Text(recTitle).font(.caption.bold()).foregroundStyle(.red).padding(.horizontal, 10).frame(height: 30).glass(Capsule(), interactive: false) }
                    if !pc.isLive { GlassIcon(system: "arrow.down.circle", label: "Download") { app.download(pc.current) } }
                    GlassIcon(system: "lock.open", label: "Lock screen") { lockScreen() }
                    moreMenu
                }
            }
            .padding(.horizontal, 14).padding(.top, landscape ? 10 : 4)

            Spacer()
            if !landscape { transport(big: true) }
            Spacer()

            // bottom: progress + buttons
            VStack(spacing: 10) {
                progressRow
                if landscape {
                    HStack(spacing: 10) {
                        GlassIcon(system: pc.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", label: "Mute / sound") { pc.toggleMute(); scheduleHide() }
                        Spacer(minLength: 4)
                        GlassIcon(system: aspectIcon, label: "Screen size: \(pc.aspect.title)") { pc.cycleAspect(); scheduleHide() }
                        transport(big: false)
                        GlassIcon(system: "speaker.wave.3.fill", label: "Sound") { withAnimation(.easeInOut(duration: 0.25)) { showSound = true } }
                        subtitleMenu
                        audioMenu
                        settingsMenu
                        Spacer(minLength: 4)
                        if pc.pipAvailable { GlassIcon(system: "pip.enter", label: "Nani window (PiP)") { pc.startPiP() } }
                        GlassIcon(system: "arrow.down.right.and.arrow.up.left", label: "Portrait") { toPortrait() }
                    }
                } else {
                    HStack(spacing: 4) {
                        GlassIcon(system: pc.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", size: 40, label: "Mute / sound") { pc.toggleMute(); scheduleHide() }
                        GlassIcon(system: aspectIcon, size: 40, label: "Screen size: \(pc.aspect.title)") { pc.cycleAspect(); scheduleHide() }
                        GlassIcon(system: "speaker.wave.3.fill", size: 40, label: "Sound") { withAnimation(.easeInOut(duration: 0.25)) { showSound = true } }
                        subtitleMenu
                        audioMenu
                        settingsMenu
                        if pc.pipAvailable { GlassIcon(system: "pip.enter", size: 40, label: "Nani window (PiP)") { pc.startPiP() } }
                        GlassIcon(system: "arrow.up.left.and.arrow.down.right", size: 40, label: "Full screen") { toLandscape() }
                    }
                }
            }
            .padding(.horizontal, 14).padding(.bottom, landscape ? 8 : 6)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .environment(\.glassHelp, { [weak pc] t in pc?.say(t) })
        .background(
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom).frame(height: 140)
                Spacer()
                LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom).frame(height: 170)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        )
        .transition(.opacity)
    }

    private func topActions(labels: Bool) -> some View {
        HStack(spacing: 8) {
            if pc.isLive { GlassPill(title: recTitle, system: "record.circle", tint: pc.recording ? .red : .white, showTitle: labels) { pc.toggleRecording(); scheduleHide() } }
            GlassPill(title: "Link", system: "link", showTitle: labels) { pc.copyLink(); scheduleHide() }
            if !pc.isLive { GlassPill(title: "Download", system: "arrow.down.circle", showTitle: labels) { app.download(pc.current) } }
            if pc.isLive { GlassPill(title: "TV Guide", system: "info.circle", showTitle: labels) { showGuide = true } }
            GlassPill(title: "Open in VLC", system: "arrow.up.forward.app", showTitle: labels) { pc.openInVLC() }
            if !pc.isLive { GlassIcon(system: "airplayvideo", label: "TV (AirPlay)") { pc.sendToTV() } }
            GlassIcon(system: "lock.open", label: "Lock screen") { lockScreen() }
            GlassIcon(system: app.isFav(pc.current) ? "star.fill" : "star", tint: app.isFav(pc.current) ? .yellow : .white, label: "Favourite") { app.toggleFav(pc.current) }
        }
        .fixedSize()
    }

    /// ⏮  −30  ⏯  +30  ⏭
    private func transport(big: Bool) -> some View {
        HStack(spacing: big ? 22 : 10) {
            if pc.queue.count > 1 {
                GlassIcon(system: "backward.end.fill", size: big ? 52 : 44, label: "Previous") { pc.prev(); scheduleHide() }
                    .disabled(!pc.canPrev).opacity(pc.canPrev ? 1 : 0.35)
            }
            if !pc.isLive { GlassIcon(system: "gobackward.30", size: big ? 52 : 44, label: "Back 30 s") { pc.skip(-30); scheduleHide() } }
            GlassIcon(system: pc.isPlaying ? "pause.fill" : "play.fill", size: big ? 76 : 56,
                      font: .system(size: big ? 32 : 24, weight: .bold)) { pc.togglePause(); scheduleHide() }
            if !pc.isLive { GlassIcon(system: "goforward.30", size: big ? 52 : 44, label: "Forward 30 s") { pc.skip(30); scheduleHide() } }
            if pc.queue.count > 1 {
                GlassIcon(system: "forward.end.fill", size: big ? 52 : 44, label: "Next") { pc.next(); scheduleHide() }
                    .disabled(!pc.canNext).opacity(pc.canNext ? 1 : 0.35)
            }
        }
    }

    @ViewBuilder private var progressRow: some View {
        if pc.isLive {
            HStack {
                Button { pc.goLive(); scheduleHide() } label: {
                    HStack(spacing: 6) {
                        Circle().fill(.red).frame(width: 8, height: 8)
                        Text(pc.behindLive > 2 ? "GO LIVE (−\(fmtTime(Double(pc.behindLive))))" : "LIVE")
                            .font(.caption.weight(.bold))
                    }
                    .padding(.horizontal, 12).frame(height: 30)
                }
                .buttonStyle(.plain)
                .glass(Capsule())
                .disabled(pc.behindLive <= 2)
                Spacer()
                if pc.liveElapsed > 0 {
                    Text(fmtTime(Double(pc.liveElapsed))).font(.caption.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 12).frame(height: 30).glass(Capsule(), interactive: false)
                }
            }
        } else {
            HStack(spacing: 10) {
                Text(fmtTime(Double(scrubbing ? Int(scrub * Double(pc.lengthMs)) : pc.timeMs) / 1000))
                    .font(.caption.weight(.semibold).monospacedDigit())
                ScrubBar(value: scrubbing ? scrub : fraction,
                         buffered: pc.lengthMs > 0 ? Double(pc.bufferedMs) / Double(pc.lengthMs) : 0) { v, done in
                    if !scrubbing { scrubbing = true; hideTask?.cancel() }
                    scrub = v
                    if done { pc.seek(fraction: v); scrubbing = false; scheduleHide() }
                }
                // tap: total length ⇄ time left (like YouTube), remembered
                Button {
                    showTotal.toggle()
                    UserDefaults.standard.set(showTotal, forKey: "showTotalTime")
                } label: {
                    Text(showTotal ? fmtTime(Double(pc.lengthMs) / 1000)
                                   : "−" + fmtTime(Double(max(pc.lengthMs - pc.timeMs, 0)) / 1000))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .frame(minWidth: 56, minHeight: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14).frame(height: 40)
            .glass(Capsule(), interactive: false)
        }
    }

    private var recTitle: String {
        guard pc.recording, let s = pc.recordStarted else { return "Rec" }
        return "REC " + fmtTime(Date().timeIntervalSince(s))
    }

    private var aspectIcon: String {
        switch pc.aspect {
        case .fit: return "rectangle.arrowtriangle.2.inward"
        case .fill: return "rectangle.arrowtriangle.2.outward"
        case .wide: return "rectangle.ratio.16.to.9"
        case .classic: return "rectangle.ratio.4.to.3"
        }
    }

    private func lockScreen() {
        locked = true; showControls = false; showUnlock = true
        Haptics.tap(.medium, "lock")
        pc.say("🔒 Screen locked – hold the lock button to unlock")
        dlog("player: screen locked")
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { showUnlock = false }
    }

    /// 🔒: covers everything; a tap shows the 🔓 button, holding it 1 s unlocks
    private var lockLayer: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.001).ignoresSafeArea()
                .onTapGesture {
                    showUnlock = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { showUnlock = false }
                }
            if showUnlock {
                VStack(spacing: 6) {
                    Image(systemName: "lock.fill").font(.system(size: 22, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 58, height: 58).glass(Circle(), interactive: true)
                    Text("Hold to unlock").font(.caption.weight(.semibold)).foregroundStyle(.white)
                }
                .environment(\.colorScheme, .dark)
                .padding(.bottom, 40)
                .onLongPressGesture(minimumDuration: 1.0) {
                    locked = false; showUnlock = false; showControls = true; scheduleHide()
                    Haptics.tap(.medium, "unlock")
                    dlog("player: screen unlocked")
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showUnlock)
    }

    private var moreMenu: some View {
        Menu {
            Button { app.toggleFav(pc.current) } label: {
                Label(app.isFav(pc.current) ? "Remove from Favourites" : "Add to Favourites", systemImage: app.isFav(pc.current) ? "star.fill" : "star")
            }
            if pc.isLive {
                Button { pc.toggleRecording() } label: { Label(pc.recording ? "Stop recording" : "Record", systemImage: "record.circle") }
                Button { showGuide = true } label: { Label("TV Guide", systemImage: "info.circle") }
            }
            Button { pc.copyLink() } label: { Label("Copy link", systemImage: "link") }
            if !pc.isLive { Button { app.download(pc.current) } label: { Label("Download", systemImage: "arrow.down.circle") } }
            Button { pc.openInVLC() } label: { Label("Open in VLC", systemImage: "arrow.up.forward.app") }
            if !pc.isLive { Button { pc.sendToTV() } label: { Label("TV (AirPlay)", systemImage: "airplayvideo") } }
        } label: { GlassMenuLabel(system: "ellipsis") }
    }

    private var subtitleMenu: some View {
        Menu {
            let s = pc.subtitleTracks
            if s.isEmpty { Text("No subtitles") }
            ForEach(s) { t in
                Button { pc.setSub(t.id) } label: { Label(t.name, systemImage: t.id == pc.currentSub ? "checkmark" : "captions.bubble") }
            }
            if !pc.isLive {
                Divider()
                Button { showSubSearch = true } label: { Label("Search online…", systemImage: "magnifyingglass") }
            }
        } label: { GlassMenuLabel(system: "captions.bubble") }
    }

    private var audioMenu: some View {
        Menu {
            let a = pc.audioTracks
            if a.isEmpty { Text("No audio tracks") }
            ForEach(a) { t in
                Button { pc.setAudio(t.id) } label: { Label(t.name, systemImage: t.id == pc.currentAudio ? "checkmark" : "speaker.wave.2") }
            }
        } label: { GlassMenuLabel(system: "music.note.list") }
    }

    private var settingsMenu: some View {
        Menu {
            if !pc.isLive {
                Menu("Speed (\(pc.rate == 1 ? "normal" : String(format: "%.2gx", pc.rate)))") {
                    ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 2], id: \.self) { r in
                        Button { pc.setRate(r) } label: { Label(r == 1 ? "Normal" : String(format: "%.2gx", r), systemImage: r == pc.rate ? "checkmark" : "speedometer") }
                    }
                }
            }
            Menu(pc.sleepAt == nil ? "Sleep timer" : "Sleep timer (on)") {
                ForEach([0, 15, 30, 60, 90], id: \.self) { m in
                    Button { pc.setSleep(minutes: m) } label: { Text(m == 0 ? "Off" : "\(m) min") }
                }
            }
            Menu("Screen: \(pc.aspect.title)") {
                ForEach(PlayerController.AspectMode.allCases, id: \.self) { a in
                    Button { pc.aspect = a; pc.applyAspect() } label: { Label(a.title, systemImage: a == pc.aspect ? "checkmark" : "rectangle") }
                }
            }
        } label: { GlassMenuLabel(system: "gearshape.fill") }
    }

    private func errorBox(_ e: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.yellow)
            Text(e).multilineTextAlignment(.center).foregroundStyle(.white)
            HStack(spacing: 12) {
                Button("Try again") { pc.retry() }.buttonStyle(.borderedProminent)
                if pc.isLive && pc.canNext { Button("Next channel") { pc.next() }.buttonStyle(.bordered).tint(.white) }
                Button("Close") { close() }.buttonStyle(.bordered).tint(.white)
            }
        }
        .padding(24)
        .glass(RoundedRectangle(cornerRadius: 24), interactive: false)
        .environment(\.colorScheme, .dark)
        .padding(30)
    }

    private func nextBox(_ n: Int) -> some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Next episode in \(n) s…").foregroundStyle(.white).font(.subheadline.bold())
                    HStack {
                        Button("Play now") { pc.cancelAutoNext(); pc.next() }.buttonStyle(.borderedProminent)
                        Button("Cancel") { pc.cancelAutoNext() }.buttonStyle(.bordered).tint(.white)
                    }
                }
                .padding(16)
                .glass(RoundedRectangle(cornerRadius: 22), interactive: false)
                .environment(\.colorScheme, .dark)
            }
        }
        .padding(30)
    }

    private var titleText: String {
        let c = pc.current
        if c.kind == .live, let n = c.num { return "\(n) · \(c.name)" }
        return c.displayName
    }

    private var fraction: Double { pc.lengthMs > 0 ? Double(pc.timeMs) / Double(pc.lengthMs) : 0 }

    // MARK: actions
    private func close() {
        pc.stop()
        app.closePlayer()
    }

    private func tapZone(_ zone: Int) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(
                TapGesture(count: 2).onEnded { doubleTap(zone) }
                    .exclusively(before: TapGesture().onEnded { toggleControls() })
            )
            .onLongPressGesture(minimumDuration: 0.5, maximumDistance: 15, perform: {
                if zone == 2 { startFast() }
            }, onPressingChanged: { pressing in
                if !pressing { endFast() }
            })
    }

    @State private var tapSum = 0
    @State private var tapSumTask: Task<Void, Never>?
    @State private var fastFrom: Float?

    /// double tap: right = +10 s, left = −10 s; quick repeated double taps add up (+20, +30 …)
    private func doubleTap(_ zone: Int) {
        guard !pc.isLive, zone != 1 else { toggleControls(); return }
        let step = zone == 2 ? 10 : -10
        if (tapSum > 0) != (step > 0) { tapSum = 0 }
        tapSum += step
        pc.skip(step)
        dlog("double tap \(zone == 2 ? "right" : "left") \(step > 0 ? "+" : "")\(step) (total \(tapSum))")
        showHint(tapSum > 0 ? "⏩ +\(tapSum) s" : "⏪ \(tapSum) s")
        tapSumTask?.cancel()
        tapSumTask = Task { try? await Task.sleep(nanoseconds: 1_000_000_000); if !Task.isCancelled { tapSum = 0 } }
    }

    /// hold on the right side = 2x speed while held
    private func startFast() {
        guard !pc.isLive, fastFrom == nil else { return }
        fastFrom = pc.rate
        pc.setRate(2, quiet: true)
        hint = "⏩ 2x speed"
        hintTask?.cancel()
    }
    private func endFast() {
        guard let r = fastFrom else { return }
        fastFrom = nil
        pc.setRate(r, quiet: true)
        hint = nil
    }

    /// YouTube-like middle swipe: up = bigger, down = smaller / close.
    private func middleSwipe(up: Bool, down: Bool, landscape: Bool) {
        guard up || down else { return }
        dlog("middle swipe \(up ? "up" : "down") landscape=\(landscape)")
        if up {
            if !landscape { toLandscape() }
            else if pc.aspect != .fill { pc.aspect = .fill; pc.applyAspect(); pc.say("Zoom: fill screen") }
        } else {
            if landscape {
                if pc.aspect == .fill { pc.aspect = .fit; pc.applyAspect(); pc.say("Zoom off") }
                else { toPortrait() }
            } else {
                close()
            }
        }
    }

    private func toPortrait() {
        dlog("player: to portrait")
        Orientation.set(.allButUpsideDown, prefer: .portrait)
        withAnimation { showControls = true }
        scheduleHide()
    }
    private func toLandscape() {
        dlog("player: to landscape")
        Orientation.set(.allButUpsideDown, prefer: .landscapeRight)
        withAnimation { showControls = true }
        scheduleHide()
    }

    @State private var hintTask: Task<Void, Never>?
    private func showHint(_ h: String) {
        hint = h
        hintTask?.cancel()
        hintTask = Task { try? await Task.sleep(nanoseconds: 1_200_000_000); if !Task.isCancelled && dragMode == 0 { hint = nil } }
    }

    private func toggleControls() {
        withAnimation(.easeInOut(duration: 0.2)) { showControls.toggle() }
        if showControls { scheduleHide() }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        if UserDefaults.standard.bool(forKey: "uitest_keep_controls") { return }
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled && !scrubbing && !showGuide && pc.error == nil {
                withAnimation(.easeInOut(duration: 0.3)) { showControls = false }
            }
        }
    }

    private func swipe(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { v in
                if dragMode == 0 {
                    let x = v.startLocation.x
                    if abs(v.translation.width) > abs(v.translation.height) {
                        // sideways from the left / right edge = Back (like Android gesture navigation)
                        guard x <= PlayerGestures.edge || x >= size.width - PlayerGestures.edge else { return }
                        dragMode = 4
                    } else {
                        dragMode = x < size.width / 3 ? 1 : x > size.width * 2 / 3 ? 2 : 3
                        dragStartValue = dragMode == 1 ? Float(UIScreen.main.brightness) : sysVolume.value
                        dragStartBoost = app.settings.soundBoost
                    }
                }
                if dragMode == 4 {
                    if PlayerGestures.isEdgeBack(startX: v.startLocation.x, width: size.width, dx: v.translation.width, dy: v.translation.height) {
                        showHint(v.startLocation.x < size.width / 2 ? "‹  Back" : "Back  ›")
                    }
                    return
                }
                if dragMode == 3 { return }
                let delta = Float(-v.translation.height / max(size.height * 0.8, 1))
                if dragMode == 1 {
                    let b = min(max(dragStartValue + delta, 0), 1)
                    // vibration once when the brightness reaches its end (0 % / 100 %)
                    if (b <= 0 || b >= 1) && abs(Float(UIScreen.main.brightness) - b) > 0.001 { Haptics.tap(.light, "brightness end") }
                    UIScreen.main.brightness = CGFloat(b)
                    showHint("☀️ \(Int(b * 100))%")
                } else if dragMode == 2 {
                    // like VLC: one swipe goes up to 100 % and stops there; lift the finger and swipe again for 100…200 %
                    let r = PlayerGestures.volumeSwipe(startSys: dragStartValue, startBoost: dragStartBoost, delta: delta)
                    // vibration when the volume reaches 100 % and when the boost reaches 200 %
                    if r.sys >= 1 && sysVolume.value < 0.995 && r.boost == 100 { Haptics.tap(.medium, "volume 100") }
                    if r.boost == 200 && app.settings.soundBoost != 200 { Haptics.tap(.heavy, "boost 200") }
                    if abs(r.sys - sysVolume.value) >= 0.01 { sysVolume.value = r.sys }
                    if r.boost != app.settings.soundBoost {
                        app.settings.soundBoost = r.boost
                        pc.applyBoost(log: false)
                    }
                    if r.boost > 100 {
                        showHint((r.boost > 150 ? "⚠️ " : "🔊 ") + "\(r.boost)% boost")
                    } else if r.capped {
                        showHint("🔊 100%  ·  swipe again for boost")
                    } else {
                        showHint((r.sys == 0 ? "🔇 " : "🔊 ") + "\(Int((r.sys * 100).rounded()))%")
                    }
                }
            }
            .onEnded { v in
                if dragMode == 4 {
                    if PlayerGestures.isEdgeBack(startX: v.startLocation.x, width: size.width, dx: v.translation.width, dy: v.translation.height) {
                        dlog("player: edge swipe back (landscape=\(size.width > size.height))")
                        Haptics.tap(.medium, "edge back")
                        hint = nil
                        if size.width > size.height { toPortrait() } else { close() }
                    }
                    dragMode = 0
                    return
                }
                if dragMode == 2 { app.saveSettings(); dlog("swipe volume end: system \(Int(sysVolume.value * 100))% boost \(app.settings.soundBoost)%") }
                if dragMode == 3 { middleSwipe(up: v.translation.height < -50, down: v.translation.height > 50, landscape: size.width > size.height) }
                dragMode = 0
                if let h = hint { showHint(h) }
            }
    }
}

/// UIKit host for the player: SwiftUI's fullScreenCover only allows portrait, this one allows landscape.
final class PlayerHost: UIHostingController<AnyView> {
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .allButUpsideDown }
    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation { .landscapeRight }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    @MainActor private static var rootVC: UIViewController? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }.first(where: { $0.isKeyWindow })?.rootViewController
    }

    /// Opens the player. If an old player is still closing (animation), waits for it first –
    /// otherwise iOS silently refuses to show the new one.
    @MainActor static func present(_ view: AnyView, tries: Int = 0) {
        guard let root = rootVC else { return }
        if let shown = root.presentedViewController {
            if tries < 15 && (shown.isBeingDismissed || shown.isBeingPresented || shown is PlayerHost) {
                if shown is PlayerHost && !shown.isBeingDismissed { root.dismiss(animated: false) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { present(view, tries: tries + 1) }
                return
            }
            root.dismiss(animated: false)
        }
        let host = PlayerHost(rootView: view)
        host.modalPresentationStyle = .fullScreen
        host.view.backgroundColor = .black
        AppDelegate.mask = .allButUpsideDown
        dlog("player shown")
        root.present(host, animated: true) {
            Orientation.set(.allButUpsideDown, prefer: .landscapeRight)
        }
    }

    @MainActor static func dismissIfShown() {
        guard let root = rootVC, let shown = root.presentedViewController as? PlayerHost, !shown.isBeingDismissed else { return }
        root.dismiss(animated: true)
    }
}

/// TV Guide (now / next) – this server often has no programme data.
struct GuideSheet: View {
    @ObservedObject var pc: PlayerController
    @State private var items: [Xtream.EPGItem]?
    @State private var failed: String?

    var body: some View {
        NavigationStack {
            List {
                if let items {
                    if items.isEmpty {
                        Text("No programme information for this channel on the server.").foregroundStyle(.secondary)
                    }
                    ForEach(items) { e in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(e.title).font(.headline)
                                Spacer()
                                if let s = e.start { Text(s.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary) }
                            }
                            if !e.desc.isEmpty { Text(e.desc).font(.subheadline).foregroundStyle(.secondary).lineLimit(3) }
                        }
                    }
                } else if let failed {
                    Text(failed).foregroundStyle(.red)
                } else {
                    HStack { Spacer(); ProgressView(); Spacer() }
                }
            }
            .navigationTitle(pc.current.name)
            .navigationBarTitleDisplayMode(.inline)
        }
        .task {
            guard let acc = pc.app.account else { return }
            do { items = try await Xtream.shortEPG(pc.current, acc: acc, ua: pc.app.apiUA) }
            catch { failed = error.localizedDescription }
        }
    }
}

/// Progress bar like the Windows player: white = watched, grey = already loaded, faint = not loaded yet.
struct ScrubBar: View {
    let value: Double
    let buffered: Double
    let onChange: (Double, Bool) -> Void
    @State private var dragging = false

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let v = min(max(value, 0), 1), b = min(max(buffered, v), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.22)).frame(height: dragging ? 8 : 5)
                Capsule().fill(.white.opacity(0.55)).frame(width: w * b, height: dragging ? 8 : 5)
                Capsule().fill(.white).frame(width: w * v, height: dragging ? 8 : 5)
                Circle().fill(.white).frame(width: dragging ? 22 : 16, height: dragging ? 22 : 16)
                    .shadow(radius: 2)
                    .offset(x: w * v - (dragging ? 11 : 8))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in dragging = true; onChange(min(max(d.location.x / max(w, 1), 0), 1), false) }
                .onEnded { d in dragging = false; onChange(min(max(d.location.x / max(w, 1), 0), 1), true) })
            .animation(.easeOut(duration: 0.15), value: dragging)
        }
        .frame(height: 30)
    }
}

/// Sound panel: volume boost (100–200 %, limiter) and auto-level. Right side in landscape, bottom in portrait.
struct SoundPanel: View {
    @ObservedObject var app: AppState
    var onApply: () -> Void = {}
    var onClose: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Sound", systemImage: "speaker.wave.3.fill").font(.headline)
                Spacer()
                if let onClose { Button { onClose() } label: { Image(systemName: "xmark").font(.headline).frame(width: 36, height: 36) }.buttonStyle(.plain).glass(Circle()) }
            }
            SoundControls(app: app, onApply: onApply)
        }
        .padding(18)
        .foregroundStyle(.white)
        .glass(RoundedRectangle(cornerRadius: 28), interactive: false)
        .environment(\.colorScheme, .dark)
    }
}

/// Volume boost – used in the player panel and in Settings.
struct SoundControls: View {
    @ObservedObject var app: AppState
    var onApply: () -> Void = {}
    @State private var editing = false

    private var boost: Binding<Double> {
        Binding(get: { Double(app.settings.soundBoost) },
                set: { app.settings.soundBoost = Int(($0 / 5).rounded() * 5) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Volume boost")
                    Spacer()
                    Text("\(app.settings.soundBoost)%").font(.body.monospacedDigit().weight(.semibold))
                        .rollingNumber(app.settings.soundBoost)
                }
                Slider(value: boost, in: 100...200, onEditingChanged: { e in
                    editing = e
                    if !e { app.saveSettings(); dlog("boost set \(app.settings.soundBoost)%"); onApply() }
                })
                if app.settings.soundBoost > 150 {
                    Label("Above 150% the sound may distort", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Button {
                app.settings.soundBoost = 100
                app.saveSettings(); onApply()
            } label: { Label("Reset to default", systemImage: "arrow.counterclockwise") }
            .disabled(app.settings.soundBoost == 100)
        }
    }
}

/// Player swipe rules (pure functions, so the simulator test can check them).
enum PlayerGestures {
    /// how close to the left / right edge a Back swipe must start (points)
    static let edge: CGFloat = 40

    /// Sideways swipe from the left edge to the right (or right edge to the left), at least 70 pt, mostly flat.
    static func isEdgeBack(startX: CGFloat, width: CGFloat, dx: CGFloat, dy: CGFloat) -> Bool {
        let fromLeft = startX <= edge, fromRight = startX >= width - edge
        guard fromLeft || fromRight, abs(dx) > abs(dy) * 1.5 else { return false }
        return fromLeft ? dx > 70 : dx < -70
    }

    /// Volume swipe like VLC. A swipe that starts below 100 % stops at 100 % (`capped`);
    /// a swipe that starts at 100 % goes on into the boost (up to 200 %) – and back down again.
    static func volumeSwipe(startSys: Float, startBoost: Int, delta: Float) -> (sys: Float, boost: Int, capped: Bool) {
        if startSys >= 0.99 {
            let total = min(max(1 + Float(max(startBoost - 100, 0)) / 100 + delta, 0), 2)
            let boost = 100 + Int((max(total - 1, 0) * 100 / 5).rounded()) * 5
            return (min(total, 1), boost, false)
        }
        let want = startSys + delta
        return (min(max(want, 0), 1), 100, want > 1)
    }

    /// self-check for the simulator test
    static func selfTest() -> String {
        var bad: [String] = []
        func chk(_ name: String, _ ok: Bool) { if !ok { bad.append(name) } }
        var r = volumeSwipe(startSys: 0.3, startBoost: 100, delta: 1.0)
        chk("first swipe stops at 100", r.sys == 1 && r.boost == 100 && r.capped)
        r = volumeSwipe(startSys: 1.0, startBoost: 100, delta: 0.5)
        chk("second swipe boosts to 150", r.sys == 1 && r.boost == 150)
        r = volumeSwipe(startSys: 1.0, startBoost: 150, delta: 0.9)
        chk("boost max 200", r.boost == 200)
        r = volumeSwipe(startSys: 1.0, startBoost: 150, delta: -0.8)
        chk("down from boost below 100", abs(r.sys - 0.7) < 0.01 && r.boost == 100)
        chk("left edge back", isEdgeBack(startX: 10, width: 400, dx: 120, dy: 10))
        chk("right edge back", isEdgeBack(startX: 395, width: 400, dx: -100, dy: 5))
        chk("middle is not back", !isEdgeBack(startX: 200, width: 400, dx: 120, dy: 10))
        chk("wrong direction", !isEdgeBack(startX: 10, width: 400, dx: -100, dy: 0))
        chk("too steep", !isEdgeBack(startX: 10, width: 400, dx: 80, dy: 70))
        return bad.isEmpty ? "all ok" : "FAILED " + bad.joined(separator: ", ")
    }
}
