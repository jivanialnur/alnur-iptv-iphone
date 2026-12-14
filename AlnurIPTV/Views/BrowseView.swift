import SwiftUI

struct CatRoute: Hashable {
    var kind: Kind
    var cat: String?
    var name: String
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
            .refreshable { await app.ensure(kind, force: true) }
            .navigationDestination(for: CatRoute.self) { r in CategoryView(route: r) }
            .navigationDestination(for: Item.self) { it in DetailView(item: it) }
            .overlay { stateOverlay }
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
                ForEach(catResults) { c in catLink(c, count: app.catCounts[kind]?[c.id]) }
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

    @ViewBuilder private var categorySection: some View {
        // Live: the last channel on top, one tap to watch it again
        if kind == .live, let last = app.recent.first(where: { $0.kind == .live }) {
            Section("Last watched") {
                ItemLink(item: last, queue: [last], index: 0)
            }
            .glassRows()
        }
        if let list = app.lists[kind] {
            let counts = app.catCounts[kind] ?? [:]
            Section {
                NavigationLink(value: CatRoute(kind: kind, cat: nil, name: "All \(kind.title.lowercased())")) {
                    CatRow(name: "All", count: app.items(kind, cat: nil).count)
                }
                ForEach(list.cats.filter { (counts[$0.id] ?? 0) > 0 }) { c in catLink(c, count: counts[c.id]) }
            }
            .glassRows()
        }
    }

    /// category row: locked ones ask for the PIN; long press = lock / unlock
    @ViewBuilder private func catLink(_ c: Category, count: Int?) -> some View {
        let route = CatRoute(kind: kind, cat: c.id, name: c.name)
        let locked = app.isLocked(kind, cat: c.id)
        Group {
            if locked {
                Button { pinTask = .open(route) } label: {
                    HStack { CatRow(name: c.name, count: count, locked: true); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                NavigationLink(value: route) { CatRow(name: c.name, count: count) }
            }
        }
        .contextMenu {
            if app.isLockedManually(kind, cat: c.id) {
                Button { pinTask = .unlockForever(kind, c) } label: { Label("Remove PIN lock", systemImage: "lock.open") }
            } else {
                Button {
                    if app.hasPin { app.setLock(kind, cat: c.id, true); app.show("🔒 \(c.name) locked") }
                    else { pinTask = .create(then: (kind, c)) }
                } label: { Label("Lock with PIN", systemImage: "lock") }
            }
        }
    }

    @ViewBuilder private var stateOverlay: some View {
        if app.lists[kind] == nil {
            if app.loading.contains(kind) {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Loading \(kind.title.lowercased())…\n(the first time takes a while)").multilineTextAlignment(.center).font(.footnote).foregroundStyle(.secondary)
                }
            } else if let e = app.errors[kind] {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                    Text(e).multilineTextAlignment(.center).font(.footnote)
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
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: locked ? "lock.fill" : name == "All" ? "square.grid.2x2.fill" : "folder.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(locked ? AnyShapeStyle(Color.gray) : AnyShapeStyle(.tint)))
            Text(name).font(.body.weight(.medium)).lineLimit(2)
            Spacer()
            if let count {
                Text("\(count)").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(.primary.opacity(0.07)))
            }
        }
        .padding(.vertical, 3)
    }
}

struct CategoryView: View {
    @EnvironmentObject var app: AppState
    let route: CatRoute
    @State private var query = ""
    @State private var sortNew = false

    var body: some View {
        let all = app.items(route.kind, cat: route.cat)
        let q = query.trimmingCharacters(in: .whitespaces)
        var items = q.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(q) }
        if sortNew { items.sort { $0.added > $1.added } }
        return content(items)
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle(route.name)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .top, spacing: 0) {
            GlassSearchField(prompt: "Search in \(route.name)", text: $query)
        }
        .toolbar {
            if route.kind != .live {
                Button { sortNew.toggle() } label: { Image(systemName: sortNew ? "clock.fill" : "clock") }
            }
        }
        .overlay { if items.isEmpty { Text("Empty").foregroundStyle(.secondary) } }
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
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3), spacing: 16) {
                    ForEach(items) { it in PosterCell(item: it) }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
            }
            .background(AppBackground())
            .onAppear { dlog("poster grid \(route.kind.rawValue): \(items.count)") }
        }
    }
}

/// Movie / series poster in the grid: tap = details, long press = favourite.
struct PosterCell: View {
    @EnvironmentObject var app: AppState
    let item: Item

    var body: some View {
        NavigationLink(value: item) {
            VStack(alignment: .leading, spacing: 5) {
                // fixed 2:3 box first, picture inside (an image alone has no size until it loads → tiny posters)
                Color.primary.opacity(0.08)
                    .aspectRatio(2 / 3, contentMode: .fit)
                    .overlay { RemoteImage(url: item.logo, placeholder: "film", fill: true) }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        if let r = item.rating, !r.isEmpty, r != "0" {
                            Text("★ \(r)").font(.caption2.weight(.bold)).foregroundStyle(.white)
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .background(Capsule().fill(.black.opacity(0.6)))
                                .padding(6)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if let p = app.progress(item) { ProgressView(value: p).tint(.red).padding(.horizontal, 8).padding(.bottom, 6) }
                    }
                    .overlay(alignment: .topLeading) {
                        if app.isFav(item) { Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow).padding(7) }
                    }
                Text(item.name).font(.caption.weight(.medium)).lineLimit(2).foregroundStyle(.primary)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { app.toggleFav(item) } label: {
                Label(app.isFav(item) ? "Remove from Favourites" : "Add to Favourites", systemImage: "star")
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
        HStack(spacing: 14) {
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
                HStack(spacing: 6) {
                    if live, let n = item.num {
                        Text("CH \(n)").font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(.tint)
                            .padding(.horizontal, 6).padding(.vertical, 2)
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
