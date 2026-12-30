import SwiftUI

struct LibraryView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject private var dl = Downloads.shared
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            List {
                DownloadsSection()
                RecordingsSection()
                if !app.cont.isEmpty {
                    Section("Continue Watching") {
                        ForEach(app.cont) { it in ItemLink(item: it, queue: [it], index: 0) }
                            .onDelete { idx in idx.map { app.cont[$0] }.forEach { app.removeCont($0) } }
                    }
                    .glassRows()
                }
                if !app.later.isEmpty {
                    Section("Watch later") {
                        ForEach(Array(app.later.enumerated()), id: \.element.id) { i, it in ItemLink(item: it, queue: app.later, index: i) }
                            .onDelete { idx in idx.map { app.later[$0] }.forEach { app.removeLater($0) } }
                    }
                    .glassRows()
                }
                ForEach([Kind.live, .movie, .series], id: \.self) { k in
                    let f = app.favs.filter { $0.kind == k }
                    if !f.isEmpty {
                        Section("Favourite \(k.title.lowercased())") {
                            ForEach(Array(f.enumerated()), id: \.element.id) { i, it in ItemLink(item: it, queue: f, index: i) }
                                .onDelete { idx in idx.map { f[$0] }.forEach { app.toggleFav($0) } }
                                .onMove { from, to in app.moveFav(kind: k, from: from, to: to) }
                        }
                        .glassRows()
                    }
                }
                if !app.recent.isEmpty {
                    Section("Recently Watched") {
                        ForEach(Array(app.recent.prefix(30).enumerated()), id: \.element.id) { _, it in
                            ItemLink(item: it, queue: [it], index: 0)
                        }
                    }
                    .glassRows()
                    Section {
                        Button("Clear history", role: .destructive) { confirmClear = true }
                            .confirmationDialog("Clear continue watching, recently watched and most watched?", isPresented: $confirmClear, titleVisibility: .visible) {
                                Button("Clear", role: .destructive) { app.clearHistory() }
                            }
                    }
                    .glassRows()
                }
            }
            .overlay {
                if app.cont.isEmpty && app.favs.isEmpty && app.later.isEmpty && app.recent.isEmpty && dl.entries.isEmpty && Recordings.shared.files.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "star").font(.largeTitle).foregroundStyle(.secondary)
                        Text("Nothing here yet.\nSwipe left on a channel / movie to add a ★ favourite.")
                            .multilineTextAlignment(.center).foregroundStyle(.secondary).font(.subheadline)
                    }
                }
            }
            .glassList()
            .navigationTitle("Library")
            .toolbar {
                // Edit = drag ≡ to sort favourites, or remove them
                if !app.favs.isEmpty { EditButton() }
            }
            .navigationDestination(for: Item.self) { it in DetailView(item: it) }

        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var app: AppState
    @AppStorage("haptics") private var haptics = true
    @AppStorage("dlReconnect") private var dlReconnect = true
    var inSheet = false
    @Environment(\.dismiss) private var dismiss
    @State private var confirmLogout = false
    @State private var addUser = false
    @State private var refreshing = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(app.accounts, id: \.key) { a in
                        Button {
                            app.switchTo(a)
                        } label: {
                            HStack(spacing: 16) {
                                Image(systemName: "person.crop.circle.fill").font(.title2)
                                    .foregroundStyle(a.key == app.account?.key ? Color.accentColor : Color.secondary)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(a.title).foregroundStyle(.primary)
                                    Text("\(a.username) · \(URL(string: a.url)?.host ?? a.url)").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if a.key == app.account?.key { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) { app.removeAccount(a) } label: { Label("Remove", systemImage: "trash") }
                        }
                    }
                    Button { addUser = true } label: { Label("Add user", systemImage: "person.badge.plus") }
                } header: { Text("Users") } footer: {
                    Text("Tap a user to switch. Each user has their own favourites and continue watching.")
                }
                .glassRows()

                AppearanceSection()
                ParentalSection()
                KeysSection()

                if let a = app.account {
                    Section("Account") {
                        LabeledContent("Server", value: URL(string: a.url)?.host ?? a.url)
                        LabeledContent("Username", value: a.username)
                        LabeledContent("Status", value: app.offline ? "\(app.info.status) (offline)" : app.info.status)
                        if let e = app.info.expDate {
                            LabeledContent("Expiry", value: e.formatted(date: .abbreviated, time: .omitted))
                        }
                        if !app.info.maxConnections.isEmpty {
                            LabeledContent("Connections", value: "\(app.info.activeConnections) / \(app.info.maxConnections)")
                        }
                    }
                    .glassRows()
                }
                Section {
                    Picker("Live format", selection: $app.settings.liveFormat) {
                        Text("TS (best)").tag("ts")
                        Text("HLS (m3u8)").tag("m3u8")
                    }
                    Picker("Buffer", selection: $app.settings.caching) {
                        Text("1 sec (fast zapping)").tag(1000)
                        Text("1.5 sec").tag(1500)
                        Text("3 sec").tag(3000)
                        Text("5 sec (slow internet)").tag(5000)
                    }
                    Toggle("Next episode automatic", isOn: $app.settings.autoNext)
                    Toggle("Vibration", isOn: $haptics)
                    Toggle("Fast download (re-connect when slow)", isOn: $dlReconnect)
                    Picker("Preferred audio", selection: $app.settings.prefAudio) {
                        Text("Off").tag("")
                        ForEach(["Hindi", "English", "Gujarati", "Tamil", "Telugu"], id: \.self) { Text($0).tag($0) }
                    }
                } header: { Text("Player") } footer: {
                    Text("Buffer = how much video is loaded before it starts. 1 s: channels open faster. 3–5 s: fewer stops on slow internet (you notice it mainly on weak Wi-Fi / mobile data). Applies to the next channel or movie you open.\n\nThe server allows only one connection – if the PC / tablet is playing, the iPhone cannot stream.")
                }
                .glassRows()
                .onChange(of: app.settings) { _ in app.saveSettings() }

                Section {
                    SoundControls(app: app)
                } header: { Text("Sound") } footer: {
                    Text("Boost makes quiet sound louder (up to 200 %); a limiter keeps loud parts from clipping. Your iPhone volume buttons keep working.")
                }
                .glassRows()

                Section("Lists") {
                    ForEach([Kind.live, .movie, .series], id: \.self) { k in
                        LabeledContent(k.title, value: app.lists[k].map { "\($0.items.count)" } ?? "–")
                    }
                    Button {
                        refreshing = true
                        Task {
                            for k in [Kind.live, .movie, .series] { await app.ensure(k, force: true) }
                            refreshing = false
                            app.show("Lists updated ✅")
                        }
                    } label: {
                        HStack { Text("Refresh all lists"); Spacer(); if refreshing { ProgressView() } }
                    }
                    .disabled(refreshing)
                }
                .glassRows()

                Section {
                    Button("Logout", role: .destructive) { confirmLogout = true }
                        .confirmationDialog("Log out? Saved lists will be removed (favourites stay).", isPresented: $confirmLogout, titleVisibility: .visible) {
                            Button("Logout", role: .destructive) { app.logout() }
                        }
                }
                .glassRows()
                Section {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                }
                .glassRows()
            }
            .glassList()
            .navigationTitle("Settings")
            .toolbar { if inSheet { Button("Done") { dismiss() }.bold() } }
            .sheet(isPresented: $addUser) { LoginView(addingUser: true).environmentObject(app) }
            .task { for k in [Kind.live, .movie, .series] { await app.ensure(k) } }

        }
    }
}

