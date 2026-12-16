import SwiftUI
import AVKit

/// Quality / year / "same movie" key read from the title (the server puts them in the name: "Scene (2026) (Hindi) 4K").
enum MovieMeta {
    enum Quality: Int, Comparable {
        case cam = 0, sd, hd, fhd, k4
        static func < (a: Quality, b: Quality) -> Bool { a.rawValue < b.rawValue }
        var label: String { [.cam: "CAM", .sd: "SD", .hd: "HD", .fhd: "FHD", .k4: "4K"][self] ?? "" }
        var color: Color {
            switch self {
            case .k4: return Color(red: 0.78, green: 0.60, blue: 0.11)
            case .cam: return .red
            default: return .black.opacity(0.65)
            }
        }
    }

    private static func tokens(_ name: String) -> [String] {
        name.uppercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" }).map(String.init)
    }

    /// nil = nothing in the name says it
    static func quality(_ name: String) -> Quality? {
        let t = Set(tokens(name))
        let u = name.uppercased()
        if !t.isDisjoint(with: ["CAM", "HDCAM", "CAMRIP", "HDTS", "TS", "TC", "HDTC", "TELESYNC", "PRE-DVD", "PREDVD", "PRE-DVDRIP"]) || u.contains("PRE-DVD") || u.contains("PREDVD") { return .cam }
        if !t.isDisjoint(with: ["4K", "UHD", "2160P", "4KUHD"]) { return .k4 }
        if !t.isDisjoint(with: ["FHD", "1080P", "1080"]) { return .fhd }
        if !t.isDisjoint(with: ["HD", "720P", "HDRIP", "WEB-DL", "WEBRIP", "BLURAY"]) { return .hd }
        if !t.isDisjoint(with: ["SD", "480P", "DVDRIP"]) { return .sd }
        return nil
    }

    static func year(_ name: String) -> Int? {
        // last 4-digit number 1950…2035 in the name: "Scene (2026)"
        var best: Int?
        for t in tokens(name) where t.count == 4 {
            if let y = Int(t), y >= 1950, y <= 2035 { best = y }
        }
        return best
    }

    private static let noise: Set<String> = ["4K", "UHD", "2160P", "FHD", "1080P", "1080", "HD", "720P", "SD", "480P",
        "CAM", "HDCAM", "CAMRIP", "HDTS", "TS", "TC", "HDTC", "TELESYNC", "PRE-DVD", "PREDVD", "PRE-DVDRIP", "HDRIP",
        "WEB-DL", "WEBRIP", "WEB", "DL", "BLURAY", "DVDRIP", "X264", "X265", "HEVC", "H264", "H265", "10BIT", "HDR", "4KUHD",
        "IN", "VOD", "NEW", "MULTI", "AUDIO", "ORG", "DUAL"]

    /// same key = same movie (quality words, prefixes like "IN:" and punctuation ignored; year and language kept)
    static func key(_ name: String) -> String {
        tokens(name).filter { !noise.contains($0) }.joined(separator: " ")
    }

    /// best first: 4K, FHD, HD, SD, unknown, CAM last
    static func sortVersions(_ v: [Item]) -> [Item] {
        func rank(_ it: Item) -> Int {
            guard let q = quality(it.name) else { return 1 }   // unknown between SD and CAM
            return q == .cam ? 0 : q.rawValue + 1
        }
        return v.sorted { rank($0) > rank($1) }
    }

    static func rating(_ it: Item) -> Double { Double(it.rating ?? "") ?? 0 }
}

/// Sort / filter of the movie & series grids – remembered (UserDefaults)
enum GridSort: String, CaseIterable, Identifiable {
    case server, added, year, rating, name
    var id: String { rawValue }
    var title: String {
        switch self {
        case .server: return "Default"
        case .added: return "Newest added"
        case .year: return "Year"
        case .rating: return "Rating"
        case .name: return "A–Z"
        }
    }
}

/// one poster in the grid = one movie (all its versions)
struct GridEntry: Identifiable {
    let item: Item          // best version
    let count: Int
    var id: String { item.id }
}

