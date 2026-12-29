// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

private enum SettingsSection: String, CaseIterable {
    case watching = "Watching", networks = "Networks", channels = "Channels", topShelf = "ATV Top Shelf", profiles = "Profiles"
    case accounts = "Accounts", storage = "Sync & storage", about = "About"
    var symbol: String {
        switch self {
        case .watching: return "play.rectangle"
        case .networks: return "antenna.radiowaves.left.and.right"
        case .channels: return "tv"
        case .topShelf: return "square.grid.3x1.below.line.grid.1x2"
        case .profiles: return "person.2"
        case .accounts: return "key"
        case .storage: return "arrow.triangle.2.circlepath"
        case .about: return "info.circle"
        }
    }
}

/// The sections on the left; the settings of the one last focused on the right. Right goes into them, and Back (or
/// Left) returns to the section; Back from there goes Home.
struct SettingsView: View {
    @ObservedObject var catalogue: CatalogueStore
    /// True while the tabs at the top have focus.
    let topBarFocused: Bool
    @State private var section = SettingsSection.watching
    @FocusState private var focused: SettingsSection?
    /// The settings can't be focused until a section has been, so that Down from the tabs, which are nearer to them,
    /// lands on the sections.
    @State private var entered = false
    var body: some View {
        VStack(alignment: .leading, spacing: 36) {
            Text("Settings").font(.tellyTitle)
            HStack(alignment: .top, spacing: 70) {
                sections.frame(width: 480)
                ScrollView {
                    pane.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 60)
                }
                .scrollClipDisabled().id(section)
                .disabled(!entered)
                .focusSection()
                .onExitCommand { focused = section }
            }.focusSection()   // full width, so that Down from any tab finds the sections
        }
        .padding(.horizontal, 80).padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: focused) { old, new in
            guard let new else { return }
            entered = true
            // Coming in from elsewhere, tvOS picks the nearest section instead of the one that is open.
            if old == nil, new != section { focused = section } else { section = new }
        }
        .onChange(of: topBarFocused) { _, focused in if focused { entered = false } }
    }
    private var sections: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(SettingsSection.allCases, id: \.self) { item in
                Button { } label: {
                    HStack(spacing: 22) {
                        Image(systemName: item.symbol).font(.system(size: 28, weight: .medium)).frame(width: 44).accessibilityHidden(true)
                        Text(item.rawValue).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }.buttonStyle(SectionStyle(open: item == section)).focused($focused, equals: item)
                    .accessibilityAddTraits(item == section ? .isSelected : [])
            }
        }.focusSection().defaultFocus($focused, section, priority: .userInitiated)
    }
    @ViewBuilder private var pane: some View {
        switch section {
        case .watching: WatchingSettings()
        case .networks: NetworkSwitches()
        case .channels: ChannelSettings()
        case .topShelf: ShelfSettings()
        case .profiles: ProfileSettings()
        case .accounts: AccountSettings()
        case .storage: StorageSettings(warning: catalogue.storageWarning)
        case .about: AboutTelly()
        }
    }
}
private struct SectionStyle: ButtonStyle {
    let open: Bool
    func makeBody(configuration: Configuration) -> some View { SectionSurface(content: configuration.label, open: open) }
}
private struct SectionSurface<Content: View>: View {
    let content: Content
    let open: Bool
    @Environment(\.isFocused) private var focused
    var body: some View {
        content.font(.system(size: 29, weight: .medium))
            .foregroundStyle(focused ? Color.black : Color.white.opacity(open ? 1 : 0.75))
            .padding(.horizontal, 24).frame(height: 68)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.white.opacity(focused ? 1 : open ? 0.17 : 0)))
            .scaleEffect(focused ? 1.04 : 1)
            .shadow(color: .black.opacity(focused ? 0.45 : 0), radius: 16, y: 8)
            .animation(.easeOut(duration: 0.15), value: focused)
            .focusEffectDisabled()
    }
}

