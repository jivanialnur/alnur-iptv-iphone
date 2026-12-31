import SwiftUI

struct CatRoute: Hashable {
    var kind: Kind
    var cat: String?
    var name: String
    var allCats = false      // "All": segmented Categories | Channels
}
/// Recently watched (live) / Continue watching (movies, series)
struct HistRoute: Hashable { var kind: Kind }
extension Kind {
    var histTitle: String { self == .live ? "Recently watched" : "Continue watching" }
}

/// Live / Movies / Series home: big title, search, then straight the category list.
/// Search shows matching categories AND matching channels / movies / series.
struct BrowseView: View {
    @EnvironmentObject var app: AppState
    let kind: Kind
    @State private var query = ""
    @State private var results: [Item] = []
    @State private var catResults: [Category] = []
    @State private var path = NavigationPath()
    @State private var pinTask: PinTask?
    @State private var editCats = false

    @Namespace private var zoomNS
    var body: some View {
        NavigationStack(path: $path) {
            List {
                if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    searchSections
                } else {
                    categorySection
                }
            }
            .listStyle(.insetGrouped)
            .glassList()
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle(kind.title)
            .safeAreaInset(edge: .top, spacing: 0) {
                GlassSearchField(prompt: "Search category / \(kind.title.lowercased())", text: $query)
            }
            .refreshable { await app.ensure(kind, force: true); Haptics.success("refresh") }
            .navigationDestination(for: CatRoute.self) { r in CategoryView(route: r) }
            .navigationDestination(for: HistRoute.self) { r in HistoryView(kind: r.kind) }
            .toolbar {
                if app.lists[kind] != nil {
                    Button("Edit") { editCats = true }.accessibilityLabel("Edit my categories")
                }
            }
            .sheet(isPresented: $editCats) { MyCatsSheet(kind: kind).environmentObject(app) }
            .navigationDestination(for: Item.self) { it in DetailView(item: it).zoomDestination(it.id, zoomNS) }
            .environment(\.zoomNS, zoomNS)
            .overlay { stateOverlay.animation(.easeInOut(duration: 0.2), value: app.lists[kind] == nil) }
            .sheet(item: $pinTask) { t in PinTaskSheet(task: t) { r in path.append(r) }.environmentObject(app) }
            .task {
                await app.ensure(kind)
                if !UITest.openDone, let t = UITest.parse(UITest.open), t.0 == kind, let it = app.lists[kind]?.items.first(where: { $0.sid == t.1 }) { UITest.openDone = true; path.append(it) }
                if let q = UITest.search, kind == .live, query.isEmpty { query = q }
                if !UITest.openCatDone, let t = UITest.parse(UserDefaults.standard.string(forKey: "uitest_open_cat")), t.0 == kind,
                   let c = app.lists[kind]?.cats.first(where: { $0.id == String(t.1) }) {
                    UITest.openCatDone = true
                    path.append(CatRoute(kind: kind, cat: c.id, name: c.name))
                }
                if let m = UserDefaults.standard.string(forKey: "uitest_mycats"), !UITest.myCatsDone.contains(kind) {
                    // "live:3,1" → My categories = 3, 1 (that order)
                    for part in m.split(separator: ";") {
                        let kv = part.split(separator: ":")
                        if kv.count == 2, kv[0] == kind.rawValue { UITest.myCatsDone.insert(kind); app.setMyCats(kind, kv[1].split(separator: ",").map(String.init)) }
                    }
                }
                if UserDefaults.standard.string(forKey: "uitest_hist_clear") == kind.rawValue, !UITest.histCleared {
                    UITest.histCleared = true; app.clearHistory(kind)
                }
                logBrowse()
                if let o = UserDefaults.standard.string(forKey: "uitest_open_all"), o == kind.rawValue, !UITest.openAllDone {
                    UITest.openAllDone = true
                    path.append(CatRoute(kind: kind, cat: nil, name: "All", allCats: true))
                }
                if let o = UserDefaults.standard.string(forKey: "uitest_open_hist"), o == kind.rawValue, !UITest.openHistDone {
                    UITest.openHistDone = true
                    path.append(HistRoute(kind: kind))
                }
            }
            .task(id: query) { await search() }
        }
    }

    private var itemWord: String { kind == .live ? "Channels" : kind.title }

    @ViewBuilder private var searchSections: some View {
        if results.isEmpty && catResults.isEmpty {
            Section { Text("No results").foregroundStyle(.secondary) }.glassRows()
        }
        if !catResults.isEmpty {
            Section("Categories (\(catResults.count))") {
                ForEach(catResults) { c in CatLink(kind: kind, cat: c, count: app.catCounts[kind]?[c.id], pinTask: $pinTask) }
            }
            .glassRows()
        }
        if !results.isEmpty {
            Section("\(itemWord) (\(results.count >= 300 ? "300+" : String(results.count)))") {
                ForEach(Array(results.enumerated()), id: \.element.id) { i, it in
                    ItemLink(item: it, queue: results, index: i)
                }
            }
            .glassRows()
        }
    }

    /// categories shown on the main page: "My categories" (chosen with Edit) or, if none chosen, all of them
    private func shownCats() -> [Category] {
        guard let list = app.lists[kind] else { return [] }
        let counts = app.catCounts[kind] ?? [:]
        let mine = app.myCatIDs(kind)
        if mine.isEmpty { return list.cats.filter { (counts[$0.id] ?? 0) > 0 } }
        let byId = Dictionary(list.cats.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return mine.compactMap { byId[$0] }.filter { (counts[$0.id] ?? 0) > 0 }
    }

    private func logBrowse() {
        guard app.lists[kind] != nil else { return }
        dlog("browse \(kind.rawValue): history \(app.history(kind).count), my cats \(app.myCatIDs(kind)), shown \(shownCats().map(\.id))")
    }

    @ViewBuilder private var categorySection: some View {
        if let list = app.lists[kind] {
            let counts = app.catCounts[kind] ?? [:]
            let hist = app.history(kind)
            Section {
                NavigationLink(value: CatRoute(kind: kind, cat: nil, name: "All", allCats: true)) {
                    CatRow(name: "All", count: app.items(kind, cat: nil).count)
                }
                if !hist.isEmpty {
                    NavigationLink(value: HistRoute(kind: kind)) {
                        CatRow(name: kind.histTitle, count: hist.count, icon: kind == .live ? "clock.fill" : "play.circle.fill", color: .orange)
                    }
                }
            }
            .glassRows()
            let mine = !app.myCatIDs(kind).isEmpty
            let cats = shownCats()
            if mine || list.cats.isEmpty == false {
                Section {
                    ForEach(cats) { c in CatLink(kind: kind, cat: c, count: counts[c.id], pinTask: $pinTask) }
                } header: {
                    if mine { Text("My categories") }
                } footer: {
                    if mine && cats.isEmpty { Text("Tap Edit to choose categories.") }
                }
                .glassRows()
            }
        }
    }

    @ViewBuilder private var stateOverlay: some View {
        if app.lists[kind] == nil {
            if app.loading.contains(kind) {
                // skeleton in the shape of the real rows (crossfades to the list in 0.2 s)
                SkeletonRows(kind: kind)
                    .overlay(alignment: .bottom) {
                        Text("Loading \(kind.title.lowercased())… (the first time takes a while)")
                            .font(.caption).foregroundStyle(.secondary).padding(.bottom, 96)
                    }
                    .transition(.opacity)
            } else if let e = app.errors[kind] {
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                    Text(e).multilineTextAlignment(.center).font(.subheadline)
                    Button("Try again") { Task { await app.ensure(kind, force: true) } }.buttonStyle(.borderedProminent)
                }.padding()
            }
        }
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { results = []; catResults = []; return }
        try? await Task.sleep(nanoseconds: 250_000_000)
        if Task.isCancelled { return }
        let items = app.items(kind, cat: nil)          // without locked categories
        let counts = app.catCounts[kind] ?? [:]
        let cats = (app.lists[kind]?.cats ?? []).filter { $0.name.localizedCaseInsensitiveContains(q) && (counts[$0.id] ?? 0) > 0 }
        let found = await Task.detached(priority: .userInitiated) { () -> [Item] in
            var out: [Item] = []
            let num = Int(q)
            for it in items {
                if it.name.localizedCaseInsensitiveContains(q) || (num != nil && it.num == num) {
                    out.append(it)
                    if out.count >= 300 { break }
                }
            }
            return out
        }.value
        if !Task.isCancelled {
            catResults = cats; results = found
            dlog("search '\(q)': \(cats.count) categories, \(found.count) items")
        }
    }
}

