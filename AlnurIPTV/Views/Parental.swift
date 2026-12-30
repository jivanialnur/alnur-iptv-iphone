import SwiftUI

/// What a PIN sheet is for.
enum PinTask: Identifiable {
    case open(CatRoute)                 // open a locked category
    case unlockForever(Kind, Category)  // remove a category's lock
    case create(then: (Kind, Category)?)// make a PIN first (then lock that category)
    case remove                         // Settings: remove the PIN
    var id: String {
        switch self {
        case .open(let r): return "open-\(r.kind.rawValue)-\(r.cat ?? "")"
        case .unlockForever(let k, let c): return "unlock-\(k.rawValue)-\(c.id)"
        case .create: return "create"
        case .remove: return "remove"
        }
    }
}

/// Enter the parental PIN.
struct PinSheet: View {
    let title: String
    /// returns true when the PIN was right
    let check: (String) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""
    @State private var wrong = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "lock.fill").font(.system(size: 40)).foregroundStyle(.tint)
                Text(title).font(.headline).multilineTextAlignment(.center)
                SecureField("PIN", text: $pin)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .multilineTextAlignment(.center)
                    .font(.headline.monospacedDigit())
                    .frame(maxWidth: 220)
                    .padding(.vertical, 8)
                    .glass(Capsule(), interactive: false)
                    .focused($focused)
                    .onChange(of: pin) { _ in wrong = false }
                if wrong { Text("Wrong PIN").foregroundStyle(.red).font(.subheadline) }
                Button {
                    if check(pin) { dismiss() } else { wrong = true; pin = "" }
                } label: { Text("OK").bold().frame(maxWidth: 220) }
                .buttonStyle(.borderedProminent)
                .disabled(pin.count < 4)
                Spacer()
            }
            .padding(.top, 32)
            .padding(.horizontal)
            .toolbar { Button("Cancel") { dismiss() } }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
    }
}

/// Create a new PIN (typed twice).
struct NewPinSheet: View {
    let done: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var a = ""
    @State private var b = ""
    @State private var msg: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("New PIN (4–8 digits)", text: $a).keyboardType(.numberPad)
                    SecureField("Repeat the PIN", text: $b).keyboardType(.numberPad)
                } footer: {
                    if let msg { Text(msg).foregroundStyle(.red) }
                    else { Text("The PIN is asked when a locked category is opened. Adult categories can lock themselves (Settings → Parental lock).") }
                }
                Button("Save PIN") {
                    guard a.count >= 4, a.count <= 8, a.allSatisfy(\.isNumber) else { msg = "The PIN must be 4–8 digits"; return }
                    guard a == b else { msg = "The two PINs are not the same"; return }
                    done(a); dismiss()
                }
                .bold()
            }
            .navigationTitle("Parental PIN")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancel") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Shows the right sheet for a PinTask.
struct PinTaskSheet: View {
    @EnvironmentObject var app: AppState
    let task: PinTask
    var opened: (CatRoute) -> Void = { _ in }

    var body: some View {
        switch task {
        case .open(let r):
            PinSheet(title: "\(r.name) is locked.\nEnter the PIN.") { p in
                guard let c = r.cat, app.unlock(r.kind, cat: c, pin: p) else { return false }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { opened(r) }
                return true
            }
        case .unlockForever(let k, let c):
            PinSheet(title: "Remove the lock from \(c.name)?\nEnter the PIN.") { p in
                guard app.checkPin(p) else { return false }
                app.setLock(k, cat: c.id, false); app.show("🔓 \(c.name) unlocked")
                return true
            }
        case .create(let then):
            NewPinSheet { p in
                app.setPin(p)
                if let t = then { app.setLock(t.0, cat: t.1.id, true); app.show("🔒 \(t.1.name) locked") }
                else { app.show("🔒 Parental PIN set") }
            }
        case .remove:
            PinSheet(title: "Remove the parental PIN?\nAll locks are removed too.") { p in
                guard app.checkPin(p) else { return false }
                app.setPin(nil); app.show("PIN removed")
                return true
            }
        }
    }
}

/// Settings → Parental lock
struct ParentalSection: View {
    @EnvironmentObject var app: AppState
    @State private var task: PinTask?

    var body: some View {
        Section {
            if app.hasPin {
                Toggle("Lock adult categories automatically", isOn: Binding(get: { app.settings.lockAdult },
                                                                         set: { app.settings.lockAdult = $0; app.saveSettings() }))
                LabeledContent("Locked by you", value: "\(app.lockedCats.count) categor\(app.lockedCats.count == 1 ? "y" : "ies")")
                Button("Change PIN") { task = .create(then: nil) }
            }
            // the sheet hangs on this one row (a modifier on the whole Section would be copied to every row)
            Group {
                if app.hasPin { Button("Remove PIN", role: .destructive) { task = .remove } }
                else { Button { task = .create(then: nil) } label: { Label("Set a parental PIN", systemImage: "lock") } }
            }
            .sheet(item: $task) { t in PinTaskSheet(task: t).environmentObject(app) }
        } header: { Text("Parental lock") } footer: {
            Text("Long-press a category → Lock with PIN. Locked categories need the PIN to open, and their channels / movies stay out of “All” and search.")
        }
        .glassRows()
    }
}
