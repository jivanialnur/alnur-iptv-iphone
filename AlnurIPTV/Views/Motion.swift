import SwiftUI

// 1.13 micro-interactions (from his 2nd reel): skeleton loading, poster → page zoom, rolling numbers, download ring.

// MARK: poster → movie page zoom (iOS 18+, older iOS: normal push)
private struct ZoomNSKey: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }
extension EnvironmentValues {
    var zoomNS: Namespace.ID? {
        get { self[ZoomNSKey.self] }
        set { self[ZoomNSKey.self] = newValue }
    }
}

extension View {
    /// the poster you tap …
    @ViewBuilder func zoomSource(_ id: String, _ ns: Namespace.ID?) -> some View {
        if #available(iOS 18.0, *), let ns { self.matchedTransitionSource(id: id, in: ns) } else { self }
    }
    /// … grows into the next page
    @ViewBuilder func zoomDestination(_ id: String, _ ns: Namespace.ID?) -> some View {
        if #available(iOS 18.0, *), let ns { self.navigationTransition(.zoom(sourceID: id, in: ns)) } else { self }
    }
    /// numbers roll: only the digits that change move
    func rollingNumber<V: Equatable>(_ value: V) -> some View {
        self.contentTransition(.numericText()).animation(.snappy(duration: 0.3), value: value)
    }
}

// MARK: skeleton (grey shapes of the real rows while the list loads, then a 0.2 s crossfade)
struct Shimmer: ViewModifier {
    @State private var on = false
    func body(content: Content) -> some View {
        content.opacity(on ? 0.45 : 1)
            .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: on)
            .onAppear { on = true }
    }
}

struct SkeletonRows: View {
    let kind: Kind
    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                card(rows: 2)
                card(rows: 6)
            }
            .padding(.horizontal, 16)
            .padding(.top, 72)       // below the search capsule
        }
        .scrollDisabled(true)
        .modifier(Shimmer())
        .accessibilityLabel("Loading \(kind.title.lowercased())")
        .onAppear { dlog("skeleton \(kind.rawValue) shown") }
    }

    private func card(rows: Int) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<rows, id: \.self) { i in
                HStack(spacing: 16) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).frame(width: 32, height: 32)
                    RoundedRectangle(cornerRadius: 4).frame(width: CGFloat([140, 110, 170, 95, 150, 125][i % 6]), height: 16)
                    Spacer()
                    Capsule().frame(width: 36, height: 20)
                }
                .foregroundStyle(Color.primary.opacity(0.10))
                .padding(.horizontal, 16)
                .frame(height: 56)
            }
        }
        .background(GlassRow())
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

// MARK: download button that is its own progress: ⬇ → ring filling up → ✓ drawn
struct DownloadRingLabel: View {
    let state: DownloadEntry.State?
    let progress: Double
    var size: CGFloat = 24
    @State private var checkTrim: CGFloat = 0

    var body: some View {
        ZStack {
            switch state {
            case .running?, .waiting?, .paused?:
                Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 3)
                Circle().trim(from: 0, to: max(0.02, progress))
                    .stroke(state == .paused ? Color.orange : Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.4), value: progress)
                Image(systemName: state == .paused ? "pause.fill" : "arrow.down")
                    .font(.system(size: size * 0.4, weight: .bold)).foregroundStyle(state == .paused ? Color.orange : Color.accentColor)
            case .done?:
                Circle().fill(Color.green)
                CheckShape().trim(from: 0, to: checkTrim)
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .padding(size * 0.27)
                    .onAppear { withAnimation(.easeOut(duration: 0.35).delay(0.1)) { checkTrim = 1 } }
            case .failed?:
                Image(systemName: "arrow.clockwise.circle").resizable().scaledToFit().foregroundStyle(.orange)
            default:
                Image(systemName: "arrow.down.circle").resizable().scaledToFit().foregroundStyle(Color.accentColor)
            }
        }
        .frame(width: size, height: size)
        .animation(.snappy(duration: 0.25), value: state)
    }
}

struct CheckShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.midY))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.38, y: r.maxY - r.height * 0.1))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height * 0.1))
        return p
    }
}

// MARK: 1.13.1 "unslop": no emoji in the UI – a leading emoji in a message becomes an Apple (SF Symbols) icon
enum MsgIcon {
    static let map: [(String, String)] = [
        ("🔇", "speaker.slash.fill"), ("🔊", "speaker.wave.2.fill"), ("☀️", "sun.max.fill"), ("⏩", "goforward"),
        ("⏪", "gobackward"), ("😴", "moon.zzz.fill"), ("⏺", "record.circle"), ("✅", "checkmark.circle.fill"),
        ("🔗", "link"), ("💬", "captions.bubble.fill"), ("📺", "tv"), ("🔒", "lock.fill"), ("🔓", "lock.open.fill"),
        ("👤", "person.crop.circle.fill"), ("⏸", "pause.circle.fill"), ("⚠️", "exclamationmark.triangle.fill"),
    ]
    /// "🔊 80%" → ("speaker.wave.2.fill", "80%")
    static func split(_ s: String) -> (icon: String?, text: String) {
        for (e, sym) in map where s.hasPrefix(e) {
            return (sym, String(s.dropFirst(e.count)).trimmingCharacters(in: .whitespaces))
        }
        return (nil, s)
    }
}

/// message / hint text with its icon in front (same font + colour as the text)
struct IconMessage: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        let p = MsgIcon.split(text)
        HStack(spacing: 8) {
            if let i = p.icon { Image(systemName: i).imageScale(.medium) }
            Text(p.text)
        }
    }
}