struct CatRow: View {
    let name: String
    let count: Int?
    var locked = false
    var icon: String? = nil
    var color: Color? = nil
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: icon ?? (locked ? "lock.fill" : name == "All" ? "square.grid.2x2.fill" : "folder.fill"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(locked ? AnyShapeStyle(Color.gray) : color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.tint)))
            Text(name).font(.body.weight(.medium)).lineLimit(2)
            Spacer()
            if let count {
                Text("\(count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(.primary.opacity(0.07)))
            }
        }
        .padding(.vertical, 4)
    }
}

struct CategoryView: View {
    @EnvironmentObject var app: AppState
    let route: CatRoute
    @State private var query = ""
    @AppStorage("gridSort") private var sort: GridSort = .server
    @AppStorage("gridRated") private var rated = false
    @AppStorage("gridHideCam") private var hideCam = false
    @State private var year: Int?
    @State private var showCats = true          // "All": Categories | Channels
    @State private var pinTask: PinTask?
    @State private var pinOpened: CatRoute?

    private var itemWord: String { route.kind == .live ? "Channels" : route.kind.title }

    var body: some View {
        let all = app.items(route.kind, cat: route.cat)
        let q = query.trimmingCharacters(in: .whitespaces)
        let items = q.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(q) }
        return Group {
            if route.allCats && showCats { allCategories(q) } else { content(items) }
        }
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle(route.name)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                GlassSearchField(prompt: route.allCats ? "Search all \(itemWord.lowercased()) / categories" : "Search in \(route.name)", text: $query)
                if route.kind != .live && !(route.allCats && showCats) {
                    GridFilterBar(kind: route.kind, sort: $sort, year: $year, rated: $rated, hideCam: $hideCam)
                }
                if route.allCats {
                    Picker("Show", selection: $showCats) {
                        Text("Categories").tag(true)
                        Text(itemWord).tag(false)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16).padding(.bottom, 8)
                }
            }
        }
        .sheet(item: $pinTask) { t in PinTaskSheet(task: t) { r in pinOpened = r }.environmentObject(app) }
        .navigationDestination(isPresented: Binding(get: { pinOpened != nil }, set: { if !$0 { pinOpened = nil } })) {
            if let r = pinOpened { CategoryView(route: r) }
        }
        .overlay { if !(route.allCats && showCats) && items.isEmpty { Text("Empty").foregroundStyle(.secondary) } }
        .onAppear {
            if let g = UserDefaults.standard.string(forKey: "uitest_grid"), !UITest.gridDone, route.kind == .movie {
                // "sort=year,year=2026,rated,hidecam"
                UITest.gridDone = true
                sort = .server; year = nil; rated = false; hideCam = false
                for p in g.split(separator: ",") {
                    let kv = p.split(separator: "=").map(String.init)
                    switch kv[0] {
                    case "sort": sort = GridSort(rawValue: kv.count > 1 ? kv[1] : "") ?? .server
                    case "year": year = kv.count > 1 ? Int(kv[1]) : nil
                    case "rated": rated = true
                    case "hidecam": hideCam = true
                    default: break
                    }
                }
            }
            if let l = UserDefaults.standard.string(forKey: "uitest_later"), !UITest.laterDone,
               let it = app.lists[.movie]?.items.first(where: { $0.id == l }) {
                UITest.laterDone = true; app.toggleLater(it)
            }
            if route.allCats {
                if UserDefaults.standard.string(forKey: "uitest_all_seg") == "items" { showCats = false }
                dlog("all \(route.kind.rawValue): \(app.lists[route.kind]?.cats.count ?? 0) categories, \(all.count) items")
            }
        }
    }

    /// "All" → every category of the server
    private func allCategories(_ q: String) -> some View {
        let counts = app.catCounts[route.kind] ?? [:]
        let cats = (app.lists[route.kind]?.cats ?? []).filter { (counts[$0.id] ?? 0) > 0 && (q.isEmpty || $0.name.localizedCaseInsensitiveContains(q)) }
        return List {
            Section("All categories (\(cats.count))") {
                ForEach(cats) { c in CatLink(kind: route.kind, cat: c, count: counts[c.id], pinTask: $pinTask) }
            }
            .glassRows()
        }
        .listStyle(.insetGrouped)
        .glassList()
    }

    /// channels: list with logos · movies / series: poster grid (3 across)
    @ViewBuilder private func content(_ items: [Item]) -> some View {
        if route.kind == .live {
            List {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                    ItemLink(item: it, queue: items, index: i)
                }
                .glassRows()
            }
            .listStyle(.insetGrouped)
            .glassList()
        } else {
            let entries = GridFilter.apply(items, kind: route.kind, sort: sort, year: year, rated: rated, hideCam: hideCam, merge: true)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 3), spacing: 16) {
                    ForEach(entries) { e in PosterCell(item: e.item, versions: e.count) }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .background(AppBackground())
            .onAppear { dlog("poster grid \(route.kind.rawValue): \(items.count) → \(entries.count) posters (sort \(sort.rawValue), year \(year ?? -1), rated \(rated), hideCam \(hideCam), 4K \(entries.filter { MovieMeta.quality($0.item.name) == .k4 }.count), merged \(entries.filter { $0.count > 1 }.count))") }
            .onChange(of: entries.count) { n in dlog("poster grid \(route.kind.rawValue): now \(n) posters (sort \(sort.rawValue), year \(year ?? -1), rated \(rated), hideCam \(hideCam))") }
        }
    }
}

