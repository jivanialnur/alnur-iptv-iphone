import SwiftUI

/// The Movie Database (optional, user's own free key): backdrop, story, cast photos, trailer and
/// "More like this" – only titles that are also on the user's own server are shown (like the Windows app).
enum TMDB {
    static var base: String { UserDefaults.standard.string(forKey: "uitest_tmdb_base") ?? "https://api.themoviedb.org/3" }
    static let img = "https://image.tmdb.org/t/p/"
    private static var cache: [String: Any] = [:]

    static func get(_ path: String, key: String) async throws -> [String: Any] {
        let ck = path + "|" + String(key.prefix(6))
        if let c = cache[ck] as? [String: Any] { return c }
        let bearer = key.count > 50          // v4 "read access token" vs v3 api key
        let sep = path.contains("?") ? "&" : "?"
        guard let url = URL(string: base + "/" + path + (bearer ? "" : sep + "api_key=" + Xtream.enc(key))) else { throw XtreamError.bad("bad TMDB link") }
        var r = URLRequest(url: url)
        r.timeoutInterval = 20
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if bearer { r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        let (d, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw XtreamError.bad(code == 401 ? "TMDB: check your key" : "TMDB: HTTP \(code)") }
        guard let j = try JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw XtreamError.bad("TMDB: bad answer") }
        cache[ck] = j
        return j
    }

    /// lower-case title without "IN:", brackets, years, punctuation – to match TMDB titles with the server's
    static func norm(_ s: String) -> String {
        var t = s.lowercased()
        for (p, w) in [(#"^[a-z0-9]{2,4}\s*[:|]\s*"#, ""), (#"\(.*?\)|\[.*?\]"#, ""), (#"\b(19|20)\d\d\b"#, ""), (#"[^a-z0-9]+"#, " ")] {
            t = t.replacingOccurrences(of: p, with: w, options: .regularExpression)
        }
        return t.trimmingCharacters(in: .whitespaces)
    }

    struct Person: Identifiable { let id: Int; let name: String; let role: String; let photo: String? }
    struct Info {
        var backdrop: String?
        var poster: String?
        var overview: String?
        var rating: Double?
        var year: String?
        var genres: [String] = []
        var cast: [Person] = []
        var trailer: URL?
        var similar: [Item] = []
    }

    /// Everything for one movie / series. `local` = server list of the same kind (for "More like this").
    static func load(_ item: Item, key: String, local: [Item]) async throws -> Info {
        let type = item.kind == .series ? "tv" : "movie"
        let g = OnlineSubs.guess(item)
        var q = "search/\(type)?query=" + Xtream.enc(g.title)
        if !g.year.isEmpty { q += (type == "movie" ? "&year=" : "&first_air_date_year=") + g.year }
        let s = try await get(q, key: key)
        guard let first = (s["results"] as? [[String: Any]])?.first, let id = int(first["id"]) else {
            dlog("tmdb: '\(g.title)' not found"); return Info()
        }
        async let det = get("\(type)/\(id)", key: key)
        async let cred = get("\(type)/\(id)/credits", key: key)
        async let vids = get("\(type)/\(id)/videos", key: key)
        async let rec = get("\(type)/\(id)/recommendations", key: key)
        async let sim = get("\(type)/\(id)/similar", key: key)
        let d = (try? await det) ?? first
        var info = Info()
        info.backdrop = str(d["backdrop_path"]).map { img + "w780" + $0 }
        info.poster = str(d["poster_path"]).map { img + "w342" + $0 }
        info.overview = str(d["overview"])
        info.rating = d["vote_average"] as? Double
        info.year = (str(d["release_date"]) ?? str(d["first_air_date"])).map { String($0.prefix(4)) }
        info.genres = (d["genres"] as? [[String: Any]] ?? []).compactMap { str($0["name"]) }
        info.cast = ((try? await cred)?["cast"] as? [[String: Any]] ?? []).prefix(15).compactMap { c in
            guard let pid = int(c["id"]), let n = str(c["name"]) else { return nil }
            return Person(id: pid, name: n, role: str(c["character"]) ?? "", photo: str(c["profile_path"]).map { img + "w185" + $0 })
        }
        let videos = (try? await vids)?["results"] as? [[String: Any]] ?? []
        if let v = videos.first(where: { str($0["site"]) == "YouTube" && str($0["type"]) == "Trailer" }) ?? videos.first(where: { str($0["site"]) == "YouTube" }),
           let k = str(v["key"]) { info.trailer = URL(string: "https://www.youtube.com/watch?v=" + k) }
        // "More like this": TMDB recommendations + similar that are also on the server
        var byTitle: [String: Item] = [:]
        for x in local { let k = norm(x.name); if !k.isEmpty && byTitle[k] == nil { byTitle[k] = x } }
        var seen: Set<String> = [item.id]
        for r in ((try? await rec)?["results"] as? [[String: Any]] ?? []) + ((try? await sim)?["results"] as? [[String: Any]] ?? []) {
            for t in [str(r["title"]), str(r["name"]), str(r["original_title"]), str(r["original_name"])].compactMap({ $0 }) {
                if let x = byTitle[norm(t)], !seen.contains(x.id) { seen.insert(x.id); info.similar.append(x); break }
            }
        }
        dlog("tmdb: '\(g.title)' id \(id), cast \(info.cast.count), trailer \(info.trailer != nil ? "yes" : "no"), more like this \(info.similar.count)")
        return info
    }
}

/// Detail page extras: wide picture, TMDB story / cast / trailer, "More like this".
struct TMDBExtras: View {
    @EnvironmentObject var app: AppState
    let item: Item
    let info: TMDB.Info?
    let error: String?

