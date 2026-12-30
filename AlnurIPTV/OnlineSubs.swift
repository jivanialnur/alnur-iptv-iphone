import Foundation
import Compression
import SwiftUI

/// Online subtitles (like the Windows app): SubDL and OpenSubtitles.com, each with the user's own free key.
/// The chosen subtitle is saved as a file and added to VLC (player.addPlaybackSlave).
enum OnlineSubs {
    // test hooks can point these at the mock server
    static var subdlBase: String { UserDefaults.standard.string(forKey: "uitest_subdl_base") ?? "https://api.subdl.com/api/v1" }
    static var subdlDL: String { UserDefaults.standard.string(forKey: "uitest_subdl_dl") ?? "https://dl.subdl.com" }
    static var osBase: String { UserDefaults.standard.string(forKey: "uitest_os_base") ?? "https://api.opensubtitles.com/api/v1" }

    static let languages: [(String, String)] = [("en", "English"), ("hi", "Hindi"), ("gu", "Gujarati"), ("ar", "Arabic"),
                                                ("pt", "Portuguese"), ("es", "Spanish"), ("fr", "French"), ("ta", "Tamil"),
                                                ("te", "Telugu"), ("ur", "Urdu"), ("bn", "Bengali"), ("ml", "Malayalam")]

    struct Result: Identifiable, Hashable {
        let provider: String     // "SubDL" / "OpenSubtitles"
        let id: String           // SubDL: zip path, OpenSubtitles: file id
        let lang: String
        let name: String
        let downloads: Int
        let hi: Bool
    }

    struct Guess { var title: String; var year: String; var season: String; var episode: String }