/// Movie / series poster in the grid: tap = details, long press = favourite.
struct PosterCell: View {
    @EnvironmentObject var app: AppState
    @Environment(\.zoomNS) private var zoomNS
    let item: Item
    var versions = 1

    var body: some View {
        NavigationLink(value: item) {
            VStack(alignment: .leading, spacing: 4) {
                // fixed 2:3 box first, picture inside (an image alone has no size until it loads → tiny posters)
                Color.primary.opacity(0.08)
                    .aspectRatio(2 / 3, contentMode: .fit)
                    .overlay { RemoteImage(url: item.logo, placeholder: "film", fill: true) }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .zoomSource(item.id, zoomNS)
                    .overlay(alignment: .topTrailing) {
                        if let r = item.rating, !r.isEmpty, r != "0" {
                            Text("★ \(r)").font(.caption.weight(.bold)).foregroundStyle(.white)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Capsule().fill(.black.opacity(0.6)))
                                .padding(8)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if let p = app.progress(item) { ProgressView(value: p).tint(.red).padding(.horizontal, 8).padding(.bottom, 8) }
                    }
                    .overlay(alignment: .topLeading) {
                        HStack(spacing: 4) {
                            if item.kind == .movie, let q = MovieMeta.quality(item.name) { QualityBadge(q: q) }
                            if app.isFav(item) { Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow) }
                            if app.isLater(item) { Image(systemName: "clock.fill").font(.caption).foregroundStyle(.white).shadow(radius: 2) }
                        }
                        .padding(8)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if versions > 1 {
                            Text("\(versions) versions").font(.caption.weight(.bold)).foregroundStyle(.black)
                                .padding(.horizontal, 4).padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.9)))
                                .padding(.trailing, 8).padding(.bottom, app.progress(item) != nil ? 16 : 6)
                        }
                    }
                Text(item.name).font(.caption.weight(.medium)).lineLimit(2).foregroundStyle(.primary)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { app.toggleFav(item) } label: {
                Label(app.isFav(item) ? "Remove from Favourites" : "Add to Favourites", systemImage: "star")
            }
            Button { app.toggleLater(item) } label: {
                Label(app.isLater(item) ? "Remove from Watch later" : "Watch later", systemImage: "clock")
            }
        }
    }
}