    /// called from the detail page's .task (a .task here would run once per section)
    @MainActor static func load(_ item: Item, app: AppState) async -> (TMDB.Info?, String?) {
        let key = app.settings.tmdbKey.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return (nil, nil) }
        let local = app.items(item.kind == .series ? .series : .movie, cat: nil)
        do { return (try await TMDB.load(item, key: key, local: local), nil) }
        catch { dlog("tmdb error \(error.localizedDescription)"); return (nil, error.localizedDescription) }
    }

    private var local: [Item] { app.items(item.kind == .series ? .series : .movie, cat: nil) }
    /// same category, best rated first (shown when TMDB has nothing / no key)
    private var sameCategory: [Item] {
        Array(local.filter { $0.cat == item.cat && $0.id != item.id }
            .sorted { (Double($0.rating ?? "") ?? 0, $0.added) > (Double($1.rating ?? "") ?? 0, $1.added) }.prefix(16))
    }

    var body: some View {
        Group {
            if let info {
                if let b = info.backdrop {
                    Section {
                        RemoteImage(url: b, placeholder: "photo", fill: true, maxPixel: 1200)
                            .frame(maxWidth: .infinity).frame(height: 180).clipped()
                            .listRowInsets(EdgeInsets())
                    }
                    .glassRows()
                }
                if let o = info.overview, !o.isEmpty {
                    Section("About (TMDB)") {
                        Text(o).font(.callout)
                        let chips = [info.year ?? "", info.genres.prefix(3).joined(separator: ", "), info.rating.map { String(format: "★ %.1f", $0) } ?? ""].filter { !$0.isEmpty }
                        if !chips.isEmpty { Text(chips.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary) }
                        if let t = info.trailer {
                            Button { UIApplication.shared.open(t) } label: { Label("Watch trailer (YouTube)", systemImage: "play.rectangle.fill") }
                        }
                    }
                    .glassRows()
                }
                if !info.cast.isEmpty {
                    Section("Cast") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 14) {
                                ForEach(info.cast) { p in
                                    VStack(spacing: 4) {
                                        RemoteImage(url: p.photo, placeholder: "person.fill", fill: true)
                                            .frame(width: 64, height: 64).background(Color.primary.opacity(0.08)).clipShape(Circle())
                                        Text(p.name).font(.caption.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center)
                                        Text(p.role).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    .frame(width: 80)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    .glassRows()
                }
            }
            let more = (info?.similar.isEmpty == false) ? Array(info!.similar.prefix(20)) : sameCategory
            if !more.isEmpty {
                Section((info?.similar.isEmpty == false) ? "More like this" : "More from this category") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(more) { x in
                                NavigationLink(value: x) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        RemoteImage(url: x.logo, placeholder: "film", fill: true)
                                            .frame(width: 96, height: 140).background(Color.primary.opacity(0.08))
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        Text(x.name).font(.caption).lineLimit(2).frame(width: 96, alignment: .leading)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                .glassRows()
            }
            if let error { Section { Text(error).font(.footnote).foregroundStyle(.secondary) }.glassRows() }
        }
    }
}

/// Settings → Online services (free keys)
struct KeysSection: View {
    @EnvironmentObject var app: AppState

    private func field(_ title: String, _ kp: WritableKeyPath<AppSettings, String>) -> some View {
        TextField(title, text: Binding(get: { app.settings[keyPath: kp] },
                                       set: { app.settings[keyPath: kp] = $0.trimmingCharacters(in: .whitespacesAndNewlines); app.saveSettings() }))
            .textInputAutocapitalization(.never).autocorrectionDisabled().font(.callout.monospaced())
    }

    var body: some View {
        Section {
            LabeledContent("SubDL key") { field("paste key", \.subdlKey) }
            LabeledContent("OpenSubtitles key") { field("paste key", \.osKey) }
            LabeledContent("TMDB key") { field("paste key", \.tmdbKey) }
            Picker("Subtitle language", selection: Binding(get: { app.settings.subLang }, set: { app.settings.subLang = $0; app.saveSettings() })) {
                ForEach(OnlineSubs.languages, id: \.0) { Text($0.1).tag($0.0) }
            }
        } header: { Text("Online services (free keys)") } footer: {
            Text("Subtitles: subdl.com or opensubtitles.com (free account → API key); then in the player: Subtitles → Search online. Movie info, cast, trailer and “More like this”: themoviedb.org (free account → Settings → API). Keys stay on this iPhone.")
        }
        .glassRows()
    }
}
