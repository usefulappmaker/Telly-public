// SPDX-License-Identifier: GPL-3.0-or-later
// Settings › Profiles: the list of people, what Telly opens with, the kids PIN and each profile's own page.
import SwiftUI

/// SwiftUI can drop a presentation asked for while a dialog or cover is still closing, so wait for it to go.
private func afterDismissal(_ action: @escaping @MainActor () -> Void) {
    Task { @MainActor in
        try? await Task.sleep(nanoseconds: 500_000_000)
        action()
    }
}

/// The right-hand side of Settings for Profiles. The caller supplies scrolling and padding.
struct ProfileSettings: View {
    /// One item drives every cover: several cover modifiers on one view don't all work.
    private enum Cover: Identifiable {
        case profile(String), add, pin
        var id: String {
            switch self {
            case .profile(let id): return "profile-" + id
            case .add: return "add"
            case .pin: return "pin"
            }
        }
    }
    @ObservedObject private var store = ProfileStore.shared
    @State private var cover: Cover?
    @State private var pinOptions = false

    private var startupChoices: [(value: String, title: String)] {
        var list: [(value: String, title: String)] = [(value: "last", title: "Last used")]
        for profile in store.profiles { list.append((value: profile.id, title: profile.name)) }
        list.append((value: "ask", title: "Ask every time"))
        return list
    }
    /// Falls back to "last" if the stored profile no longer exists, so that a choice is always ticked.
    private var startup: String { startupChoices.contains(where: { $0.value == store.startup }) ? store.startup : "last" }
    private var startupTitle: String { startupChoices.first { $0.value == startup }?.title ?? "Last used" }
    private var showsKids: Bool { !store.kidsPIN.isEmpty || store.profiles.contains { $0.kids } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingHeading("People")
            ForEach(store.profiles) { profile in
                Button { cover = .profile(profile.id) } label: {
                    ProfileRow(profile: profile, current: profile.id == store.current)
                }.buttonStyle(SettingRowStyle())
            }
            Button { cover = .add } label: { SettingLabel(title: "Add a profile", opens: false) }
                .buttonStyle(SettingRowStyle())

            SettingHeading("When Telly opens")
            SettingLink("Start with", value: startupTitle) {
                SettingChoices<String>(title: "Start with", note: "The profile Telly uses when it opens.",
                                       choices: startupChoices, chosen: startup, choose: { store.startup = $0 })
            }

            if showsKids {
                SettingHeading("Kids")
                Button {
                    if store.kidsPIN.isEmpty { cover = .pin } else { pinOptions = true }
                } label: {
                    SettingLabel(title: "PIN to leave a kids profile", value: store.kidsPIN.isEmpty ? "Off" : "On")
                }
                .buttonStyle(SettingRowStyle())
                .confirmationDialog("PIN to leave a kids profile", isPresented: $pinOptions, titleVisibility: .visible) {
                    Button("Change PIN") { afterDismissal { cover = .pin } }
                    Button("Remove PIN", role: .destructive) { store.kidsPIN = "" }
                    Button("Cancel", role: .cancel) {}
                }
                SettingNote(store.kidsPIN.isEmpty ? "No PIN: anyone can switch away from a kids profile."
                            : "The PIN is needed to leave a kids profile. With household sync it applies on every Apple TV.")
            }
        }
        .fullScreenCover(item: $cover) { item in
            switch item {
            case .profile(let id):
                ProfilePage(profileID: id) { cover = nil }
            case .add:
                ProfileAddView { cover = nil }
            case .pin:
                PINPadView(title: "Choose a 4-digit kids PIN", validate: nil) { pin in
                    if let pin { store.kidsPIN = pin }
                    cover = nil
                }
            }
        }
    }
}

/// One person: switch to them, rename them, make theirs a kids profile or remove it.
struct ProfilePage: View {
    private enum Field: Hashable { case switchTo, name }
    let profileID: String
    let done: () -> Void
    @ObservedObject private var store = ProfileStore.shared
    @State private var name = ""
    @State private var askPIN = false
    @State private var settingPIN = false
    @State private var confirmRemove = false
    @FocusState private var focused: Field?

    /// Nil once the profile has been removed, here or on another Apple TV.
    private var profile: TellyProfile? { store.profiles.first { $0.id == profileID } }
    /// The text field keeps the last name, so a removed profile never shows as its id.
    private var shownName: String { profile?.name ?? name }
    private var isCurrent: Bool { profileID == store.current }
    private var isKids: Bool { profile?.kids ?? false }
    /// A kids profile has no Settings, so someone else must always be left who can open them.
    private var anotherGrownUp: Bool { store.profiles.contains { $0.id != profileID && !$0.kids } }