/// One row: live → plays (queue = the list it is in), movie/series → detail page.
struct ItemLink: View {
    @EnvironmentObject var app: AppState
    let item: Item
    let queue: [Item]
    let index: Int

    var body: some View {
        Group {
            if item.kind == .live || item.kind == .episode {
                Button { app.play(queue, index: index) } label: { ItemRow(item: item) }
                    .buttonStyle(.plain)
            } else {
                NavigationLink(value: item) { ItemRow(item: item) }
            }
        }
        .swipeActions(edge: .trailing) {
            Button { app.toggleFav(item) } label: {
                Label(app.isFav(item) ? "Remove" : "Favourite", systemImage: app.isFav(item) ? "star.slash" : "star")
            }.tint(.yellow)
        }
        .contextMenu {
            Button { app.toggleFav(item) } label: {
                Label(app.isFav(item) ? "Remove from Favourites" : "Add to Favourites", systemImage: "star")
            }
            if item.kind == .live || item.kind == .episode || item.kind == .movie {
                Button { app.play(queue, index: index) } label: { Label("Play", systemImage: "play.fill") }
            }
        }
    }
}

struct ItemRow: View {
    @EnvironmentObject var app: AppState
    let item: Item

    private var live: Bool { item.kind == .live }

    var body: some View {
        HStack(spacing: 16) {
            // channel logos: bigger, on a light tile so dark logos stay visible in dark mode too
            RemoteImage(url: item.logo, placeholder: live ? "tv" : "film", fill: !live)
                .padding(live ? 6 : 0)
                .frame(width: live ? 84 : 46, height: live ? 56 : 66)
                .background(live ? Color.white.opacity(0.92) : Color.primary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
                .foregroundStyle(live ? Color.gray : Color.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.displayName)
                    .font(live ? .system(size: 17, weight: .semibold) : .body.weight(.medium))
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                HStack(spacing: 8) {
                    if live, let n = item.num {
                        Text("CH \(n)").font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(.tint)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                    }
                    if let r = item.rating, !r.isEmpty, r != "0" { Text("★ \(r)").font(.caption).foregroundStyle(.orange) }
                }
                if let p = app.progress(item) {
                    ProgressView(value: p).tint(.red).frame(maxWidth: 160)
                }
            }
            Spacer(minLength: 0)
            if app.isFav(item) { Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption) }
        }
        .contentShape(Rectangle())
        .padding(.vertical, live ? 4 : 2)
    }
}
