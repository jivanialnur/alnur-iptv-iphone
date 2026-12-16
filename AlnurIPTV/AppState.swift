import Foundation
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    @Published var account: Account?
    @Published var info = AccountInfo()
    @Published var lists: [Kind: ListData] = [:] { didSet { recount() } }
    @Published var catCounts: [Kind: [String: Int]] = [:]
    @Published var loading: Set<Kind> = []
    @Published var errors: [Kind: String] = [:]
    @Published var favs: [Item] = []
    @Published var playCount: [String: Int] = [:]
    @Published var played: [String: Item] = [:]
    @Published var positions: [String: Double] = [:]
    @Published var durations: [String: Double] = [:]
    @Published var cont: [Item] = []
    @Published var recent: [Item] = []
    @Published var settings = AppSettings()
    @Published var player: PlayRequest?
    @Published var offline = false
    @Published var toast: String?

    private let ud = UserDefaults.standard
    static let listMaxAge: TimeInterval = 12 * 3600

    init() {
        if UITest.reset, let b = Bundle.main.bundleIdentifier {
            ud.removePersistentDomain(forName: b)
            try? FileManager.default.removeItem(at: listDir)
        }
        account = load("account")
        info = load("info") ?? AccountInfo()
        settings = load("settings") ?? AppSettings()
        accounts = load("accounts") ?? (account.map { [$0] } ?? [])
        migrateLegacyProfile()
        migrateListFiles()
        loadProfile()
    }

    // MARK: users (several accounts; favourites / history are kept per user)
    @Published var accounts: [Account] = []
    private var pk: String { account.map { $0.key + "|" } ?? "" }
    private static let profileKeys = ["favs", "playCount", "played", "positions", "durations", "cont", "recent", "lockedCats"]

    /// data saved before users existed belongs to the first user
    private func migrateLegacyProfile() {
        guard account != nil else { return }
        for k in Self.profileKeys where ud.data(forKey: k) != nil && ud.data(forKey: pk + k) == nil {
            ud.set(ud.data(forKey: k), forKey: pk + k)
            ud.removeObject(forKey: k)
        }
    }

    private func loadProfile() {
        favs = load(pk + "favs") ?? []
        playCount = load(pk + "playCount") ?? [:]
        played = load(pk + "played") ?? [:]
        positions = load(pk + "positions") ?? [:]
        durations = load(pk + "durations") ?? [:]
        cont = load(pk + "cont") ?? []
        recent = load(pk + "recent") ?? []
        lockedCats = Set(load(pk + "lockedCats") as [String]? ?? [])
        myCats = load(pk + "myCats") ?? [:]
        later = load(pk + "later") ?? []
        unlocked = []
    }

    private func psave<T: Encodable>(_ key: String, _ v: T) { save(pk + key, v) }

    private func rememberAccount(_ acc: Account) {
        if let i = accounts.firstIndex(where: { $0.key == acc.key }) { accounts[i] = acc } else { accounts.append(acc) }
        save("accounts", accounts)
    }

    /// Switch to another saved user.
    func switchTo(_ acc: Account) {
        guard acc.key != account?.key else { return }
        if player != nil { closePlayer() }
        dlog("switch user → \(acc.key)")
        account = acc
        save("account", acc)
        accountChecked = false
        info = AccountInfo()
        clearLists()
        loadProfile()
        show("👤 \(acc.title)")
        Task { await refreshAccount(); await ensure(.live) }
    }

    func removeAccount(_ acc: Account) {
        accounts.removeAll { $0.key == acc.key }
        save("accounts", accounts)
        for k in Self.profileKeys { ud.removeObject(forKey: acc.key + "|" + k) }
        deleteListFiles(acc)
        if acc.key == account?.key {
            if let other = accounts.first { switchTo(other) } else { logout() }
        }
    }

    // MARK: storage
    private func load<T: Decodable>(_ key: String) -> T? {
        guard let d = ud.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }
    private func save<T: Encodable>(_ key: String, _ v: T) {
        if let d = try? JSONEncoder().encode(v) { ud.set(d, forKey: key) }
    }
    private var listDir: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("lists", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    /// cached lists are kept per user (switching users no longer re-downloads 15k channels / 66k movies)
    private func listFile(_ k: Kind, for acc: Account? = nil) -> URL {
        let key = (acc ?? account)?.key ?? "none"
        return listDir.appendingPathComponent("\(M3U.stableHash(key))-\(k.rawValue).json")
    }
    private func deleteListFiles(_ acc: Account) {
        for k in [Kind.live, .movie, .series] { try? FileManager.default.removeItem(at: listFile(k, for: acc)) }
    }
    /// lists cached before 1.7.2 (one file per kind) belong to the current user
    private func migrateListFiles() {
        guard let acc = account else { return }
        for k in [Kind.live, .movie, .series] {
            let old = listDir.appendingPathComponent("\(k.rawValue).json"), new = listFile(k, for: acc)
            if FileManager.default.fileExists(atPath: old.path) && !FileManager.default.fileExists(atPath: new.path) {
                try? FileManager.default.moveItem(at: old, to: new)
            } else { try? FileManager.default.removeItem(at: old) }
        }
    }

    var apiUA: String { account?.apiUA ?? API_UAS[0] }
    var streamUA: String { account?.streamUA ?? STREAM_UAS[0] }

    /// Download a movie / episode (stops the player first: the server allows only one connection).
    func download(_ it: Item) {
        guard let acc = account else { return }
        if player != nil { closePlayer() }
        let ua = streamUA
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.show(Downloads.shared.start(it, acc: acc, ua: ua))
        }
    }

    func show(_ msg: String) {
        toast = msg
        Task { try? await Task.sleep(nanoseconds: 3_000_000_000); if toast == msg { toast = nil } }
    }

    // MARK: login
    /// Login with an M3U link: Xtream get.php links become a normal Xtream login, others are read as a playlist.
    func loginM3U(_ link: String, name: String? = nil) async throws {
        let link = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if let x = M3U.xtreamParts(link) {
            do {
                dlog("m3u link is an Xtream account → Xtream login")
                try await login(url: x.base, user: x.user, pass: x.pass, name: name)
                return
            } catch XtreamError.auth { throw XtreamError.auth }
            catch { dlog("Xtream login from M3U link failed (\(error.localizedDescription)) – reading it as a playlist") }
        }
        let text = try await M3U.download(link)
        let lists = await Task.detached(priority: .userInitiated) { M3U.parse(text) }.value
        let nLive = lists[.live]?.items.count ?? 0, nMovie = lists[.movie]?.items.count ?? 0
        guard nLive + nMovie > 0 else { throw XtreamError.bad("The playlist has no channels") }
        dlog("m3u playlist: \(nLive) channels, \(nMovie) movies")
        let host = URL(string: link)?.host ?? "playlist"
        var acc = Account(url: link, username: "m3u-" + M3U.stableHash(link), password: "")
        acc.m3u = link
        acc.name = (name?.trimmingCharacters(in: .whitespaces)).flatMap { $0.isEmpty ? nil : $0 } ?? host
        let changed = account?.key != acc.key
        if changed { if player != nil { closePlayer() }; clearLists() }
        account = acc
        rememberAccount(acc)
        if changed { accountChecked = true; loadProfile() }
        storeM3U(lists)
        info = AccountInfo(status: "M3U playlist")
        offline = false
        save("account", acc); save("info", info)
    }

    private func storeM3U(_ l: [Kind: ListData]) {
        for (k, d) in l {
            lists[k] = d
            let file = listFile(k)
            Task.detached(priority: .background) { if let data = try? JSONEncoder().encode(d) { try? data.write(to: file, options: .atomic) } }
        }
    }

    func login(url: String, user: String, pass: String, name: String? = nil) async throws {
        var acc = Account(url: Xtream.normBase(url), username: user.trimmingCharacters(in: .whitespaces), password: pass)
        acc.name = name?.trimmingCharacters(in: .whitespaces)
        let r = try await Xtream.login(acc)
        acc.apiUA = r.ua
        dlog("login ok, api UA = \(r.ua)")
        let changed = account?.key != acc.key
        if changed { if player != nil { closePlayer() }; clearLists() }
        account = acc
        rememberAccount(acc)
        if changed { accountChecked = true; loadProfile() }
        dlog("accounts: \(accounts.count)")
        info = Xtream.accountInfo(r.info)
        offline = false
        save("account", acc); save("info", info)
        fixFormat()
    }

    /// At app start: lists are shown from disk at once; account is checked quietly.
    private var accountChecked = false
    /// Once per app start (the tab screen re-appears every time the player closes).
    func refreshAccount() async {
        guard !accountChecked, var acc = account else { return }
        accountChecked = true
        if acc.m3u != nil { offline = false; return }      // playlist: nothing to check
        do {
            let r = try await Xtream.login(acc)
            if acc.apiUA != r.ua { acc.apiUA = r.ua; account = acc; save("account", acc); rememberAccount(acc) }
            info = Xtream.accountInfo(r.info); save("info", info)
            offline = false
            fixFormat()
        } catch XtreamError.auth {
            show("Account login failed – check Settings")
        } catch {
            offline = true
        }
    }

    private func fixFormat() {
        if !info.formats.isEmpty && !info.formats.contains(settings.liveFormat) {
            settings.liveFormat = info.formats.contains("ts") ? "ts" : info.formats[0]
            saveSettings()
        }
    }

    func logout() {
        accountChecked = false
        if let a = account {
            accounts.removeAll { $0.key == a.key }; save("accounts", accounts)
            // this user's favourites / history / cached lists go with them
            for k in Self.profileKeys { ud.removeObject(forKey: a.key + "|" + k) }
            deleteListFiles(a)
        }
        if let other = accounts.first { account = nil; switchTo(other); return }
        account = nil
        ud.removeObject(forKey: "account")
        clearLists()
    }

    /// forget the lists in memory (the next user's own cached lists are loaded from disk)
    private func clearLists() {
        lists = [:]
        errors = [:]
    }

    func saveSettings() { save("settings", settings) }

    func setStreamUA(_ ua: String) {
        guard var a = account, a.streamUA != ua else { return }
        a.streamUA = ua; account = a; save("account", a); rememberAccount(a)
    }

    // MARK: lists
    func ensure(_ kind: Kind, force: Bool = false) async {
        guard let acc = account else { return }
        if !force, lists[kind] != nil { return }
        if !force, lists[kind] == nil {
            let file = listFile(kind, for: acc)
            let cached: ListData? = await Task.detached(priority: .userInitiated) { () -> ListData? in
                guard let d = try? Data(contentsOf: file) else { return nil }
                return try? JSONDecoder().decode(ListData.self, from: d)
            }.value
            if let cached, !cached.items.isEmpty {
                lists[kind] = cached
                if Date().timeIntervalSince(cached.at) > Self.listMaxAge { Task { await self.fetch(kind, acc: acc, quiet: true) } }
                return
            }
        }
        await fetch(kind, acc: acc, quiet: false)
    }

    private func fetch(_ kind: Kind, acc: Account, quiet: Bool) async {
        if loading.contains(kind) { return }
        loading.insert(kind); errors[kind] = nil
        defer { loading.remove(kind) }
        if let link = acc.m3u {
            // playlist: one download fills channels and movies
            do {
                let text = try await M3U.download(link)
                let l = await Task.detached(priority: .userInitiated) { M3U.parse(text) }.value
                guard account?.key == acc.key else { return }
                storeM3U(l)
                dlog("list \(kind.rawValue) (m3u): \(l[kind]?.items.count ?? 0) items")
            } catch {
                dlog("m3u reload failed: \(error.localizedDescription)")
                if !quiet || lists[kind] == nil { errors[kind] = error.localizedDescription }
            }
            return
        }
        do {
            let d = try await Xtream.fetchList(kind, acc: acc, ua: acc.apiUA ?? API_UAS[0])
            dlog("list \(kind.rawValue): \(d.items.count) items, \(d.cats.count) cats")
            // the user may have switched meanwhile: only keep lists of the user they were loaded for
            guard account?.key == acc.key else { return }
            let old = lists[kind]?.items.count ?? 0
            lists[kind] = d
            let file = listFile(kind)
            Task.detached(priority: .background) { if let data = try? JSONEncoder().encode(d) { try? data.write(to: file, options: .atomic) } }
            if quiet, old > 0, d.items.count > old { show("🆕 \(d.items.count - old) new \(kind.title.lowercased())") }
        } catch {
            dlog("list \(kind.rawValue) failed: \(error.localizedDescription)")
            if !quiet || lists[kind] == nil { errors[kind] = error.localizedDescription }
        }
    }

    private var countedAt: [Kind: Date] = [:]
    private func recount() {
        for (k, l) in lists where countedAt[k] != l.at {
            var c: [String: Int] = [:]
            for it in l.items { c[it.cat, default: 0] += 1 }
            countedAt[k] = l.at
            catCounts[k] = c
        }
    }

    func items(_ kind: Kind, cat: String?) -> [Item] {
        guard let l = lists[kind] else { return [] }
        guard let cat else {
            // "All": leave out locked categories
            let locked = lockedCatIDs(kind)
            return locked.isEmpty ? l.items : l.items.filter { !locked.contains($0.cat) }
        }
        return l.items.filter { $0.cat == cat }
    }

    /// newest items of a kind (Home rows). Cached: sorting 66k movies on every redraw would make Home slow.
    private var newestCache: [Kind: (key: String, items: [Item])] = [:]
    func newest(_ k: Kind, _ n: Int = 15) -> [Item] {
        guard let l = lists[k] else { return [] }
        let key = "\(l.at.timeIntervalSince1970)|\(l.items.count)|\(lockedCatIDs(k).sorted())|\(n)"
        if let c = newestCache[k], c.key == key { return c.items }
        let locked = lockedCatIDs(k)
        var best: [Item] = []
        best.reserveCapacity(n + 1)
        // one pass, keep the n newest (no full sort)
        for it in l.items where locked.isEmpty || !locked.contains(it.cat) {
            if best.count < n || it.added > best[best.count - 1].added {
                let i = best.firstIndex { it.added > $0.added } ?? best.count
                best.insert(it, at: i)
                if best.count > n { best.removeLast() }
            }
        }
        newestCache[k] = (key, best)
        return best
    }

    func count(_ kind: Kind, cat: String) -> Int { lists[kind]?.items.reduce(0) { $0 + ($1.cat == cat ? 1 : 0) } ?? 0 }

    // MARK: favourites / history
    func isFav(_ it: Item) -> Bool { favs.contains { $0.id == it.id } }
    func toggleFav(_ it: Item) {
        if let i = favs.firstIndex(where: { $0.id == it.id }) { favs.remove(at: i); show("Removed from Favourites") }
        else { favs.insert(it, at: 0); show("Added to Favourites ★") }
        Haptics.tap(.medium, "favourite")
        psave("favs", favs)
    }

    /// Library → Edit: drag favourites into your own order (within one kind: channels / movies / series)
    func moveFav(kind: Kind, from: IndexSet, to: Int) {
        var same = favs.filter { $0.kind == kind }
        same.move(fromOffsets: from, toOffset: to)
        // put them back into the same slots the kind had in the full list
        var it = same.makeIterator()
        favs = favs.map { $0.kind == kind ? (it.next() ?? $0) : $0 }
        psave("favs", favs)
        dlog("favourites order \(kind.rawValue): \(same.map { $0.sid })")
    }

    // MARK: parental PIN lock (like the Windows app): chosen categories + adult ones need the PIN
    /// "Watch later" list (movies / series), per user
    @Published var later: [Item] = []
    func isLater(_ it: Item) -> Bool { later.contains { $0.id == it.id } }
    func toggleLater(_ it: Item) {
        if let i = later.firstIndex(where: { $0.id == it.id }) { later.remove(at: i); show("Removed from Watch later") }
        else { later.insert(it, at: 0); show("Added to Watch later") }
        psave("later", later)
        Haptics.tap(.medium, "watch later")
        dlog("watch later: \(later.map(\.id))")
    }
    func removeLater(_ it: Item) { later.removeAll { $0.id == it.id }; psave("later", later) }

    /// same movie in several versions (4K / FHD / CAM …) – index by MovieMeta.key, built once per list
    private var versionIndex: [String: [Item]] = [:]
    private var versionIndexCount = -1
    func versions(of it: Item) -> [Item] {
        guard it.kind == .movie, let items = lists[.movie]?.items else { return [it] }
        if versionIndexCount != items.count {
            versionIndex = Dictionary(grouping: items, by: { MovieMeta.key($0.name) })
            versionIndexCount = items.count
        }
        let v = versionIndex[MovieMeta.key(it.name)] ?? [it]
        return MovieMeta.sortVersions(v.filter { !isLocked(.movie, cat: $0.cat) })
    }

    /// "My categories" per kind (category ids in the user's order); empty = show all (old look)
    @Published var myCats: [String: [String]] = [:]
    func myCatIDs(_ k: Kind) -> [String] { myCats[k.rawValue] ?? [] }
    func setMyCats(_ k: Kind, _ ids: [String]) {
        myCats[k.rawValue] = ids.isEmpty ? nil : ids
        psave("myCats", myCats)
        dlog("my categories \(k.rawValue): \(ids)")
    }
    /// history row under "All": Live = recently watched channels, Movies / Series = continue watching
    func history(_ k: Kind) -> [Item] {
        switch k {
        case .live: return recent.filter { $0.kind == .live }
        case .movie: return cont.filter { $0.kind == .movie }
        default: return cont.filter { $0.kind == .episode || $0.kind == .series }
        }
    }
    func removeHistory(_ k: Kind, _ it: Item) { if k == .live { removeRecent(it) } else { removeCont(it) } }
    func clearHistory(_ k: Kind) {
        if k == .live { clearRecent(.live); return }
        let ids = Set(history(k).map(\.id))
        cont.removeAll { ids.contains($0.id) }
        for id in ids { positions[id] = nil }
        psave("cont", cont); psave("positions", positions)
        dlog("continue watching \(k.rawValue) cleared (\(ids.count))")
        Haptics.success("clear")
    }
    @Published var lockedCats: Set<String> = []      // "live:12", per user
    @Published var unlocked: Set<String> = []        // opened with the PIN since the app started
    private static let adultRE = try! NSRegularExpression(pattern: "adult|xxx|18\\+|porn|for adults", options: .caseInsensitive)

    static func catKey(_ k: Kind, _ id: String) -> String { "\(k == .episode ? Kind.series.rawValue : k.rawValue):\(id)" }
    static func isAdult(_ name: String) -> Bool {
        adultRE.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    }
    var hasPin: Bool { !(settings.pin ?? "").isEmpty }

    /// locked = needs the PIN to open (nothing is locked while no PIN is set)
    func isLocked(_ k: Kind, cat id: String) -> Bool {
        guard hasPin else { return false }
        let key = Self.catKey(k, id)
        if unlocked.contains(key) { return false }
        if lockedCats.contains(key) { return true }
        if settings.lockAdult, let c = lists[k == .episode ? .series : k]?.cats.first(where: { $0.id == id }), Self.isAdult(c.name) { return true }
        return false
    }
    func isLockedManually(_ k: Kind, cat id: String) -> Bool { lockedCats.contains(Self.catKey(k, id)) }

    /// ids of the categories of this kind that are locked right now (their items stay out of "All" and search)
    func lockedCatIDs(_ k: Kind) -> Set<String> {
        guard hasPin, let cats = lists[k]?.cats else { return [] }
        return Set(cats.filter { isLocked(k, cat: $0.id) }.map { $0.id })
    }

    func checkPin(_ p: String) -> Bool {
        let ok = hasPin && p == settings.pin
        if ok { Haptics.success("pin ok") } else { Haptics.error("pin wrong") }
        return ok
    }

    @discardableResult
    func unlock(_ k: Kind, cat id: String, pin: String) -> Bool {
        guard checkPin(pin) else { dlog("PIN wrong for \(Self.catKey(k, id))"); return false }
        unlocked.insert(Self.catKey(k, id))
        dlog("unlocked \(Self.catKey(k, id))")
        return true
    }

    func setLock(_ k: Kind, cat id: String, _ on: Bool) {
        let key = Self.catKey(k, id)
        if on { lockedCats.insert(key); unlocked.remove(key) } else { lockedCats.remove(key); unlocked.insert(key) }
        psave("lockedCats", Array(lockedCats))
        dlog("lock \(key) = \(on)")
    }

    func setPin(_ p: String?) {
        settings.pin = p
        saveSettings()
        unlocked = []
        if p == nil { lockedCats = []; psave("lockedCats", [String]()) }
        dlog("PIN \(p == nil ? "removed" : "set")")
    }

    private func isLocalFile(_ it: Item) -> Bool { it.url?.hasPrefix("file:") == true }

    func recordPlay(_ it: Item) {
        guard !isLocalFile(it) else { return }      // recordings are not history
        playCount[it.id, default: 0] += 1
        played[it.id] = it
        recent.removeAll { $0.id == it.id }
        recent.insert(it, at: 0)
        if recent.count > 60 { recent.removeLast(recent.count - 60) }
        psave("playCount", playCount); psave("played", played); psave("recent", recent)
    }

    func mostWatched(_ kind: Kind, limit: Int = 10) -> [Item] {
        played.values.filter { $0.kind == kind }
            .sorted { (playCount[$0.id] ?? 0) > (playCount[$1.id] ?? 0) }
            .prefix(limit).map { $0 }
    }

    func setPosition(_ it: Item, pos: Double, dur: Double) {
        guard it.kind == .movie || it.kind == .episode, dur > 0, !isLocalFile(it) else { return }
        durations[it.id] = dur
        if pos / dur > 0.95 || dur - pos < 60 {
            positions[it.id] = nil
            cont.removeAll { $0.id == it.id }
        } else if pos > 30 {
            positions[it.id] = pos
            cont.removeAll { $0.id == it.id }
            cont.insert(it, at: 0)
            if cont.count > 40 { cont.removeLast(cont.count - 40) }
        }
        psave("positions", positions); psave("durations", durations); psave("cont", cont)
    }

    func progress(_ it: Item) -> Double? {
        guard let p = positions[it.id], let d = durations[it.id], d > 0 else { return nil }
        return p / d
    }

    func removeCont(_ it: Item) {
        cont.removeAll { $0.id == it.id }; positions[it.id] = nil
        psave("cont", cont); psave("positions", positions)
        Haptics.tap(.medium, "remove")
    }
    /// Home → "Clear" on Continue watching (positions forgotten too)
    func clearCont() {
        for it in cont { positions[it.id] = nil }
        cont = []
        psave("cont", cont); psave("positions", positions)
        dlog("home: continue watching cleared")
        Haptics.success("clear")
    }
    /// Home → remove one item from "Last watched" (and Most watched)
    func removeRecent(_ it: Item) {
        recent.removeAll { $0.id == it.id }; playCount[it.id] = nil; played[it.id] = nil
        psave("recent", recent); psave("playCount", playCount); psave("played", played)
        Haptics.tap(.medium, "remove")
    }
    /// Home → "Clear" on Last watched channels (only live channels)
    func clearRecent(_ kind: Kind) {
        let ids = Set(recent.filter { $0.kind == kind }.map(\.id))
        recent.removeAll { ids.contains($0.id) }
        for id in ids { playCount[id] = nil; played[id] = nil }
        psave("recent", recent); psave("playCount", playCount); psave("played", played)
        dlog("home: last watched \(kind) cleared (\(ids.count))")
        Haptics.success("clear")
    }
    func clearHistory() {
        cont = []; recent = []; positions = [:]; playCount = [:]; played = [:]
        psave("cont", cont); psave("recent", recent); psave("positions", positions); psave("playCount", playCount); psave("played", played)
    }

    // MARK: play
    // The tab screens are paused by iOS while the full-screen player covers them,
    // so the player is opened / closed here directly (not via a SwiftUI onChange).
    /// downloads paused because the player needs the single server connection
    private var pausedForPlayer: [String] = []

    func play(_ queue: [Item], index: Int) {
        guard queue.indices.contains(index) else { return }
        if Downloads.shared.localURL(for: queue[index]) == nil {
            let ids = Downloads.shared.pauseAllRunning()
            if !ids.isEmpty {
                pausedForPlayer += ids
                show("⏸ Download paused (server allows 1 connection) – it continues when you close the player")
            }
        }
        let req = PlayRequest(queue: queue, index: index)
        player = req
        PlayerHost.present(AnyView(PlayerScreen(app: self, request: req).environmentObject(self)))
    }

    func closePlayer() {
        player = nil
        PlayerHost.dismissIfShown()
        let ids = pausedForPlayer
        pausedForPlayer = []
        if !ids.isEmpty {
            // give the player's connection a moment to close first
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { Downloads.shared.resume(ids: ids) }
        }
    }
}