    /// "IN: Movie Name (2023) [Hindi] 1080p" → title "Movie Name", year "2023"; episodes: series name + S/E
    static func guess(_ item: Item) -> Guess {
        let raw = item.kind == .episode ? (item.seriesName ?? item.name) : item.name
        var year = ""
        if let r = raw.range(of: #"\b(19[3-9]\d|20[0-4]\d)\b"#, options: .regularExpression) { year = String(raw[r]) }
        var t = raw
        let rules: [(String, String)] = [
            (#"^[A-Z]{2,4}\s*[:|]\s*"#, ""), (#"\[[^\]]*\]"#, ""), (#"\((?:19|20)\d\d\)"#, ""),
            (#"(?i)\((hindi|english|tamil|telugu|gujarati|punjabi|marathi|bengali|malayalam|kannada|dubbed|multi[^)]*|org[^)]*)\)"#, ""),
            (#"(?i)\b(4k|uhd|fhd|hd|1080p|720p|hevc|x264|x265|web[- ]?dl|webrip|bluray)\b"#, ""),
            (#"[|:,.-]+\s*$"#, ""), (#"\s+"#, " "),
        ]
        for (p, w) in rules { t = t.replacingOccurrences(of: p, with: w, options: .regularExpression) }
        t = t.trimmingCharacters(in: .whitespaces)
        var season = "", episode = ""
        if item.kind == .episode {
            if let s = item.season { season = String(Int(s) ?? 1) }
            let re = try? NSRegularExpression(pattern: #"S(\d{1,2})\s*[ ·.]?\s*E(\d{1,3})"#, options: .caseInsensitive)
            let ns = item.name as NSString
            if let m = re?.firstMatch(in: item.name, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges == 3 {
                season = String(Int(ns.substring(with: m.range(at: 1))) ?? 1)
                episode = String(Int(ns.substring(with: m.range(at: 2))) ?? 1)
            }
        }
        return Guess(title: t.isEmpty ? raw : t, year: year, season: season, episode: episode)
    }

    private static func get(_ url: URL, headers: [String: String] = [:], method: String = "GET", body: Data? = nil) async throws -> (Data, Int) {
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.timeoutInterval = 30
        r.httpBody = body
        r.setValue("AlnurIPTV", forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        let (d, resp) = try await URLSession.shared.data(for: r)
        return (d, (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private static func osHeaders(_ key: String) -> [String: String] {
        ["Api-Key": key, "Accept": "application/json", "Content-Type": "application/json", "User-Agent": "AlnurIPTV v1"]
    }

    static func search(_ g: Guess, lang: String, subdlKey: String, osKey: String) async -> (results: [Result], errors: [String]) {
        var results: [Result] = [], errors: [String] = []
        if !osKey.isEmpty {
            var c = URLComponents(string: osBase + "/subtitles")!
            var q = [URLQueryItem(name: "query", value: g.title), URLQueryItem(name: "languages", value: lang)]
            if !g.year.isEmpty { q.append(.init(name: "year", value: g.year)) }
            if !g.season.isEmpty { q += [.init(name: "season_number", value: g.season), .init(name: "episode_number", value: g.episode.isEmpty ? "1" : g.episode), .init(name: "type", value: "episode")] }
            else { q.append(.init(name: "type", value: "movie")) }
            c.queryItems = q
            do {
                let (d, code) = try await get(c.url!, headers: osHeaders(osKey))
                if code != 200 { errors.append("OpenSubtitles: HTTP \(code)" + (code == 401 || code == 403 ? " – check your key" : "")) }
                else if let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                    for row in j["data"] as? [[String: Any]] ?? [] {
                        let a = row["attributes"] as? [String: Any] ?? [:]
                        guard let f = (a["files"] as? [[String: Any]])?.first, let fid = int(f["file_id"]) else { continue }
                        results.append(Result(provider: "OpenSubtitles", id: String(fid), lang: str(a["language"]) ?? lang,
                                              name: str(a["release"]) ?? str(f["file_name"]) ?? g.title,
                                              downloads: int(a["download_count"]) ?? 0, hi: (a["hearing_impaired"] as? Bool) ?? false))
                    }
                } else { errors.append("OpenSubtitles: bad answer") }
            } catch { errors.append("OpenSubtitles: \(error.localizedDescription)") }
        }
        if !subdlKey.isEmpty {
            var c = URLComponents(string: subdlBase + "/subtitles")!
            var q = [URLQueryItem(name: "api_key", value: subdlKey), URLQueryItem(name: "film_name", value: g.title),
                     URLQueryItem(name: "languages", value: lang.uppercased()), URLQueryItem(name: "subs_per_page", value: "30")]
            if !g.year.isEmpty { q.append(.init(name: "year", value: g.year)) }
            if !g.season.isEmpty { q += [.init(name: "type", value: "tv"), .init(name: "season_number", value: g.season), .init(name: "episode_number", value: g.episode.isEmpty ? "1" : g.episode)] }
            else { q.append(.init(name: "type", value: "movie")) }
            c.queryItems = q
            do {
                let (d, code) = try await get(c.url!, headers: ["Accept": "application/json"])
                if code != 200 { errors.append("SubDL: HTTP \(code)") }
                else if let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                    if (j["status"] as? Bool) == false, let e = str(j["error"]) { errors.append("SubDL: \(e)") }
                    for s in j["subtitles"] as? [[String: Any]] ?? [] {
                        guard let u = str(s["url"]) else { continue }
                        results.append(Result(provider: "SubDL", id: u, lang: (str(s["lang"]) ?? str(s["language"]) ?? lang).lowercased(),
                                              name: str(s["release_name"]) ?? str(s["name"]) ?? g.title, downloads: 0, hi: (s["hi"] as? Bool) ?? false))
                    }
                } else { errors.append("SubDL: bad answer") }
            } catch { errors.append("SubDL: \(error.localizedDescription)") }
        }
        results.sort { $0.downloads > $1.downloads }
        dlog("subs search '\(g.title)' \(g.season.isEmpty ? "" : "S\(g.season)E\(g.episode) ")\(lang): \(results.count) results, errors \(errors)")
        return (results, errors)
    }

    /// Downloads the subtitle and saves it as a UTF-8 file. Returns the file.
    static func download(_ r: Result, osKey: String) async throws -> URL {
        var data: Data
        var name = "subtitle.srt"
        if r.provider == "OpenSubtitles" {
            let body = try JSONSerialization.data(withJSONObject: ["file_id": Int(r.id) ?? 0, "sub_format": "srt"])
            let (d, code) = try await get(URL(string: osBase + "/download")!, headers: osHeaders(osKey), method: "POST", body: body)
            guard code == 200 else { throw XtreamError.bad("OpenSubtitles: HTTP \(code)" + (code == 406 || code == 429 ? " – daily download limit reached" : "")) }
            guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let link = str(j["link"]), let u = URL(string: link) else {
                throw XtreamError.bad("OpenSubtitles: no download link")
            }
            let (f, c2) = try await get(u)
            guard c2 == 200 else { throw XtreamError.bad("Download failed (HTTP \(c2))") }
            data = f
        } else {
            let path = r.id.hasPrefix("/") ? r.id : "/" + r.id
            guard let u = URL(string: subdlDL + path) else { throw XtreamError.bad("Bad link") }
            let (f, code) = try await get(u)
            guard code == 200 else { throw XtreamError.bad("SubDL download failed (HTTP \(code))") }
            data = f
            if f.count > 4, f[0] == 0x50, f[1] == 0x4b, f[2] == 0x03, f[3] == 0x04 {
                let files = unzip(f)
                guard let pick = files.first(where: { $0.0.lowercased().hasSuffix(".srt") })
                        ?? files.first(where: { $0.0.lowercased().hasSuffix(".vtt") })
                        ?? files.first(where: { $0.0.lowercased().hasSuffix(".ass") || $0.0.lowercased().hasSuffix(".ssa") }) else {
                    throw XtreamError.bad("No subtitle file inside the download")
                }
                name = (pick.0 as NSString).lastPathComponent
                data = pick.1
            }
        }
        let text = decode(data)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("subs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = (name as NSString).pathExtension.isEmpty ? "srt" : (name as NSString).pathExtension
        let out = dir.appendingPathComponent(String(UUID().uuidString.prefix(8)) + "." + ext)
        try Data(text.utf8).write(to: out)
        dlog("subs downloaded \(r.provider) \(name) \(text.count) chars")
        return out
    }

    /// UTF-16 (BOM), UTF-8, else old Windows-1252
    static func decode(_ d: Data) -> String {
        if d.count >= 2, d[0] == 0xff, d[1] == 0xfe { return String(data: d.dropFirst(2), encoding: .utf16LittleEndian) ?? "" }
        if let s = String(data: d, encoding: .utf8) { return s.hasPrefix("\u{feff}") ? String(s.dropFirst()) : s }
        return String(data: d, encoding: .windowsCP1252) ?? String(decoding: d, as: UTF8.self)
    }

    /// Minimal ZIP reader (stored + deflate), enough for subtitle zips.
    static func unzip(_ d: Data) -> [(String, Data)] {
        let b = [UInt8](d)
        func u16(_ i: Int) -> Int { i + 1 < b.count ? Int(b[i]) | Int(b[i + 1]) << 8 : 0 }
        func u32(_ i: Int) -> Int { i + 3 < b.count ? Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24 : 0 }
        var eocd = -1
        var i = b.count - 22
        while i >= max(0, b.count - 70000) { if u32(i) == 0x06054b50 { eocd = i; break }; i -= 1 }
        guard eocd >= 0 else { return [] }
        let n = u16(eocd + 10)
        var p = u32(eocd + 16)
        var out: [(String, Data)] = []
        for _ in 0..<n {
            guard p + 46 <= b.count, u32(p) == 0x02014b50 else { break }
            let method = u16(p + 10), csize = u32(p + 20), usize = u32(p + 24)
            let nlen = u16(p + 28), elen = u16(p + 30), clen = u16(p + 32), lho = u32(p + 42)
            let name = String(decoding: b[(p + 46)..<min(b.count, p + 46 + nlen)], as: UTF8.self)
            let start = lho + 30 + u16(lho + 26) + u16(lho + 28)
            if start + csize <= b.count {
                let raw = Data(b[start..<(start + csize)])
                if method == 0 { out.append((name, raw)) }
                else if method == 8, let inflated = inflate(raw, size: usize) { out.append((name, inflated)) }
            }
            p += 46 + nlen + elen + clen
        }
        return out
    }

    /// raw DEFLATE (Apple's COMPRESSION_ZLIB is raw deflate without header)
    private static func inflate(_ src: Data, size: Int) -> Data? {
        let cap = max(size, src.count * 8, 1024)
        var dst = Data(count: cap)
        let n = dst.withUnsafeMutableBytes { dp in
            src.withUnsafeBytes { sp in
                compression_decode_buffer(dp.bindMemory(to: UInt8.self).baseAddress!, cap,
                                          sp.bindMemory(to: UInt8.self).baseAddress!, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        return n > 0 ? dst.prefix(n) : nil
    }
}

/// Player → Subtitles → Search online…
struct SubSearchSheet: View {
    @ObservedObject var pc: PlayerController
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var lang = "en"
    @State private var results: [OnlineSubs.Result] = []
    @State private var errors: [String] = []
    @State private var busy = false
    @State private var loadingId: String?
    @State private var searched = false

    private var keys: (String, String) { (pc.app.settings.subdlKey, pc.app.settings.osKey) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Title", text: $query).autocorrectionDisabled().submitLabel(.search).onSubmit { Task { await search() } }
                    Picker("Language", selection: $lang) {
                        ForEach(OnlineSubs.languages, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    Button { Task { await search() } } label: {
                        HStack { Spacer(); if busy { ProgressView() } else { Label("Search", systemImage: "magnifyingglass").bold() }; Spacer() }
                    }
                    .disabled(busy || query.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if keys.0.isEmpty && keys.1.isEmpty {
                    Section { Text("Add your free SubDL or OpenSubtitles key in Settings → Online services first.").foregroundStyle(.orange) }
                }
                ForEach(errors, id: \.self) { e in Text(e).font(.subheadline).foregroundStyle(.red) }
                if searched && results.isEmpty && errors.isEmpty && !busy {
                    Text("No subtitles found. Try a shorter title.").foregroundStyle(.secondary)
                }
                if !results.isEmpty {
                    Section("Results (\(results.count))") {
                        ForEach(results) { r in
                            Button { Task { await pick(r) } } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(r.name).lineLimit(2)
                                        Text("\(r.provider) · \(r.lang)\(r.hi ? " · HI" : "")\(r.downloads > 0 ? " · \(r.downloads)↓" : "")")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if loadingId == r.id { ProgressView() } else { Image(systemName: "arrow.down.circle").foregroundStyle(.tint) }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(loadingId != nil)
                        }
                    }
                }
            }
            .navigationTitle("Subtitles online")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Close") { dismiss() } }
            .onAppear {
                if query.isEmpty {
                    let g = OnlineSubs.guess(pc.current)
                    query = g.title
                    lang = pc.app.settings.subLang
                }
            }
        }
    }

    private func search() async {
        busy = true; errors = []; results = []
        var g = OnlineSubs.guess(pc.current)
        g.title = query.trimmingCharacters(in: .whitespaces)
        let r = await OnlineSubs.search(g, lang: lang, subdlKey: keys.0, osKey: keys.1)
        results = r.results; errors = r.errors; busy = false; searched = true
        if lang != pc.app.settings.subLang { pc.app.settings.subLang = lang; pc.app.saveSettings() }
    }

    private func pick(_ r: OnlineSubs.Result) async {
        loadingId = r.id
        do {
            let file = try await OnlineSubs.download(r, osKey: keys.1)
            pc.addSubtitleFile(file, name: r.name)
            dismiss()
        } catch {
            errors = [error.localizedDescription]
        }
        loadingId = nil
    }
}