    var body: some View {
        HStack(alignment: .top, spacing: 90) {
            VStack(spacing: 32) {
                ProfileInitial(name: shownName, size: 260)
                Text(shownName).font(.tellyTitle).lineLimit(1)
            }.frame(width: 420)
            rows.frame(maxWidth: 1000)
        }
        .padding(90)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.black.opacity(0.55).ignoresSafeArea())
        .background(.ultraThickMaterial)
        .defaultFocus($focused, isCurrent ? Field.name : Field.switchTo)
        .onAppear { name = profile?.name ?? "" }
        .onDisappear { commitName() }
        .onChange(of: profile?.name) { old, new in
            // A rename from another Apple TV must not be undone when this page saves an untouched field.
            if let new, name == old { name = new }
        }
        .onChange(of: profile == nil) { _, gone in if gone { done() } }
        .onExitCommand { done() }
        .fullScreenCover(isPresented: $settingPIN) {
            PINPadView(title: "Choose a 4-digit kids PIN", validate: nil) { pin in
                if let pin { store.kidsPIN = pin }
                settingPIN = false
                afterDismissal { applyKids(true) }
            }
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 16) {
            if isCurrent {
                SettingNote("Watching now")
            } else {
                Button {
                    commitName()
                    store.select(profileID)
                    done()
                } label: { SettingLabel(title: "Switch to \(shownName)", opens: false) }
                    .buttonStyle(SettingRowStyle()).focused($focused, equals: .switchTo)
            }

            SettingHeading("Profile")
            SettingNote("Name")
            TextField("Name", text: $name).font(.system(size: 32)).frame(maxWidth: .infinity)
                .focused($focused, equals: .name)
                .textInputAutocapitalization(.words).autocorrectionDisabled()
                .onSubmit { commitName() }

            SettingSwitch(title: "Kids profile", on: isKids, available: isKids || anotherGrownUp) { kids in
                // Ask first: once the current profile is a kids one, this page is gone.
                if kids && store.kidsPIN.isEmpty { askPIN = true } else { applyKids(kids) }
            }
            .alert("Set a PIN?", isPresented: $askPIN) {
                Button("Set a PIN") { afterDismissal { settingPIN = true } }
                Button("Not now", role: .cancel) { afterDismissal { applyKids(true) } }
            } message: { Text("Without one, anyone can switch away from a kids profile.") }
            SettingNote("Shows only CBeebies and CBBC, with no BBC guidance programmes and no Settings.")
            if !isKids && !anotherGrownUp {
                SettingNote("To make this a kids profile, or to remove it, first add another profile that isn't for kids.")
            }

            Button { confirmRemove = true } label: {
                SettingLabel(title: "Remove \(shownName)", opens: false).foregroundStyle(Color.red)
            }
            .buttonStyle(SettingRowStyle(available: anotherGrownUp)).disabled(!anotherGrownUp)
            .padding(.top, 24)
            .alert("Remove \(shownName)?", isPresented: $confirmRemove) {
                Button("Remove", role: .destructive) { store.remove(profileID); done() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Their Continue Watching and Saved list will be deleted on every Apple TV.") }
        }
    }

    private func commitName() {
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30))
        guard let existing = profile, !clean.isEmpty, clean != existing.name else { return }
        store.rename(profileID, to: clean)
    }

    private func applyKids(_ kids: Bool) {
        // Checked again because household sync may have changed the list while a question was open.
        guard !kids || anotherGrownUp else { return }
        let leaving = kids && isCurrent
        if leaving { commitName() }
        store.setKids(profileID, kids)
        if leaving { done() }
    }
}

private struct ProfileRow: View {
    let profile: TellyProfile
    let current: Bool
    var body: some View {
        HStack(spacing: 18) {
            ProfileInitial(name: profile.name, size: 44)
            Text(profile.name).lineLimit(1)
            if current { ProfileTag(text: "Watching now") }
            if profile.kids { ProfileTag(text: "Kids") }
            Spacer(minLength: 24)
            Image(systemName: "chevron.right").font(.system(size: 22, weight: .semibold)).opacity(0.7).accessibilityHidden(true)
        }.frame(maxWidth: .infinity)
    }
}

/// Fixed colours, so that the circle reads on both a dark row and a focused white one.
private struct ProfileInitial: View {
    let name: String
    let size: CGFloat
    var body: some View {
        Text(String(name.prefix(1)).uppercased()).font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(Color.white)
            .frame(width: size, height: size).background(Circle().fill(Color(white: 0.32)))
            .accessibilityHidden(true)
    }
}

/// Uses the row's own text colour, which turns black when the row is focused.
private struct ProfileTag: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 20, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            .padding(.horizontal, 12).padding(.vertical, 4)
            .background(.quaternary, in: Capsule())
    }
}