private struct WatchingSettings: View {
    @AppStorage(EpisodeOrder.newestKey) private var newest = EpisodeOrder.Newest.long
    @AppStorage(EpisodeOrder.longKey) private var long = EpisodeOrder().long
    @AppStorage("offerLiveFromStart") private var offerLiveFromStart = false
    @State private var uhd = UHDIdentityVault.isConfigured
    private func title(_ choice: EpisodeOrder.Newest) -> String {
        switch choice {
        case .long: return "Long series"
        case .all: return "All shows"
        case .off: return "Off"
        }
    }
    private var note: String {
        switch newest {
        case .long: return "Programmes with a long series list their newest episode first, to save scrolling. The rest start at Episode 1."
        case .all: return "Every series lists its newest episode first. A drama then shows its ending first, so titles can give it away."
        case .off: return "Every series starts at Episode 1."
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingHeading("Episodes")
            SettingLink("Newest episodes first", value: title(newest)) {
                SettingChoices(title: "Newest episodes first", note: "Soaps and programmes grouped by year, like Panorama, always list the newest first.",
                               choices: EpisodeOrder.Newest.allCases.map { (value: $0, title: title($0)) }, chosen: newest) { newest = $0 }
            }
            if newest == .long {
                SettingLink("Long series means", value: "\(long) or more episodes") {
                    SettingChoices(title: "Long series means", note: "A programme lists its newest episode first once any one of its series has this many.",
                                   choices: EpisodeOrder.lengths.map { (value: $0, title: "\($0) or more episodes") }, chosen: long) { long = $0 }
                }
            }
            SettingNote(note)
            SettingHeading("Live TV")
            SettingSwitch(title: "Offer to watch from the start", on: offerLiveFromStart) { offerLiveFromStart = $0 }
            SettingNote("Asks when you open a channel part-way through a programme. How far back you can go depends on the broadcaster.")
            SettingHeading("Picture")
            SettingLink("4K UHD", value: uhd ? "Connected" : "Not set up") { UHDPage() }
            SettingNote("Telly picks the best quality available by itself.")
        }.onAppear { uhd = UHDIdentityVault.isConfigured }
    }
}
private struct UHDPage: View {
    var body: some View { SettingPage(title: "4K UHD · TwinVine") { UHDSetupView().focusSection() } }
}

private struct NetworkSwitches: View {
    @ObservedObject private var networks = NetworkSettings.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingHeading("Show programmes and channels from")
            ForEach(NetworkSettings.all, id: \.self) { network in
                SettingSwitch(title: network.title, logo: network.logo, on: networks.isOn(network), available: networks.canTurnOff(network)) {
                    networks.set(network, on: $0)
                }.accessibilityIdentifier("network-" + network.rawValue)
            }
            if networks.hidden.count == NetworkSettings.all.count - 1 { SettingNote("At least one network has to stay on.") }
            SettingNote("Turning one off hides its programmes and channels everywhere in Telly and in the Top Shelf, for every profile except kids profiles. Saved programmes and Continue Watching stay.")
        }
    }
}

private struct ChannelSettings: View {
    @ObservedObject private var favourites = FavouriteChannels.shared
    @AppStorage("bbcOneRegion") private var bbcOne = "bbc_one_london"
    @AppStorage("bbcTwoRegion") private var bbcTwo = "bbc_two_england"
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingHeading("Favourites")
            SettingLink("Favourite channels", value: favourites.ids.isEmpty ? "None" : "\(favourites.ids.count) chosen") {
                FavouriteChannelsView(channels: FavouriteChannelsView.knownChannels)
            }
            SettingHeading("Your region")
            region("BBC One region", RegionalChannels.bbcOne, $bbcOne)
            region("BBC Two version", RegionalChannels.bbcTwo, $bbcTwo)
        }
    }
    private func region(_ title: String, _ choices: [RegionalChannelChoice], _ chosen: Binding<String>) -> some View {
        SettingLink(title, value: choices.first { $0.id == chosen.wrappedValue }?.title ?? "") {
            SettingChoices(title: title, choices: choices.map { (value: $0.id, title: $0.title) }, chosen: chosen.wrappedValue, columns: 2) { chosen.wrappedValue = $0 }
        }
    }
}