/// Recordings made with the player's ⏺ Rec (Documents/Recordings, also in the Files app).
@MainActor
final class Recordings: ObservableObject {
    static let shared = Recordings()
    @Published private(set) var files: [URL] = []
    private init() {
        reload()
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in self?.reload() }
    }

    func reload() {
        let dir = PlayerController.recordingsDir
        let all = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        files = all.filter { !$0.hasDirectoryPath }.sorted { date($0) > date($1) }
        dlog("recordings: \(files.count)")
    }

    func delete(_ u: URL) {
        try? FileManager.default.removeItem(at: u)
        dlog("recording deleted \(u.lastPathComponent)")
        reload()
    }
}

/// Library → Recordings: play, share / save, delete.
struct RecordingsSection: View {
    @EnvironmentObject var app: AppState
    @ObservedObject private var rec = Recordings.shared

    private func info(_ u: URL) -> String {
        let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let size = ByteCountFormatter.string(fromByteCount: Int64(v?.fileSize ?? 0), countStyle: .file)
        let date = v?.contentModificationDate.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? ""
        return [date, size].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func item(_ u: URL) -> Item {
        // stable negative id per file (never clashes with server ids)
        var it = Item(kind: .movie, sid: -(Int(M3U.stableHash(u.lastPathComponent), radix: 36) ?? 0) - 1,
                      name: u.deletingPathExtension().lastPathComponent)
        it.url = u.absoluteString
        it.ext = u.pathExtension
        return it
    }

    var body: some View {
        if !rec.files.isEmpty {
            Section("Recordings (\(rec.files.count))") {
                ForEach(rec.files, id: \.self) { u in
                    Button { app.play([item(u)], index: 0) } label: {
                        HStack(spacing: 16) {
                            Image(systemName: "record.circle").font(.title2).foregroundStyle(.red)
                                .frame(width: 46, height: 46)
                                .background(Circle().fill(Color.red.opacity(0.12)))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(u.deletingPathExtension().lastPathComponent).lineLimit(2).foregroundStyle(.primary)
                                Text(info(u)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.tint)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        ShareLink(item: u) { Label("Share / Save to Files", systemImage: "square.and.arrow.up") }
                        Button(role: .destructive) { rec.delete(u) } label: { Label("Delete", systemImage: "trash") }
                    }
                    .swipeActions { Button(role: .destructive) { rec.delete(u) } label: { Label("Delete", systemImage: "trash") } }
                }
            }
            .glassRows()
        }
    }
}
