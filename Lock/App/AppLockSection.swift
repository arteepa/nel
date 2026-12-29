import FamilyControls
import NelCore
import SwiftUI

/// Settings: block the real apps, and say which app belongs to each site.
struct AppLockSection: View {
    let lock: AppLock
    /// The site whose app is being chosen. `appLockPicker` shows the list.
    @Binding var choosing: Site?
    @State private var isAsking = false

    var body: some View {
        Section {
            Toggle("lock.toggle", isOn: Binding(get: { lock.isOn }, set: setOn))
                .disabled(isAsking)
            if lock.isOn {
                ForEach(Site.allCases) { row(for: $0) }
            }
        } header: {
            Text("lock.title")
        } footer: {
            Text(lock.wasRefused ? "lock.refused" : "lock.footer")
        }
    }

    private func row(for site: Site) -> some View {
        Button { choosing = site } label: {
            LabeledContent {
                Text(lock.apps(for: site).isEmpty ? "lock.choose" : "lock.blocked")
            } label: {
                Text(verbatim: site.displayName).foregroundStyle(Color(.label))
            }
        }
        .accessibilityHint("lock.choose.hint")
    }

    private func setOn(_ on: Bool) {
        guard on else { return lock.turnOff() }
        isAsking = true
        Task {
            await lock.turnOn()
            isAsking = false
        }
    }
}

extension View {
    /// Goes on the whole form, once. On a `Section`, SwiftUI repeats it for every row, and the copies close each other.
    func appLockPicker(for site: Binding<Site?>, lock: AppLock) -> some View {
        modifier(AppLockPicker(lock: lock, site: site))
    }
}

private struct AppLockPicker: ViewModifier {
    let lock: AppLock
    @Binding var site: Site?
    @State private var isShown = false
    @State private var selection = FamilyActivitySelection()
    @State private var pickedNoApp = false

    func body(content: Content) -> some View {
        content
            .familyActivityPicker(
                headerText: String(localized: "lock.picker.header \(site?.displayName ?? "")"),
                isPresented: $isShown, selection: $selection
            )
            .onChange(of: site) { _, site in
                guard let site else { return }
                selection = FamilyActivitySelection()
                selection.applicationTokens = lock.apps(for: site)
                isShown = true
            }
            .onChange(of: isShown) { _, isShown in
                if !isShown { save() }
            }
            .alert("lock.noApp.title", isPresented: $pickedNoApp) {
                Button("common.ok", role: .cancel) {}
            } message: {
                Text("lock.noApp.message")
            }
    }

    private func save() {
        guard let chosenFor = site else { return }
        site = nil
        lock.setApps(selection.applicationTokens, for: chosenFor)
        // A whole category or a website cannot be tied to one site.
        pickedNoApp = selection.applicationTokens.isEmpty
            && !(selection.categoryTokens.isEmpty && selection.webDomainTokens.isEmpty)
    }
}