private struct AccountSettings: View {
    @ObservedObject private var itv = ITVAccountModel.shared
    @ObservedObject private var channel5 = Channel5AccountModel.shared
    @ObservedObject private var u = UAccountModel.shared
    private func value(_ signedIn: Bool) -> String { signedIn ? "Signed in" : "Not signed in" }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingHeading("Sign in to watch")
            SettingLink("ITV", value: value(itv.signedIn)) { ITVAccountView() }
            SettingLink("Channel 5", value: value(channel5.signedIn)) { Channel5AccountView() }
            SettingLink("U", value: value(u.signedIn)) { UAccountView() }
            SettingNote("BBC and Channel 4 need no account.")
        }.task { await itv.reload(); await channel5.reload(); await u.reload() }
    }
}

private struct StorageSettings: View {
    let warning: String?
    @AppStorage(TellySyncSettings.urlKey) private var syncURL = ""
    @State private var used: Int?
    private func size(_ bytes: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingHeading("Between your Apple TVs")
            SettingLink("Household sync", value: syncURL.isEmpty ? "Off" : "On") { HouseholdSyncPage() }
            SettingHeading("On this Apple TV")
            Button {
                Task { await ProgrammeArtworkLoader.shared.clear(); used = await ProgrammeArtworkLoader.shared.used() }
            } label: {
                SettingLabel(title: "Clear saved pictures", value: used.map { "\(size($0)) of \(size(ProgrammeArtworkLoader.limit))" } ?? "", opens: false)
            }.buttonStyle(SettingRowStyle(available: used != 0)).disabled(used == 0)
            SettingNote("Programme pictures are kept so pages open faster. When space runs out, the ones not seen for longest go first.")
            if let warning { SettingNote(warning, colour: .orange) }
        }.task { used = await ProgrammeArtworkLoader.shared.used() }
    }
}
private struct HouseholdSyncPage: View {
    @ObservedObject private var profiles = ProfileStore.shared
    @AppStorage(TellySyncSettings.urlKey) private var url = ""
    @AppStorage(TellySyncSettings.secretKey) private var key = ""
    @State private var status = ""
    var body: some View {
        SettingPage(title: "Household sync",
                    note: "Shares profiles, Continue Watching and Saved between your Apple TVs through a sync server you run, for example the Home Assistant AppDaemon app. Leave the URL empty to keep everything on this Apple TV.") {
            TextField("Server URL, e.g. http://homeassistant.local:5050/api/appdaemon/telly_history", text: $url).frame(width: 1200)
            SecureField("Key", text: $key).frame(width: 1200)
            Button { Task { status = await TellySyncClient.test() } } label: { SettingLabel(title: "Test connection", opens: false) }
                .buttonStyle(SettingRowStyle()).frame(width: 1200)
            if !status.isEmpty { SettingNote(status) }
        }
        .onChange(of: url) { _, _ in changed() }
        .onChange(of: key) { _, _ in changed() }
    }
    private func changed() {
        profiles.scheduleSync()
        NotificationCenter.default.post(name: ProfileStore.changed, object: nil)
    }
}

private struct AboutTelly: View {
    private func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "?" }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingHeading("About")
            Text("Telly \(info("CFBundleShortVersionString"))").font(.system(size: 29, weight: .medium))
            SettingNote("Independent TV player, not connected with the BBC, ITV, Channel 4, Channel 5 or U.")
            SettingNote("Some programme years and first-shown dates come from TVmaze (tvmaze.com), licensed CC BY-SA 4.0.")
        }
    }
}