enum GridFilter {
    /// sort + filter + (movies) merge versions
    static func apply(_ items: [Item], kind: Kind, sort: GridSort, year: Int?, rated: Bool, hideCam: Bool, merge: Bool) -> [GridEntry] {
        var list = items
        if let y = year {
            list = list.filter { y == 0 ? (MovieMeta.year($0.name) ?? 0) < (Calendar.current.component(.year, from: Date()) - 2) : MovieMeta.year($0.name) == y }
        }
        if rated { list = list.filter { MovieMeta.rating($0) >= 7 } }
        if hideCam && kind == .movie { list = list.filter { MovieMeta.quality($0.name) != .cam } }
        switch sort {
        case .server: break
        case .added: list.sort { $0.added > $1.added }
        case .year: list.sort { (MovieMeta.year($0.name) ?? 0, $0.added) > (MovieMeta.year($1.name) ?? 0, $1.added) }
        case .rating: list.sort { MovieMeta.rating($0) > MovieMeta.rating($1) }
        case .name: list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        guard merge && kind == .movie else { return list.map { GridEntry(item: $0, count: 1) } }
        var order: [String] = []
        var groups: [String: [Item]] = [:]
        for it in list {
            let k = MovieMeta.key(it.name)
            if groups[k] == nil { order.append(k); groups[k] = [it] } else { groups[k]!.append(it) }
        }
        return order.map { k in
            let v = MovieMeta.sortVersions(groups[k]!)
            return GridEntry(item: v[0], count: v.count)
        }
    }
}

/// chips under the search field: Sort ▾ · years · ★ 7+ · Hide CAM
struct GridFilterBar: View {
    let kind: Kind
    @Binding var sort: GridSort
    @Binding var year: Int?
    @Binding var rated: Bool
    @Binding var hideCam: Bool
    var body: some View {
        let now = Calendar.current.component(.year, from: Date())
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Picker("Sort", selection: $sort) { ForEach(GridSort.allCases) { Text($0.title).tag($0) } }
                } label: { chip("Sort: \(sort.title) ▾", on: sort != .server) }
                ForEach([now, now - 1, now - 2], id: \.self) { y in
                    Button { year = year == y ? nil : y; Haptics.select("year") } label: { chip(String(y), on: year == y) }
                }
                Button { year = year == 0 ? nil : 0; Haptics.select("older") } label: { chip("Older", on: year == 0) }
                Button { rated.toggle(); Haptics.select("rating") } label: { chip("★ 7+", on: rated) }
                if kind == .movie {
                    Button { hideCam.toggle(); Haptics.select("cam") } label: { chip("Hide CAM", on: hideCam) }
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 8)
        }
        .buttonStyle(.plain)
    }
    private func chip(_ t: String, on: Bool) -> some View {
        Text(t).font(.footnote.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .foregroundStyle(on ? Color.white : Color.primary)
            .background(Capsule().fill(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.ultraThinMaterial)))
    }
}

/// small quality label on a poster
struct QualityBadge: View {
    let q: MovieMeta.Quality
    var body: some View {
        Text(q.label).font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(q.color))
    }
}

/// Movie page: every version of the same movie, best first; tap = play that one
struct VersionsSection: View {
    @EnvironmentObject var app: AppState
    let movie: Item
    var body: some View {
        let v = app.versions(of: movie)
        if v.count > 1 {
            Section("Choose quality") {
                ForEach(v) { it in
                    Button { app.play([it], index: 0) } label: {
                        HStack(spacing: 10) {
                            if let q = MovieMeta.quality(it.name) { QualityBadge(q: q) }
                            Text(it.name).font(.callout).lineLimit(2).foregroundStyle(.primary)
                            Spacer()
                            if it.id == movie.id { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            Image(systemName: "play.circle").foregroundStyle(.tint)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .glassRows()
            .onAppear { dlog("versions \(movie.id): \(v.map { $0.id })") }
        }
    }
}

/// 📺 AirPlay: VLC cannot send video to the TV, iPhone's own player can – for mp4 / m4v / mov files only.
enum AirPlayPlayer {
    static func canSend(_ it: Item) -> Bool {
        guard it.kind == .movie || it.kind == .episode else { return false }
        let ext = (it.ext ?? it.url.flatMap { URL(string: $0)?.pathExtension } ?? "").lowercased()
        return ["mp4", "m4v", "mov"].contains(ext)
    }

    @MainActor static func present(item: Item, url: URL, ua: String, start: Double, app: AppState) {
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": ua]])
        let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        if start > 1 { player.seek(to: CMTime(seconds: start, preferredTimescale: 1)) }
        let vc = AirPlayVC()
        vc.player = player
        vc.allowsPictureInPicturePlayback = true
        vc.onClose = { [weak player] in
            guard let p = player, let d = p.currentItem?.duration.seconds, d.isFinite else { return }
            let t = p.currentTime().seconds
            if t > 5 { app.setPosition(item, pos: t, dur: d) }
            p.pause()
            dlog("airplay closed at \(Int(t))")
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        var top = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
        while let p = top?.presentedViewController { top = p }
        top?.present(vc, animated: true) { player.play() }
        dlog("airplay player \(item.id) ext=\(item.ext ?? "?") start=\(Int(start))")
    }
}

final class AirPlayVC: AVPlayerViewController {
    var onClose: (() -> Void)?
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil { onClose?(); onClose = nil }
    }
}
