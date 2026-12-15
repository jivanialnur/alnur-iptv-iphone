import SwiftUI

/// Home tab ("For you"): big Continue-watching card, then rows – favourite channels, last channels,
/// new movies / series. Live / Movies / Series stay plain category lists (his 1.0.3 wish).
struct HomeView: View {
    @EnvironmentObject var app: AppState
    @State private var path = NavigationPath()
    @State private var showSettings = false
    @State private var askClear: String? = nil

    /// newest first, without locked categories (cached in AppState)
    private func newest(_ k: Kind, _ n: Int = 15) -> [Item] { app.newest(k, n) }
    private var favChannels: [Item] { app.favs.filter { $0.kind == .live } }
    private var lastChannels: [Item] { Array(app.recent.filter { $0.kind == .live }.prefix(12)) }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if !app.cont.isEmpty {
                        header("Continue watching", clear: "cont")
                    }
                    hero
                    if app.cont.count > 1 {
                        row(nil) {
                            ForEach(Array(app.cont.dropFirst().prefix(15))) { it in
                                posterCard(it, progress: app.progress(it))
                                    .contextMenu { Button(role: .destructive) { app.removeCont(it) } label: { Label("Remove", systemImage: "xmark.circle") } }
                            }
                        }
                    }
                    if !favChannels.isEmpty {
                        row("Favourite channels") {
                            ForEach(Array(favChannels.enumerated()), id: \.element.id) { i, it in channelTile(it, queue: favChannels, index: i) }
                        }
                    }
                    if !lastChannels.isEmpty {
                        row("Last watched channels", clear: "live") {
                            ForEach(Array(lastChannels.enumerated()), id: \.element.id) { i, it in
                                channelTile(it, queue: lastChannels, index: i)
                                    .contextMenu { Button(role: .destructive) { app.removeRecent(it) } label: { Label("Remove", systemImage: "xmark.circle") } }
                            }
                        }
                    }
                    let movies = newest(.movie)
                    if !movies.isEmpty { row("Recently added movies") { ForEach(movies) { posterCard($0) } } }
                    let series = newest(.series)
                    if !series.isEmpty { row("Recently added series") { ForEach(series) { posterCard($0) } } }
                    Color.clear.frame(height: 20)
                }
                .padding(.top, 4)
            }
            .background(AppBackground())
            .navigationTitle("For you")
            .navigationDestination(for: Item.self) { it in DetailView(item: it) }
            .toolbar {
                Button { showSettings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Settings")
            }
            .sheet(isPresented: $showSettings) { SettingsView(inSheet: true).environmentObject(app) }
            .refreshable { for k in [Kind.live, .movie, .series] { await app.ensure(k, force: true) } }
            .task {
                for k in [Kind.live, .movie, .series] { await app.ensure(k) }
                dlog("home: continue \(app.cont.count), fav channels \(favChannels.count), last channels \(lastChannels.count), new movies \(newest(.movie).count), new series \(newest(.series).count)")
                if let c = UserDefaults.standard.string(forKey: "uitest_home_clear"), !UITest.homeCleared {
                    UITest.homeCleared = true
                    if c.contains("cont") { app.clearCont() }
                    if c.contains("live") { app.clearRecent(.live) }
                    dlog("home after clear: continue \(app.cont.count), last channels \(lastChannels.count)")
                }
                if UITest.tab == "settings" && !UITest.settingsShown { UITest.settingsShown = true; showSettings = true }
            }
        }
    }

    // MARK: big card on top
    @ViewBuilder private var hero: some View {
        if let it = app.cont.first {
            Button { open(it, queue: [it]) } label: {
                ZStack(alignment: .bottomLeading) {
                    RemoteImage(url: it.logo, placeholder: "film", fill: true, maxPixel: 900)
                        .frame(maxWidth: .infinity).frame(height: 210).clipped()
                    LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Continue watching").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                            Text(it.displayName).font(.title3.bold()).foregroundStyle(.white).lineLimit(2)
                            if let p = app.progress(it) {
                                ProgressView(value: p).tint(.white).frame(maxWidth: 180)
                            }
                        }
                        Spacer()
                        Image(systemName: "play.fill").font(.title2).foregroundStyle(.black)
                            .frame(width: 54, height: 54).background(Circle().fill(.white))
                    }
                    .padding(16)
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { Button(role: .destructive) { app.removeCont(it) } label: { Label("Remove", systemImage: "xmark.circle") } }
            .padding(.horizontal, 16)
        } else if let ch = app.recent.first(where: { $0.kind == .live }) {
            Button { app.play([ch], index: 0) } label: {
                HStack(spacing: 14) {
                    RemoteImage(url: ch.logo, placeholder: "tv").padding(8)
                        .frame(width: 96, height: 64).background(Color.white.opacity(0.92))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Watch again").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(ch.name).font(.headline).lineLimit(2)
                    }
                    Spacer()
                    Image(systemName: "play.circle.fill").font(.system(size: 40)).foregroundStyle(.tint)
                }
                .padding(14)
                .glass(RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { Button(role: .destructive) { app.removeRecent(ch) } label: { Label("Remove", systemImage: "xmark.circle") } }
            .padding(.horizontal, 16)
        }
    }

    /// Continue watching: one tap plays on from where it stopped
    private func open(_ it: Item, queue: [Item]) {
        if it.kind == .series { path.append(it) } else { app.play(queue, index: queue.firstIndex(of: it) ?? 0) }
    }

    // MARK: building blocks
    /// section title with an optional "Clear" button (asks first; dialog attached to the button)
    private func header(_ title: String, clear: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.bold())
            Spacer()
            if let key = clear {
                Button("Clear") { askClear = key }
                    .font(.subheadline.weight(.semibold))
                    .accessibilityLabel("Clear \(title)")
                    .confirmationDialog(key == "cont" ? "Clear Continue watching?" : "Clear Last watched channels?",
                                        isPresented: Binding(get: { askClear == key }, set: { if !$0 { askClear = nil } }),
                                        titleVisibility: .visible) {
                        Button("Clear", role: .destructive) {
                            if key == "cont" { app.clearCont() } else { app.clearRecent(.live) }
                            askClear = nil
                        }
                        Button("Cancel", role: .cancel) { askClear = nil }
                    }
            }
        }
        .padding(.horizontal, 16)
    }

    private func row<C: View>(_ title: String?, clear: String? = nil, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { header(title, clear: clear) }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) { content() }
                    .padding(.horizontal, 16)
            }
        }
    }

    private func posterCard(_ it: Item, progress: Double? = nil) -> some View {
        Button {
            if it.kind == .episode || progress != nil { app.play([it], index: 0) } else { path.append(it) }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                RemoteImage(url: it.logo, placeholder: "film", fill: true)
                    .frame(width: 110, height: 160)
                    .background(Color.primary.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(alignment: .bottom) {
                        if let p = progress {
                            ProgressView(value: p).tint(.red).padding(.horizontal, 8).padding(.bottom, 6)
                        }
                    }
                Text(it.displayName).font(.caption.weight(.medium)).lineLimit(2).frame(width: 110, alignment: .leading)
                if let r = it.rating, !r.isEmpty, r != "0" { Text("★ \(r)").font(.caption2).foregroundStyle(.orange) }
            }
        }
        .buttonStyle(.plain)
    }

    private func channelTile(_ it: Item, queue: [Item], index: Int) -> some View {
        Button { app.play(queue, index: index) } label: {
            VStack(spacing: 6) {
                RemoteImage(url: it.logo, placeholder: "tv").padding(8)
                    .frame(width: 104, height: 68)
                    .background(Color.white.opacity(0.92))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
                    .foregroundStyle(Color.gray)
                Text(it.name).font(.caption.weight(.medium)).lineLimit(2).multilineTextAlignment(.center).frame(width: 104)
            }
        }
        .buttonStyle(.plain)
    }
}
