import SwiftUI

/// Category row: locked ones ask for the PIN; long press = lock / unlock.
struct CatLink: View {
    @EnvironmentObject var app: AppState
    let kind: Kind
    let cat: Category
    let count: Int?
    @Binding var pinTask: PinTask?

    var body: some View {
        let route = CatRoute(kind: kind, cat: cat.id, name: cat.name)
        let locked = app.isLocked(kind, cat: cat.id)
        Group {
            if locked {
                Button { pinTask = .open(route) } label: {
                    HStack { CatRow(name: cat.name, count: count, locked: true); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                NavigationLink(value: route) { CatRow(name: cat.name, count: count) }
            }
        }
        .contextMenu {
            let mine = app.myCatIDs(kind)
            if mine.contains(cat.id) {
                Button { app.setMyCats(kind, mine.filter { $0 != cat.id }) } label: { Label("Remove from My categories", systemImage: "minus.circle") }
            } else {
                Button { app.setMyCats(kind, mine + [cat.id]) } label: { Label("Add to My categories", systemImage: "plus.circle") }
            }
            if app.isLockedManually(kind, cat: cat.id) {
                Button { pinTask = .unlockForever(kind, cat) } label: { Label("Remove PIN lock", systemImage: "lock.open") }
            } else {
                Button {
                    if app.hasPin { app.setLock(kind, cat: cat.id, true); app.show("🔒 \(cat.name) locked") }
                    else { pinTask = .create(then: (kind, cat)) }
                } label: { Label("Lock with PIN", systemImage: "lock") }
            }
        }
    }
}

/// Recently watched channels (Live) / Continue watching (Movies, Series): tap plays on, long press / swipe = Remove, Clear all.
struct HistoryView: View {
    @EnvironmentObject var app: AppState
    let kind: Kind
    @State private var askClear = false

    var body: some View {
        let items = app.history(kind)
        List {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                Button { app.play(items, index: i) } label: { ItemRow(item: it) }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { app.removeHistory(kind, it) } label: { Label("Remove", systemImage: "xmark") }
                    }
                    .contextMenu {
                        Button { app.play(items, index: i) } label: { Label("Play", systemImage: "play.fill") }
                        Button(role: .destructive) { app.removeHistory(kind, it) } label: { Label("Remove", systemImage: "xmark.circle") }
                    }
            }
            .glassRows()
        }
        .listStyle(.insetGrouped)
        .glassList()
        .navigationTitle(kind.histTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !items.isEmpty {
                Button("Clear") { askClear = true }
                    .confirmationDialog("Clear \(kind.histTitle)?", isPresented: $askClear, titleVisibility: .visible) {
                        Button("Clear", role: .destructive) { app.clearHistory(kind) }
                        Button("Cancel", role: .cancel) {}
                    }
            }
        }
        .overlay { if items.isEmpty { Text("Nothing here yet").foregroundStyle(.secondary) } }
        .onAppear { dlog("history \(kind.rawValue): \(items.count)") }
    }
}

/// Edit → choose which categories the main page shows (and their order). Nothing chosen = all categories.
struct MyCatsSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let kind: Kind
    @State private var chosen: [String] = []
    @State private var query = ""
    @State private var loaded = false

    var body: some View {
        let counts = app.catCounts[kind] ?? [:]
        let cats = (app.lists[kind]?.cats ?? []).filter { (counts[$0.id] ?? 0) > 0 }
        let byId = Dictionary(cats.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let q = query.trimmingCharacters(in: .whitespaces)
        let others = cats.filter { !chosen.contains($0.id) && (q.isEmpty || $0.name.localizedCaseInsensitiveContains(q)) }
        NavigationStack {
            List {
                Section {
                    ForEach(chosen, id: \.self) { id in
                        if let c = byId[id] {
                            Button { chosen.removeAll { $0 == id }; Haptics.select("mycats remove") } label: { pickRow(c, on: true, count: counts[id]) }
                                .buttonStyle(.plain)
                        }
                    }
                    .onMove { chosen.move(fromOffsets: $0, toOffset: $1); Haptics.select("mycats move") }
                } header: {
                    Text("Shown on the main page")
                } footer: {
                    Text(chosen.isEmpty ? "Nothing chosen = all categories are shown." : "Drag ≡ to change the order. Tap to remove.")
                }
                .glassRows()
                Section("Other categories") {
                    ForEach(others) { c in
                        Button { chosen.append(c.id); Haptics.select("mycats add") } label: { pickRow(c, on: false, count: counts[c.id]) }
                            .buttonStyle(.plain)
                    }
                }
                .glassRows()
            }
            .listStyle(.insetGrouped)
            .glassList()
            .environment(\.editMode, .constant(.active))
            .safeAreaInset(edge: .top, spacing: 0) { GlassSearchField(prompt: "Search category", text: $query) }
            .navigationTitle("My categories")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { app.setMyCats(kind, chosen); dismiss() }.fontWeight(.semibold)
                }
                ToolbarItem(placement: .bottomBar) {
                    if !chosen.isEmpty { Button("Show all categories", role: .destructive) { chosen = [] } }
                }
            }
            .onAppear { if !loaded { loaded = true; chosen = app.myCatIDs(kind).filter { byId[$0] != nil } } }
        }
    }

    private func pickRow(_ c: Category, on: Bool, count: Int?) -> some View {
        HStack(spacing: 16) {
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .font(.headline).foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary))
            Text(c.name).lineLimit(2)
            Spacer()
            if let count { Text("\(count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
        }
        .contentShape(Rectangle())
    }
}
