// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import AVKit
import CryptoKit

private enum TellyTab: String, CaseIterable { case home = "Home", browse = "Browse", search = "Search", live = "Channels", saved = "Saved", settings = "Settings" }
private extension TellyTab {
    var symbol: String {
        switch self {
        case .home: return "house"
        case .browse: return "square.grid.2x2"
        case .search: return "magnifyingglass"
        case .live: return "play.tv"
        case .saved: return "bookmark"
        case .settings: return "gearshape"
        }
    }
}
/// Height of the top bar; screens start below it.
let tellyHeaderHeight: CGFloat = 132
/// The artwork shown full-screen behind everything, top bar included. The screen that last appeared owns it,
/// and only its owner clears it, so going back to Home restores Home's artwork in either order of events.
@MainActor final class TellyBackdropModel: ObservableObject {
    @Published private(set) var url: URL?
    /// Darkened almost out of sight, behind a programme page's episodes.
    @Published private(set) var dimmed = false
    /// Also fetch the artwork at the size of the screen; the card-sized one shows until it arrives.
    @Published private(set) var fullSize = false
    private var owner: UUID?
    func show(_ url: URL?, dimmed: Bool, fullSize: Bool, by id: UUID) { owner = id; self.url = url; self.dimmed = dimmed; self.fullSize = fullSize }
    func clear(by id: UUID) { if owner == id { owner = nil; url = nil; dimmed = false; fullSize = false } }
}
private struct TellyBackdropKey: EnvironmentKey { static let defaultValue: TellyBackdropModel? = nil }
extension EnvironmentValues {
    /// Present inside the main tabs; screens shown elsewhere simply have no full-screen artwork.
    var tellyBackdrop: TellyBackdropModel? {
        get { self[TellyBackdropKey.self] }
        set { self[TellyBackdropKey.self] = newValue }
    }
}
extension View {
    /// Shows this artwork behind the whole app while the view is on screen.
    func tellyBackdrop(_ url: URL?, model: TellyBackdropModel?, id: UUID, dimmed: Bool = false, fullSize: Bool = false) -> some View {
        onAppear { model?.show(url, dimmed: dimmed, fullSize: fullSize, by: id) }
            .onChange(of: url) { _, value in model?.show(value, dimmed: dimmed, fullSize: fullSize, by: id) }
            .onChange(of: dimmed) { _, value in model?.show(url, dimmed: value, fullSize: fullSize, by: id) }
            .onDisappear { model?.clear(by: id) }
    }
}
struct HomeView: View {
    @StateObject private var catalogue = CatalogueStore()
    @StateObject private var index = CatalogueIndexStore()
    @StateObject private var library = Library()
    @StateObject private var history = WatchHistory()
    /// Plays what is chosen from Continue Watching.
    @StateObject private var resume = EpisodePlayer()
    @State private var liveLaunch: LiveLaunch?
    @State private var tab = TellyTab.home
    @State private var navigationRevision = 0
    /// The tab whose first page is on screen; nil while a programme or category is open over it.
    @State private var firstPage: String?
    private var stackID: String { "\(tab.rawValue)-\(navigationRevision)" }
    private var pageOpen: Bool { firstPage != stackID }
    @FocusState private var focusedTab: TellyTab?
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var profiles = ProfileStore.shared
    @State private var showProfilePicker = ProfileStore.shared.pickerRequired
    /// A programme chosen from the Top Shelf.
    @State private var shelfShow: CatalogueShow?
    /// Artwork the current screen wants full-screen behind the top bar (Home's featured programme, a programme page).
    @StateObject private var backdrop = TellyBackdropModel()
    /// Kids profiles see Home, Live and Saved only.
    private var visibleTabs: [TellyTab] { TellyTab.allCases.filter { !profiles.kidsMode || [.home, .live, .saved].contains($0) } }
    /// Current person, after the tabs (only with 2+ profiles); opens the Who's watching picker.
    @ViewBuilder private var profileTab: some View {
        if profiles.profiles.count > 1 {
            Button { profiles.pickerRequired = false; showProfilePicker = true } label: {
                HStack(spacing: 12) {
                    Text(String(profiles.currentProfile.name.prefix(1)).uppercased()).font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white).frame(width: 50, height: 50).background(Circle().fill(TellyColour.blue))
                    Text(profiles.currentProfile.name)
                }
            }.buttonStyle(ProfilePillStyle()).accessibilityLabel("Profile \(profiles.currentProfile.name). Select to switch profile.")
        }
    }
    /// Logo on the left, the tabs in a frosted-glass capsule in the middle, the profile on the right.
    private var header: some View {
        ZStack {
            HStack { TellyHeaderLogo(); Spacer(minLength: 0); profileTab }
            HStack(spacing: 6) {
                ForEach(visibleTabs,id:\.self) { value in
                    TellyTabButton(tab:value,selection:$tab,focus:$focusedTab) {
                        // Or the new tab would open with the programme chosen from the Top Shelf still over it.
                        shelfShow = nil
                        // Choosing the tab already open closes any page open over it; Home and Browse also start afresh.
                        if value == tab && (value == .home || value == .browse || pageOpen) { showFirstPage() }
                        tab = value
                    }
                }
            }.padding(8)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 1) }
        }.focusSection()
        .padding(.horizontal, 64).padding(.top, 34).frame(height: tellyHeaderHeight, alignment: .top)
    }
    private func showFirstPage() {
        // A channel opened from the Top Shelf would otherwise start again.
        shelfShow = nil; liveLaunch = nil
        navigationRevision &+= 1
    }
    /// Back from any other tab's first page. A second Back, from Home, leaves Telly.
    private func goHome() {
        shelfShow = nil
        tab = .home; focusedTab = .home
    }
    /// Back from the top bar: first to the list a page was opened from, then Home.
    private func backFromHeader() {
        if pageOpen { showFirstPage(); focusedTab = tab } else { goHome() }
    }
    var body: some View {
        let stack = stackID   // a page that is going away must still know its own name
        return ZStack(alignment: .top) {
            TellyBackdrop()
            if let url = backdrop.url { HomeHeroBackdrop(url: url, fullSize: backdrop.fullSize) }
            TellyBackdrop.base.opacity(backdrop.dimmed ? 0.86 : 0).ignoresSafeArea()
                .animation(.easeOut(duration: 0.3), value: backdrop.dimmed)
            VStack(spacing: 0) {
            header.modifier(HeaderBack(player: resume, goBack: tab == .home && !pageOpen ? nil : backFromHeader))
            NavigationStack {
                Group {
                switch tab {
                case .home:
                    if profiles.kidsMode { KidsHomeView(catalogue: catalogue, library: library, player: resume) }
                    else { DiscoveryHome(catalogue: catalogue, library: library, player: resume) }
                case .browse: BrowseView(catalogue: catalogue, library: library, index: index)
                case .search: CatalogueSearchView(index: index, catalogue: catalogue, library: library)
                case .live: LiveView(launch: liveLaunch)
                case .saved: SavedProgrammes(catalogue: catalogue, library: library)
                case .settings: SettingsView(catalogue: catalogue, topBarFocused: focusedTab != nil)
                }
                }
                // Here, inside the stack, so that pages opened from this one keep their own Back.
                .onExitCommand(perform: tab == .home ? nil : goHome)
                .onAppear { firstPage = stack }
                .onDisappear { if firstPage == stack { firstPage = nil } }
                .navigationDestination(item: $shelfShow) { CatalogueShowView(show: $0, catalogue: catalogue, library: library) }
            }.id(stack)
            }
        }.environmentObject(history).environment(\.tellyBackdrop, backdrop).tint(Color(white: 0.75)).defaultFocus($focusedTab, .home)
        .onChange(of: profiles.current) { _, _ in if !visibleTabs.contains(tab) { tab = .home } }
        .onChange(of: profiles.kidsMode) { _, _ in if !visibleTabs.contains(tab) { tab = .home } }
        .fullScreenCover(isPresented: $showProfilePicker) {
            WhoIsWatchingView(required: profiles.pickerRequired, dismiss: { showProfilePicker = false }) { id in
                profiles.select(id); profiles.pickerRequired = false; showProfilePicker = false
            }
        }
        .onOpenURL { url in
            if let link = ShelfLink(url) { openFromShelf(link); return }
            guard let id = LiveChannelLink.channelID(from: url) else { return }
            NotificationCenter.default.post(name: .tellyLaunchLive, object: nil)
            shelfShow = nil; liveLaunch = LiveLaunch(channelID: id); tab = .live
        }
        .task { await ProgrammeArtworkLoader.shared.trim() }
        .task { await catalogue.itv.refreshHome() }
        .task { await catalogue.channel4.refreshHome() }
        .task { await catalogue.channel5.refresh() }
        .task { await catalogue.u.refresh() }
        .task {
            catalogue.programmeOpened = { show, sourceID in Task { await index.record(show, replacingID: sourceID) } }
            await index.prepare(); await catalogue.boot()
        }
        // The home screen's posters are made while Telly is open, to be ready when it is left.
        .task(id: phase) {
            guard phase == .active else { return }
            while (try? await Task.sleep(nanoseconds: 5_000_000_000)) != nil {
                await TopShelfFeed.makePosters(records: history.records, saved: library.saved, kids: profiles.kidsMode)
            }
        }
        .task(id: "\(phase)-\(index.refreshRevision)") {
            if phase == .active { await index.maintain() }
        }
        // Restarts when something is saved, so it goes to the front; leaving the app ends it and returning resumes it.
        .task(id: "\(phase)-\(library.saved.map(\.id))-\(library.savedEpisodes.count)") {
            guard phase == .active else { return }
            do { try await Task.sleep(nanoseconds: 8_000_000_000) } catch { return }
            await prepareAirDates()
        }
        #if DEBUG
        .onAppear { if let value = ProcessInfo.processInfo.environment["TELLY_UI_TAB"], let selected = TellyTab.allCases.first(where: { $0.rawValue.lowercased() == value }) { tab = selected } }
        #endif
        .onChange(of: phase) { _, value in
            if value == .active { Task { await catalogue.refreshHome() } }
            else { TopShelfFeed.publish(records: history.records, saved: library.saved, kids: profiles.kidsMode) }
        }
    }
    private func openFromShelf(_ link: ShelfLink) {
        guard !showProfilePicker else { return }
        // Return to a fresh Home, closing a player or page left open, and let that finish before opening anything.
        NotificationCenter.default.post(name: .tellyLaunchLive, object: nil)
        shelfShow = nil; tab = .home; navigationRevision &+= 1
        Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            switch link {
            case .resume(let id): history.resumeRequest = id
            case .show(let id): shelfShow = TopShelfFeed.show(id)
            }
        }
    }
    /// Saved programmes, then what each network features, then every programme Telly knows about.
    private func prepareAirDates() async {
        let saved = library.saved + library.savedEpisodes.compactMap(\.show)
        let bbc = catalogue.home.map { $0.features.map(\.show) + $0.rows.flatMap(\.shows) } ?? []
        let featured = bbc + catalogue.itv.home.flatMap(\.shows) + catalogue.channel4.home + catalogue.channel5.home + catalogue.u.home
        let everything = index.snapshot.catalogue + catalogue.itv.knownShows + catalogue.channel4.knownShows + catalogue.channel5.knownShows + catalogue.u.knownShows
        // The guide is a few megabytes, so it is ready before a page asks for it.
        if !PlaybackActivity.active { _ = await TVGuide.shared.events() }
        await AirDateService.shared.prepare(saved: saved, then: featured + everything, paused: { await PlaybackActivity.active })
    }
}
/// The top bar is outside the pages, so tvOS would leave Telly on Back even with one open.
private struct HeaderBack: ViewModifier {
    let player: EpisodePlayer
    @ObservedObject private var playback: PlaybackModel
    let goBack: (() -> Void)?
    init(player: EpisodePlayer, goBack: (() -> Void)?) { self.player = player; playback = player.playback; self.goBack = goBack }
    func body(content: Content) -> some View {
        content.onExitCommand(perform: player.busy ? { player.cancel() } : goBack)
    }
}
private struct TellyTabButton: View {
    let tab: TellyTab
    @Binding var selection: TellyTab
    let focus: FocusState<TellyTab?>.Binding
    let action: () -> Void
    private var focused: Bool { focus.wrappedValue == tab }
    var body: some View {
        Button(action:action) {
            HStack(spacing: 10) { Image(systemName: tab.symbol).font(.system(size: 24, weight: .medium)); Text(tab.rawValue) }
                .font(.system(size: 27, weight: .medium))
                .padding(.horizontal, 26).frame(height: 62)
                .foregroundStyle(focused ? Color.black : selection == tab ? Color.white : Color.white.opacity(0.72))
                .background { Capsule().fill(focused ? Color.white : selection == tab ? Color.white.opacity(0.16) : Color.clear) }
                .scaleEffect(focused ? 1.06 : 1)
                .shadow(color: .black.opacity(focused ? 0.4 : 0), radius: 14, y: 6)
                .animation(.easeOut(duration: 0.15), value: focused)
        }.buttonStyle(TellyTabStyle()).focused(focus, equals: tab).focusEffectDisabled()
            .accessibilityAddTraits(selection == tab ? .isSelected : [])
    }
}
private struct TellyTabStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.7 : 1) }
}
/// Fades in over the card-sized picture once it has loaded, and shows nothing if it can't.
private struct FullSizeArtwork: View {
    let url: URL
    @State private var bitmap: UIImage?
    var body: some View {
        // The clear view gives the picture the size it has to fill.
        Color.clear.overlay { if let bitmap { Image(uiImage: bitmap).resizable().scaledToFill().transition(.opacity) } }
            .task(id: url) {
                bitmap = nil
                guard let image = try? await ProgrammeArtworkLoader.shared.image(url, maxPixels: 1920), !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.3)) { bitmap = image }
            }
    }
}
/// The featured programme's artwork, full screen behind the top bar, fading into the background on the left and below.
private struct HomeHeroBackdrop: View {
    let url: URL?
    var fullSize = false
    var body: some View {
        GeometryReader { geometry in
            AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                .overlay { if fullSize, let url { FullSizeArtwork(url: ArtworkSize.screen(url)) } }
                .frame(width: geometry.size.width, height: geometry.size.height * 0.92).clipped()
                .overlay {
                    LinearGradient(stops: [.init(color: TellyBackdrop.base.opacity(0.97), location: 0), .init(color: TellyBackdrop.base.opacity(0.85), location: 0.3), .init(color: TellyBackdrop.base.opacity(0.45), location: 0.55), .init(color: .clear, location: 0.8)], startPoint: .leading, endPoint: .trailing)
                }
                .overlay {
                    LinearGradient(colors: [TellyBackdrop.base.opacity(0.6), .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.25))
                }
                .overlay {
                    LinearGradient(stops: [.init(color: .clear, location: 0.45), .init(color: TellyBackdrop.base, location: 1)], startPoint: .top, endPoint: .bottom)
                }
                .animation(.easeInOut(duration: 0.4), value: url)
        }.ignoresSafeArea()
    }
}
/// Large rounded button for the Home hero: frosted until focused, then white.
struct TellyHeroButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { TellyHeroButtonSurface(content: configuration.label, pressed: configuration.isPressed) }
}
private struct TellyHeroButtonSurface<Content: View>: View {
    let content: Content
    let pressed: Bool
    @Environment(\.isFocused) private var focused
    var body: some View {
        content.font(.system(size: 25, weight: .medium))
            .padding(.horizontal, 32).frame(height: 64)
            .foregroundStyle(focused ? Color.black : Color.white)
            .background { RoundedRectangle(cornerRadius: 20, style: .continuous).fill(focused ? AnyShapeStyle(Color.white) : AnyShapeStyle(.ultraThinMaterial)) }
            .scaleEffect(pressed ? 0.98 : focused ? 1.06 : 1)
            .shadow(color: .black.opacity(focused ? 0.5 : 0), radius: 18, y: 8)
            .animation(.easeOut(duration: 0.15), value: focused)
            .focusEffectDisabled()
    }
}
private struct BannerRotationKey: Hashable { let index: Int; let count: Int; let paused: Bool }
@MainActor final class HomeState: ObservableObject { @Published var banner = 0 }
struct DiscoveryHome: View {
    @ObservedObject var catalogue: CatalogueStore
    @ObservedObject var library: Library
    let player: EpisodePlayer
    @Environment(\.tellyBackdrop) private var backdrop
    @State private var backdropID = UUID()
    @StateObject private var state = HomeState()
    @StateObject private var featured = UnifiedFeaturedStore()
    @ObservedObject private var networks = NetworkSettings.shared
    @State private var bannerFeatures: [HomeFeature] = []
    @State private var pendingFeatures: [HomeFeature]?
    @Environment(\.scenePhase) private var phase
    @FocusState private var bannerFocused: Bool
    @FocusState private var focusedCard: String?
    @State private var visible = false
    @State private var years = [String: String]()
    private var rotationKey: BannerRotationKey {
        BannerRotationKey(index: state.banner, count: bannerFeatures.count, paused: !visible || bannerFocused || phase != .active)
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                if let error = catalogue.error { Text(error).foregroundStyle(.orange).font(.tellyBody) }
                if !bannerFeatures.isEmpty {
                    let index = min(state.banner, bannerFeatures.count - 1)
                    let feature = bannerFeatures[index]
                    VStack(alignment: .leading, spacing: 18) {
                        Text("Featured").font(.system(size: 20, weight: .semibold)).tracking(5).textCase(.uppercase).foregroundStyle(TellyColour.blue)
                        Text(feature.headline).font(.system(size: 60, weight: .bold)).tracking(-0.5).lineLimit(2).minimumScaleFactor(0.7)
                            .shadow(color: .black.opacity(0.5), radius: 12)
                        HStack(spacing: 14) {
                            ProviderBadge(provider: feature.show.provider, subdued: true)
                            if let years = years[feature.show.id] { Text(years).font(.tellyCaption).foregroundStyle(.secondary) }
                        }
                        Text(feature.synopsis).font(.tellyBody).lineSpacing(4).foregroundStyle(.white.opacity(0.86)).lineLimit(2)
                            .frame(maxWidth: 1000, alignment: .leading)
                        NavigationLink { CatalogueShowView(show: feature.show, catalogue: catalogue, library: library) } label: {
                            Label("Explore programme", systemImage: "play.fill")
                        }.buttonStyle(TellyHeroButtonStyle()).focused($bannerFocused).padding(.top, 14)
                        .onMoveCommand { direction in
                            guard bannerFocused else { return }
                            switch direction {
                            case .left: advanceBanner(by: -1)
                            case .right: advanceBanner(by: 1)
                            default: break
                            }
                        }
                        .accessibilityAdjustableAction { direction in
                            switch direction {
                            case .increment: advanceBanner(by: 1)
                            case .decrement: advanceBanner(by: -1)
                            @unknown default: break
                            }
                        }
                        if bannerFeatures.count > 1 {
                            HStack(spacing: 10) {
                                ForEach(bannerFeatures.indices, id: \.self) { i in
                                    Capsule().fill(.white.opacity(i == index ? 1 : 0.35)).frame(width: i == index ? 36 : 12, height: 12)
                                }
                            }.padding(.top, 18).accessibilityHidden(true)
                        }
                    }.frame(maxWidth: .infinity, minHeight: 520, alignment: .bottomLeading)
                    .transaction { $0.animation = nil }   // swap the text at once; only the artwork fades
                    .task(id: feature.show.id) { if let found = await AirDateService.shared.years(feature.show) { years[feature.show.id] = found } }
                    .padding(.bottom, 40)
                }
                ContinueWatchingRow(catalogue: catalogue, player: player)
                MixedHomepageRows(catalogue:catalogue,library:library,focus:$focusedCard)
                if catalogue.home == nil && !catalogue.loading { Button("Retry homepage") { Task { await catalogue.refreshHome() } } }
            }.padding(.horizontal, 80).padding(.vertical, 26)
        }.scrollClipDisabled()
        .tellyBackdrop(bannerFeatures.isEmpty ? nil : bannerFeatures[min(state.banner, bannerFeatures.count - 1)].image, model: backdrop, id: backdropID, fullSize: true)
        // Fetched ahead, so that each banner is sharp from the moment it comes round.
        .task(id: bannerFeatures.compactMap(\.image)) {
            for url in bannerFeatures.compactMap(\.image) where !Task.isCancelled {
                _ = try? await ProgrammeArtworkLoader.shared.image(ArtworkSize.screen(url), maxPixels: 1920)
            }
        }
        .onAppear { visible = true; featured.seed(catalogue) }
        .task { await featured.refresh(catalogue) }
        .onReceive(catalogue.$home) { featured.update(.bbc,$0?.features ?? []) }
        .onReceive(catalogue.itv.$home) { featured.itv($0) }
        .onReceive(catalogue.channel4.$home) { _ in featured.seed(catalogue) }
        .onReceive(catalogue.channel5.$knownShows) { _ in featured.seed(catalogue) }
        .onReceive(catalogue.u.$knownShows) { _ in featured.seed(catalogue) }
        .onReceive(featured.$features) { values in
            TopShelfFeed.featured = values
            if bannerFocused { pendingFeatures = values } else { applyFeatures(values) }
        }
        .onChange(of:bannerFocused) { _,focused in
            if !focused, let values = pendingFeatures { pendingFeatures = nil; applyFeatures(values) }
        }
        .task(id: phase) {
            #if DEBUG
            guard phase == .active else { return }
            do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
            if ProcessInfo.processInfo.environment["TELLY_UI_PREVIEW"] == "cards" { focusedCard = "bbc:preview:preview-0" }
            if ProcessInfo.processInfo.environment["TELLY_UI_PREVIEW"] == "banner-focused" { bannerFocused = true }
            #endif
        }
        .onDisappear { visible = false }
        .onChange(of: rotationKey) { _, _ in recordBannerValidation() }
        .task(id: rotationKey) {
            guard !rotationKey.paused, rotationKey.count > 1 else { return }
            do { try await Task.sleep(nanoseconds: 8_000_000_000) } catch { return }
            guard !Task.isCancelled, visible, !bannerFocused, phase == .active else { return }
            withAnimation(.easeInOut(duration: 0.4)) { state.banner = (state.banner + 1) % rotationKey.count }
        }
        .episodePlayer(player, library: library, catalogue: catalogue, errorsExpire: true)
    }
    private func applyFeatures(_ values: [HomeFeature]) {
        let values = values.filter { networks.isOn($0.show.provider) }
        let current = bannerFeatures.indices.contains(state.banner) ? bannerFeatures[state.banner].id : nil
        bannerFeatures = values
        state.banner = current.flatMap { id in values.firstIndex { $0.id == id } } ?? 0
    }
    private func advanceBanner(by offset: Int) {
        let count = bannerFeatures.count
        guard count > 1 else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            state.banner = (min(state.banner, count - 1) + offset + count) % count
        }
    }
    private func recordBannerValidation() {
        #if DEBUG
        guard ProcessInfo.processInfo.environment["TELLY_UI_PREVIEW"] != nil else { return }
        let values: [String: Any] = ["index": state.banner, "count": rotationKey.count, "focused": bannerFocused, "visible": visible, "active": phase == .active, "timestamp": Date().timeIntervalSince1970]
        let output = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("UI-validation.json")
        if let data = try? JSONSerialization.data(withJSONObject: values) { try? data.write(to: output, options: .atomic) }
        #endif
    }

}
private struct MixedHomepageRows: View {
    @ObservedObject var catalogue: CatalogueStore
    @ObservedObject var library: Library
    let focus: FocusState<String?>.Binding
    @ObservedObject private var itv: ITVCatalogueStore
    @ObservedObject private var channel4: Channel4CatalogueStore
    @ObservedObject private var channel5: Channel5CatalogueStore
    @ObservedObject private var u: UCatalogueStore
    @ObservedObject private var networks = NetworkSettings.shared
    @State private var rows: [HomepageRail] = []
    @State private var rebuildScheduled = false
    init(catalogue: CatalogueStore,library: Library,focus: FocusState<String?>.Binding) {
        self.catalogue = catalogue; self.library = library; self.focus = focus
        self.itv = catalogue.itv; self.channel4 = catalogue.channel4
        self.channel5 = catalogue.channel5; self.u = catalogue.u
    }
    private func rebuild() {
        rows = HomepageRows.make(bbc:catalogue.home?.rows ?? [],itv:itv.home,
            channel4:channel4.home,channel4All:channel4.knownShows,
            channel5:channel5.home,channel5All:channel5.knownShows,u:u.home,uAll:u.knownShows)
            .filter { networks.isOn($0.provider) }
    }
    // Published properties notify before assignment. Read the completed catalogue
    // update on the next actor turn, never recalculate genre lists on focus moves.
    private func scheduleRebuild() {
        guard !rebuildScheduled else { return }
        rebuildScheduled = true
        Task { @MainActor in
            await Task.yield()
            rebuild(); rebuildScheduled = false
        }
    }
    var body: some View {
        LazyVStack(alignment:.leading,spacing:34) {
            ForEach(rows) { row in
                VStack(alignment:.leading,spacing:18) {
                    HStack {
                        HomepageNetworkHeading(provider:row.provider,title:row.title)
                        Spacer()
                        if let path = row.more {
                            NavigationLink("View all") { ITVCollectionView(title:row.title,path:path,catalogue:catalogue,library:library) }
                        }
                    }
                    if row.provider == .itv, row.id == rows.first(where:{ $0.provider == .itv })?.id, let warning = itv.warning {
                        Text(warning).font(.tellyBody).foregroundStyle(.secondary)
                    }
                    ScrollView(.horizontal) {
                        LazyHStack(spacing:28) {
                            ForEach(row.shows) { show in
                                NavigationLink { CatalogueShowView(show:show,catalogue:catalogue,library:library) } label: {
                                    HomeProgrammeCard(show:show,poster:row.posters).frame(width:row.posters ? 260 : 330)
                                }.buttonStyle(ProgrammeCardStyle()).focused(focus,equals:"\(row.id):\(show.id)")
                            }
                        }.padding(.vertical,30).padding(.horizontal,24)
                    }.scrollClipDisabled().padding(.horizontal,-24)
                }
            }
        }.onAppear { rebuild() }
        .onReceive(catalogue.$home) { _ in scheduleRebuild() }
        .onReceive(itv.$home) { _ in scheduleRebuild() }
        .onReceive(channel4.$home) { _ in scheduleRebuild() }
        .onReceive(channel5.$knownShows) { _ in scheduleRebuild() }
        .onReceive(u.$knownShows) { _ in scheduleRebuild() }
    }
}

struct BrowseView: View {
    @ObservedObject var catalogue: CatalogueStore
    @ObservedObject var library: Library
    @ObservedObject var index: CatalogueIndexStore
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                Text("Browse programmes").font(.tellyTitle)
                UnifiedCategoriesGrid(catalogue: catalogue, itv: catalogue.itv, library: library, index: index)
                Text("Choose a category. Programme listings load one page at a time; episodes load when you open a programme.")
                    .font(.tellyBody).foregroundStyle(.secondary)
            }.padding(60)
        }
    }
}
struct ProgrammePage: View {
    let title: String
    let category: String?
    let letter: String?
    @ObservedObject var catalogue: CatalogueStore
    @ObservedObject var library: Library
    @StateObject private var page = ContinuousCatalogueStore()
    @Environment(\.dismiss) private var dismiss
    @AppStorage(CategorySortOrder.preferenceKey) private var sortRaw = CategorySortOrder.alphabetical.rawValue
    private var sortOrder: CategorySortOrder { category == nil ? .alphabetical : CategorySortOrder(rawValue:sortRaw) ?? .alphabetical }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.tellyTitle)
                    Spacer()
                    if category != nil { CategorySortToggle() }
                    if page.count > 0 {Text("\(page.count) programmes").font(.tellyBody).foregroundStyle(.secondary)}
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 330), spacing: 28)], spacing: 30) {
                    ForEach(Array(CategorySorting.sorted(page.shows,by:sortOrder,cached:catalogue.categoryDates).enumerated()), id: \.element.id) { position, show in
                        NavigationLink { CatalogueShowView(show: show, catalogue: catalogue, library: library) } label: { ShowCard(show: show) }.buttonStyle(ProgrammeCardStyle())
                            .task {if position >= page.shows.count-6 {await page.next(category:category,letter:letter,sort:sortOrder)}}
                    }
                }
                if let error = page.error {
                    Text(error).font(.tellyBody).foregroundStyle(.orange)
                    Button("Retry") {Task {await page.next(category:category,letter:letter,sort:sortOrder)}}
                }
            }.padding(60)
        }
        .task(id:sortOrder) { page.reset(); await page.next(category:category,letter:letter,sort:sortOrder) }
        .onExitCommand { dismiss() }
    }
}
/// Give the image a finite proposal before scaledToFill; intrinsic artwork sizes
/// must never determine a row's card width or its focus outline.
struct ProgrammeThumbnail: View {
    let url: URL?
    let uhd: Bool
    var hdr = false
    var provider: ContentProvider = .bbc
    var fallback: URL? = nil
    var body: some View {
        Color.clear.aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                GeometryReader { geometry in
                    ProgrammeArtwork(url: url, fallback: fallback).frame(width: geometry.size.width, height: geometry.size.height).clipped()
                }
            }.clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .topTrailing) { if uhd { UHDListedBadge(hdr: hdr).padding(10) } }
    }
}
struct ProgrammeArtwork: View {
    let url: URL?
    var fit = false
    var fallback: URL? = nil
    @State private var usingFallback = false
    @State private var bitmap: UIImage?
    var body: some View {
        Group {
            if let bitmap { Image(uiImage: bitmap).resizable().aspectRatio(contentMode: fit || usingFallback ? .fit : .fill).padding(usingFallback ? 42 : 0) }
            else { Rectangle().fill(.gray.opacity(0.15)).overlay(Image(systemName: "play.tv").font(.largeTitle)) }
        }.task(id: [url, fallback]) {
            bitmap = nil; usingFallback = false
            for candidate in [url, fallback].compactMap({ $0 }) {
                do {
                    let image = try await ProgrammeArtworkLoader.shared.image(candidate)
                    try Task.checkCancellation()
                    usingFallback = candidate != url; bitmap = image; return
                } catch { if Task.isCancelled { return } }
            }
        }
    }
}
struct ProgrammeCardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { ProgrammeCardSurface(content: configuration.label, pressed: configuration.isPressed) }
}
private struct ProgrammeCardSurface<Content: View>: View {
    let content: Content
    let pressed: Bool
    @Environment(\.isFocused) private var focused
    var body: some View {
        content
            // tvOS-style lift: the focused card grows and casts a deep shadow; no outline.
            .background(focused ? Color.white.opacity(0.14) : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .scaleEffect(pressed ? 0.98 : focused ? 1.08 : 1)
            .shadow(color: .black.opacity(focused ? 0.6 : 0), radius: 28, y: 18)
            .animation(.easeOut(duration: 0.15), value: focused)
            .focusEffectDisabled().zIndex(focused ? 1 : 0)
    }
}
struct ShowCard: View {
    let show: CatalogueShow
    @State private var years: String?
    /// The years a series ran or a film's year. Paid programmes say so instead, as they can't be played here.
    private var facts: String {
        if show.premium == true { return show.provider == .channel4 ? "Channel 4+" : "ITV Premium" }
        return (show.singleEpisode ? show.episodes.first.flatMap { AirDate.short($0.programme) } ?? show.productionYear.map(String.init) : years) ?? ""
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ProgrammeThumbnail(url: show.image, uhd: show.uhdListed == true, hdr: show.hdrListed == true, provider: show.provider)
            // Room for two lines whatever the title, so the years line up along a row.
            Text(show.title).font(.tellyCard).lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 64, maxHeight: 64, alignment: .topLeading).padding(.top, 14)
            HStack {
                Text(facts).font(.tellyCaption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 12)
                ProviderBadge(provider: show.provider, subdued: true)
            }.frame(minHeight: 40).padding(.top, 6)
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .task(id: show.id) {
            years = nil
            // Cards that only flash past while scrolling don't ask.
            do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
            let found = await AirDateService.shared.years(show, card: true)
            if !Task.isCancelled { years = found }
        }
    }
}
/// Every shared programme card uses this destination, including Saved and Search.
struct CatalogueShowView: View {
    let show: CatalogueShow
    @ObservedObject var catalogue: CatalogueStore
    @ObservedObject var library: Library
    var preferUHDSeries = false
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        if let path = ITVCatalogueAPI.collectionPath(show) {
            ITVCollectionView(title: show.title, path: path, catalogue: catalogue, library: library)
        } else {
            ProgrammeDetailsView(show: show, catalogue: catalogue, library: library, preferUHDSeries: preferUHDSeries)
                .onExitCommand { dismiss() }   // back to the list it was opened from, never past it to Home
        }
    }
}
struct SavedProgrammes: View {
    @EnvironmentObject private var history: WatchHistory
    @ObservedObject var catalogue: CatalogueStore
    @ObservedObject var library: Library
    @StateObject private var player = EpisodePlayer()
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if let warning = library.migrationWarning { Text(warning).font(.tellyBody).foregroundStyle(.orange) }
                if library.saved.isEmpty && library.savedEpisodes.isEmpty { Text("Nothing saved yet. Use Save on a programme's page to follow all of its series here, or Save episode to keep just one.").font(.tellyBody).foregroundStyle(.secondary) }
                if !library.savedEpisodes.isEmpty {
                    Text("Episodes").font(.tellyHeading)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 330))], spacing: 30) {
                        ForEach(library.savedEpisodes) { episode in
                            Button { player.play(episode.programme, show: episode.show, history: history, catalogue: catalogue) } label: {
                                ProgrammeCard(programme: episode.programme, progress: history.progress(for: episode.id), showTitle: episode.show?.title ?? episode.programme.showTitle ?? episode.programme.title)
                            }.buttonStyle(ProgrammeCardStyle())
                                .contextMenu { EpisodeMenu(programme: episode.programme, show: episode.show, player: player, history: history, library: library, catalogue: catalogue) }
                                .accessibilityIdentifier("saved-episode-" + episode.id)
                        }
                    }.focusSection()
                }
                if !library.saved.isEmpty {
                    Text("Programmes").font(.tellyHeading)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 330))], spacing: 30) {
                        ForEach(library.saved) { show in
                            NavigationLink { CatalogueShowView(show: show, catalogue: catalogue, library: library) } label: { ShowCard(show: show) }.buttonStyle(ProgrammeCardStyle())
                                .contextMenu { Button("Remove from Saved") { library.remove(show) } }
                        }
                    }.focusSection()   // a short row is still reached from any tab or column above
                }
            }.padding(60)
        }.task { await library.migrate(); await library.refreshArtwork() }
        .episodePlayer(player, library: library, catalogue: catalogue)
    }
}
/// A saved episode's full description opens at once from what was stored; its programme then loads so the latest
/// episode details and the next episode are available, as they are from the programme's own page.
struct SavedEpisodeView: View {
    let saved: SavedEpisode
    @ObservedObject var catalogue: CatalogueStore
    @ObservedObject var library: Library
    @State private var loaded: CatalogueShow?
    private var programme: Programme { loaded?.episodes.first { $0.id == saved.id }?.programme ?? saved.programme }
    var body: some View {
        DetailView(programme: programme, show: loaded ?? saved.show, library: library)
            .task {
                guard let show = saved.show, let opened = try? await catalogue.open(show) else { return }
                loaded = opened
                if let filled = await AirDateService.shared.filled(opened) { loaded = filled }
            }
    }
}
@MainActor final class LiveState: ObservableObject {
    @Published var bbc: [LiveChannel] = []
    @Published var itv: [LiveChannel] = ITVLiveAPI.seed()
    @Published var channel4: [LiveChannel] = Channel4CatalogueAPI.liveSeed
    @Published var channel4Error: String?
    @Published var channel5: [LiveChannel] = Channel5CatalogueAPI.liveSeed
    @Published var channel5Error: String?
    @Published var channel5Pairing = false
    @Published var bbcError: String?
    @Published var itvError: String?
    @Published var retry = 0
    @Published var playing = false
    @Published var pairing = false
    var selected: LiveChannel?
    var channels: [LiveChannel] { bbc + itv + channel4 + channel5 }
    func refreshBBC() async {
        do {
            let api = DiscoveryAPI()
            let list = bbc.isEmpty ? try await api.channels() : bbc
            let fresh = await api.nowPlaying(list); try Task.checkCancellation()
            bbc = fresh; bbcError = nil
        } catch {
            if !Task.isCancelled { bbcError = "BBC live listings could not be refreshed. Please retry." }
        }
    }
    func refreshChannel5() async {
        do {
            let list = try await Channel5CatalogueAPI().live()
            try Task.checkCancellation(); channel5 = list; channel5Error = nil
        } catch { if !Task.isCancelled { channel5Error = "Channel 5 live listings could not refresh. Showing available channels." } }
    }
    func refreshChannel4() async {
        do {
            let channels = try await Channel4CatalogueAPI().live()
            try Task.checkCancellation(); channel4 = channels; channel4Error = nil
        } catch { if !Task.isCancelled { channel4Error = "Channel 4 live listings could not refresh. Showing the channel list." } }
    }
    func refreshITV() async {
        do {
            let fresh = try await ITVLiveAPI().channels(); try Task.checkCancellation()
            itv = fresh; itvError = nil
        } catch {
            if !Task.isCancelled {
                itv = itv.map { value in
                    var value = value
                    if let current = value.current, current.end <= Date() { value.current = nil }
                    return value
                }
                itvError = "ITV live listings could not be refreshed. Showing the available channel list."
            }
        }
    }
}
struct LiveView: View {
    var launch: LiveLaunch? = nil
    @Environment(\.scenePhase) private var phase
    @StateObject private var state = LiveState()
    @StateObject private var playback = PlaybackModel()
    @ObservedObject private var account = ITVAccountModel.shared
    @ObservedObject private var channel5Account = Channel5AccountModel.shared
    @State private var providerFilter: ContentProvider?
    @ObservedObject private var favourites = FavouriteChannels.shared
    @ObservedObject private var networks = NetworkSettings.shared
    @AppStorage("liveMode") private var liveMode = "Channels"
    @EnvironmentObject private var history: WatchHistory
    @AppStorage("offerLiveFromStart") private var offerFromStart = false
    @State private var askFromStart: LiveChannel?
    private func play(_ channel: LiveChannel, fromStart: Bool? = nil) {
        state.selected = channel
        if channel.provider == .channel5 && !channel5Account.signedIn { state.channel5Pairing = true }
        else if channel.provider == .itv && !account.signedIn { state.pairing = true }
        else if fromStart == nil, offerFromStart, let start = channel.current?.start, Date().timeIntervalSince(start) > 60 { askFromStart = channel }
        else { playback.startLive(channel, fromStart: fromStart ?? false) { state.playing = true } }
    }
    /// Channels of the networks that are on; kids profiles always get CBBC and CBeebies and nothing else.
    private var availableChannels: [LiveChannel] {
        state.channels.filter { ProfileStore.shared.kidsMode ? ["cbbc", "cbeebies"].contains($0.id) : networks.isOn($0.provider) }
    }
    private func shows(_ network: ContentProvider) -> Bool { networks.isOn(network) || ProfileStore.shared.kidsMode }
    /// The network button chosen, unless that network has since been turned off.
    private var activeFilter: ContentProvider? { providerFilter.flatMap { shows($0) ? $0 : nil } }
    private func channels(in section: LiveChannelSection) -> [LiveChannel] {
        LiveChannelOrder.sorted(availableChannels.filter {
            (activeFilter == nil || $0.provider == activeFilter) && LiveChannelOrder.section($0.id) == section
        },id: { $0.id },title: { $0.title })
    }
    var body: some View {
        liveBody
        .confirmationDialog(askFromStart.map { $0.current?.title ?? $0.title } ?? "",
                            isPresented: Binding(get: { askFromStart != nil }, set: { if !$0 { askFromStart = nil } }), titleVisibility: .visible) {
            if let channel = askFromStart {
                Button("Watch from the start" + (channel.current?.start.map { " (" + $0.formatted(date: .omitted, time: .shortened) + ")" } ?? "")) { play(channel, fromStart: true) }
                Button("Watch live") { play(channel, fromStart: false) }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
    /// Every live channel in Freeview listings order, then the regional extras, with the themed channels last. The
    /// network buttons then filter the guide. BBC One/Two follow the chosen region so the listings match what plays.
    private var guideChannels: [LiveChannel] {
        let all = LiveChannelOrder.sorted(availableChannels, id: { $0.id }, title: { $0.title })
            .map { $0.provider == .bbc ? RegionalChannels.resolve($0) : $0 }
        // Favourites first, in the profile's order.
        return favourites.ordered(all.filter { favourites.contains($0.id) }) { $0.id } + all.filter { !favourites.contains($0.id) }
    }
    private var liveBody: some View {
        Group {
            if liveMode == "Guide" {
                // The guide scrolls itself, keeping its programme panel in view.
                VStack(alignment: .leading, spacing: 24) {
                    HStack(spacing: 30) {
                        TellySegments(title: "Channels view", options: ["Channels", "Guide"], selection: $liveMode).frame(width: 460)
                        NetworkFilter(selection: $providerFilter)
                    }
                    if let error = playback.error { Text(error).font(.tellyBody).foregroundStyle(.orange) }
                    ChannelGuideView(channels: guideChannels, filter: activeFilter,
                                     additionalStreams: ProfileStore.shared.kidsMode || !networks.isOn(.bbc) || (activeFilter ?? .bbc) != .bbc ? [] : AdditionalLiveStream.all,
                                     playLive: { play($0) },
                                     playStream: { stream in playback.startAdditional(stream) { state.playing = true } },
                                     playEpisode: { programme in
                                         if ProfileStore.shared.kidsMode && !(programme.guidance ?? "").isEmpty {
                                             state.bbcError = "This programme isn't available on a kids profile."; return
                                         }
                                         playback.start(programme, history: history) { state.playing = true }
                                     })
                }.padding(.horizontal, 60).padding(.top, 24)
            } else {
                channelsGrid
            }
        }
        .task(id: "\(state.retry)-\(phase)-\(state.playing)-\(state.pairing)-\(state.channel5Pairing)") {
            guard phase == .active, !state.playing, !state.pairing, !state.channel5Pairing else { return }
            await account.reload(); await channel5Account.reload()
            while !Task.isCancelled {
                // Networks that are off aren't contacted.
                async let bbc: Void? = shows(.bbc) ? state.refreshBBC() : nil
                async let itv: Void? = shows(.itv) ? state.refreshITV() : nil
                async let channel4: Void? = shows(.channel4) ? state.refreshChannel4() : nil
                async let channel5: Void? = shows(.channel5) ? state.refreshChannel5() : nil
                _ = await (bbc, itv, channel4, channel5)
                do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
            }
        }.task(id: launch?.id) {
            guard let launch else { return }
            if ProfileStore.shared.kidsMode && !["cbbc", "cbeebies"].contains(launch.channelID) { return }
            do {
                try await Task.sleep(nanoseconds: 400_000_000)
                var channel = state.channels.first { $0.id == launch.channelID }
                if channel == nil, launch.channelID.hasPrefix("itv:") {
                    channel = ITVLiveAPI.seed().first { $0.id == launch.channelID }
                    if channel == nil { channel = try await ITVLiveAPI().channels().first { $0.id == launch.channelID } }
                }
                if channel == nil, launch.channelID.hasPrefix("c4:") { channel = Channel4CatalogueAPI.liveSeed.first { $0.id == launch.channelID } }
                if channel == nil, launch.channelID.hasPrefix("c5:") {
                    channel = Channel5CatalogueAPI.liveSeed.first { $0.id == launch.channelID }
                    if channel == nil { channel = try await Channel5CatalogueAPI().live().first { $0.id == launch.channelID } }
                }
                if channel == nil, let known = LiveShelfChannel.defaults.first(where: { $0.id == launch.channelID }) { channel = LiveChannel(id: known.id, title: known.title) }
                if channel == nil { channel = try await DiscoveryAPI().channels().first { $0.id == launch.channelID } }
                try Task.checkCancellation()
                guard let channel else { state.bbcError = "This channel is not currently available."; return }
                await account.reload(); await channel5Account.reload(); play(channel)
            } catch { if !Task.isCancelled { state.bbcError = error.localizedDescription } }
        }.onChange(of: playback.itvSignInRequired) { _, required in
            if required { Task { await account.reload(); state.pairing = true } }
        }.sheet(isPresented: $state.pairing, onDismiss: {
            if account.signedIn, let channel = state.selected, channel.provider == .itv {
                playback.startLive(channel) { state.playing = true }
            }
        }) { ITVAccountView() }
        .onChange(of: playback.channel5SignInRequired) { _, required in
            if required { Task { await channel5Account.reload(); state.channel5Pairing = true } }
        }.sheet(isPresented: $state.channel5Pairing, onDismiss: {
            if channel5Account.signedIn, let channel = state.selected, channel.provider == .channel5 { playback.startLive(channel) { state.playing = true } }
        }) { Channel5AccountView() }
        .fullScreenCover(isPresented: $state.playing, onDismiss: { if !playback.pictureInPictureActive { playback.stop() } }) {
            PlaybackScreen(model: playback, liveChannels: favourites.ids.isEmpty ? guideChannels : favourites.ordered(guideChannels.filter { favourites.contains($0.id) }) { $0.id }, switchChannel: { play($0, fromStart: false) }, restoreFromPictureInPicture: { completion in
                state.playing = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { completion(state.playing) }
            })
        }
        .modifier(LoadingBackAction(active: playback.loading) { playback.stop() })
        .onDisappear { if !state.playing && !playback.pictureInPictureActive { playback.stop() } }
    }
    /// A live channel; long-press to add it to or remove it from Favourites.
    private func channelCard(_ channel: LiveChannel) -> some View {
        Button { play(channel) } label: {
            VStack(alignment: .leading, spacing: 12) {
                LiveChannelPreview(channel: channel, active: phase == .active && !state.playing && !playback.loading && !playback.pictureInPictureActive, audioOnFocus: true)
                    .overlay(alignment: .topTrailing) {
                        if favourites.contains(channel.id) {
                            Image(systemName: "star.fill").font(.system(size: 22)).foregroundStyle(.yellow).padding(10)
                                .accessibilityLabel("Favourite")
                        }
                    }
                    .overlay(alignment: .bottomLeading) { TellyLiveBadge().padding(12) }
                HStack { Text(channel.title).font(.tellyCaption).foregroundStyle(.secondary).lineLimit(1); Spacer(); ProviderBadge(provider: channel.provider, subdued: true) }
                Text(channel.current?.title ?? channel.title).font(.tellyCard).lineLimit(1)
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    let fraction = channel.current.flatMap { current in
                        current.start.map { start in min(max(context.date.timeIntervalSince(start) / max(current.end.timeIntervalSince(start), 1), 0), 1) }
                    }
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.2))
                        if let fraction { GeometryReader { Capsule().fill(TellyColour.blue).frame(width: $0.size.width * fraction) } }
                    }.frame(height: 6).opacity(fraction == nil ? 0 : 1)
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(ProgrammeCardStyle()).disabled(playback.loading)
        .contextMenu {
            Button(favourites.contains(channel.id) ? "Remove from Favourites" : "Add to Favourites",
                   systemImage: favourites.contains(channel.id) ? "star.slash" : "star") { favourites.toggle(channel.id) }
        }
    }
    private var channelsGrid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                HStack(spacing: 30) {
                    TellySegments(title: "Channels view", options: ["Channels", "Guide"], selection: $liveMode).frame(width: 460)
                    NetworkFilter(selection: $providerFilter)
                }
                let errors = [(ContentProvider.bbc, state.bbcError), (.itv, state.itvError), (.channel4, state.channel4Error), (.channel5, state.channel5Error)]
                    .compactMap { network, error in shows(network) ? error : nil }
                ForEach(errors, id: \.self) { Text($0).font(.tellyBody).foregroundStyle(.orange) }
                if !errors.isEmpty { Button("Retry channels") { state.retry += 1 } }
                if let error = playback.error { Text(error).font(.tellyBody).foregroundStyle(.orange) }
                let favouriteRow = favourites.ordered(LiveChannelSection.allCases.flatMap { channels(in: $0) }.filter { favourites.contains($0.id) }) { $0.id }
                if !favouriteRow.isEmpty {
                    Text("Favourites").font(.tellyHeading)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 34), count: 4), spacing: 34) {
                        ForEach(favouriteRow) { channel in channelCard(channel) }
                    }
                }
                ForEach(LiveChannelSection.allCases,id:\.self) { section in
                    let channels = channels(in:section)
                    if !channels.isEmpty {
                        if section == .itvThemed || section == .channel5Themed {
                            ProviderBadge(provider:section == .itvThemed ? .itv : .channel5,categoryHeading:true)
                                .accessibilityLabel(section.title).padding(.top,20)
                        } else if section == .additional {
                            Text(section.title).font(.tellyHeading).padding(.top,20)
                        }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 34), count: 4), spacing: 34) {
                    ForEach(channels) { channel in channelCard(channel) }
                }
                    }
                }
            }.padding(.horizontal, 80).padding(.vertical, 40)
        }.scrollClipDisabled()
    }
}
/// Red LIVE marker: the only place Telly uses red outside its logo.
struct TellyLiveBadge: View {
    var body: some View {
        HStack(spacing: 7) { Circle().fill(.white).frame(width: 9, height: 9); Text("LIVE").font(.system(size: 18, weight: .heavy)).tracking(1) }
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(TellyColour.red, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityLabel("Live")
    }
}
/// Muted, independently owned previews leave full-screen playback and its DRM session untouched.
@MainActor private final class LivePreviewPlayer: ObservableObject {
    let player = AVPlayer()
    private var task: Task<Void, Never>?
    private var channel4: Channel4FairPlaySession?
    private var channel5: Channel5FairPlaySession?
    private var itv: ITVFairPlaySession?
    private var itvHTTP: ITVProbeHTTP?
    private var generation = UUID()

    func start(_ selected: LiveChannel) {
        stop()
        let token = generation
        player.isMuted = true
        task = Task { [weak self] in
            let channel = selected.provider == .bbc ? RegionalChannels.resolve(selected) : selected
            do {
                let source: PlaybackSource
                switch channel.provider {
                case .channel5: source = try await Channel5PlaybackAPI.shared.source(id: String(channel.id.dropFirst(3)), live: true)
                case .channel4: source = try await Channel4PlaybackAPI.shared.source(id: String(channel.id.dropFirst(3)), live: true)
                case .itv: source = try await ITVLiveAPI().playbackSource(for: channel)
                default: source = try await DiscoveryAPI().liveSource(channel)
                }
                try Task.checkCancellation()
                guard let self, self.generation == token else { return }
                #if targetEnvironment(simulator)
                if source.fairPlayCertificate != nil { return }
                #endif
                let asset = AVURLAsset(url: source.url)
                let report: @Sendable (String, Bool) -> Void = { [weak self] _, failed in
                    if failed { Task { @MainActor [weak self] in if self?.generation == token { self?.stop() } } }
                }
                if let config = source.channel4FairPlay, let certificate = source.fairPlayCertificate {
                    let session = Channel4FairPlaySession(config: config, certificate: certificate, report: report)
                    self.channel4 = session; session.attach(to: asset)
                } else if let config = source.channel5FairPlay, let certificate = source.fairPlayCertificate {
                    let session = Channel5FairPlaySession(config: config, certificate: certificate, report: report)
                    self.channel5 = session; session.attach(to: asset)
                } else if let certificate = source.fairPlayCertificate {
                    let http = ITVProbeHTTP()
                    let session = ITVFairPlaySession(certificate: certificate, http: http, report: report)
                    self.itvHTTP = http; self.itv = session; session.attach(to: asset)
                }
                let item = AVPlayerItem(asset: asset)
                item.preferredPeakBitRate = 1_000_000
                item.preferredMaximumResolution = CGSize(width: 640, height: 360)
                self.player.replaceCurrentItem(with: item)
                self.player.play()
            } catch { /* Keep the programme artwork when a preview is unavailable. */ }
        }
    }
    func stop() {
        generation = UUID(); task?.cancel(); task = nil
        player.pause(); player.replaceCurrentItem(with: nil)
        channel4?.stop(); channel4 = nil; channel5?.stop(); channel5 = nil
        itv?.stop(); itv = nil; itvHTTP?.cancel(); itvHTTP = nil
    }
}
private struct LivePreviewVideo: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> LivePreviewVideoView { let view = LivePreviewVideoView(); view.layerPlayer.player = player; return view }
    func updateUIView(_ view: LivePreviewVideoView, context: Context) { view.layerPlayer.player = player }
    static func dismantleUIView(_ view: LivePreviewVideoView, coordinator: ()) { view.layerPlayer.player = nil }
}
private final class LivePreviewVideoView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var layerPlayer: AVPlayerLayer { layer as! AVPlayerLayer }
    private var readiness: NSKeyValueObservation?
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear; layerPlayer.videoGravity = .resizeAspectFill
        alpha = 0
        readiness = layerPlayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
            DispatchQueue.main.async { self?.alpha = layer.isReadyForDisplay ? 1 : 0 }
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
struct LiveChannelPreview: View {
    let channel: LiveChannel
    let active: Bool
    var audioOnFocus = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.isFocused) private var isFocused
    @StateObject private var preview = LivePreviewPlayer()
    private var shouldPlay: Bool { active && phase == .active }
    private var shouldPlayAudio: Bool { shouldPlay && audioOnFocus && isFocused }
    private func startPreview() {
        preview.start(channel)
        updateAudio()
    }
    private func updateAudio() {
        if shouldPlayAudio {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        preview.player.isMuted = !shouldPlayAudio
    }
    var body: some View {
        LiveChannelArtwork(channel: channel)
            .overlay { LivePreviewVideo(player: preview.player).allowsHitTesting(false).clipShape(RoundedRectangle(cornerRadius: 10)) }
            .onAppear { if shouldPlay { startPreview() } }
            .onChange(of: shouldPlay) { _, value in if value { startPreview() } else { preview.stop() } }
            .onChange(of: shouldPlayAudio) { _, _ in updateAudio() }
            .onChange(of: channel.id) { _, _ in if shouldPlay { startPreview() } }
            .onDisappear { preview.stop() }
    }
}
private struct HomeProgrammeCard: View {
    let show: CatalogueShow
    let poster: Bool
    var body: some View {
        if poster {
            AsyncImage(url: show.portraitImage) { phase in
                if let image = phase.image { image.resizable().scaledToFill() }
                else { ZStack { Color(white: 0.12); Text(show.title).font(.tellyCard).multilineTextAlignment(.center).padding(24) } }
            }.frame(width: 260, height: 390).clipped().cornerRadius(12)
                .overlay(alignment: .bottomTrailing) { ProviderBadge(provider: show.provider, subdued: true).padding(14) }
                .accessibilityLabel(show.title)
        } else { ShowCard(show: show) }
    }
}

/// Settings › Favourite channels: pick favourites, then order them. Favourites lead the Live page, the guide
/// and the Top Shelf. Select a favourite to pick it up, move it with Up and Down, and select again to drop it.
struct FavouriteChannelsView: View {
    let channels: [LiveShelfChannel]
    /// The main channels of every broadcaster (streaming-only channels can be added from the Live page).
    static var knownChannels: [LiveShelfChannel] {
        LiveShelfChannel.defaults
            + (ITVLiveAPI.seed().filter { !$0.id.hasPrefix("itv:fast") } + Channel4CatalogueAPI.liveSeed + Channel5CatalogueAPI.liveSeed)
                .map { LiveShelfChannel(id: $0.id, title: $0.title) }
    }
    @ObservedObject private var favourites = FavouriteChannels.shared
    @State private var moving: String?
    @FocusState private var focused: String?
    private func title(_ id: String) -> String { channels.first { FavouriteChannels.canonical($0.id) == id }?.title ?? id }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Favourite channels").font(.tellyTitle)
                Text("Favourites come first on the Channels page, in the guide and on the Top Shelf. Each profile has its own, and they sync with household sync. You can also long-press a channel on the Channels page.")
                    .font(.system(size: 24)).foregroundStyle(.secondary)
                if !favourites.ids.isEmpty {
                    Text(moving == nil ? "Your order: select a channel to move it" : "Moving: use Up and Down, then select to drop")
                        .font(.system(size: 30, weight: .semibold)).padding(.top, 10)
                    ForEach(Array(favourites.ids.enumerated()), id: \.element) { index, id in
                        HStack(spacing: 18) {
                            Button {
                                moving = moving == id ? nil : id
                            } label: {
                                HStack(spacing: 18) {
                                    Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                                    Text(title(id)); Spacer()
                                    Image(systemName: moving == id ? "arrow.up.arrow.down.circle.fill" : "line.3.horizontal")
                                }.frame(maxWidth: .infinity)
                            }.buttonStyle(OutlinedActionButtonStyle()).focused($focused, equals: id)
                                .disabled(moving != nil && moving != id)
                                .accessibilityHint(moving == id ? "Use Up and Down to move, then select" : "Select to move")
                            Button { favourites.remove(id) } label: { Image(systemName: "star.slash") }
                                .buttonStyle(OutlinedActionButtonStyle(square: true)).disabled(moving != nil)
                                .accessibilityLabel("Remove \(title(id)) from favourites")
                        }
                    }
                    .onMoveCommand { direction in
                        guard let id = moving, direction == .up || direction == .down else { return }
                        favourites.move(id, by: direction == .up ? -1 : 1)
                        focused = id
                    }
                }
                Text("All channels").font(.system(size: 30, weight: .semibold)).padding(.top, 10)
                ForEach(channels, id: \.id) { channel in
                    let on = favourites.contains(channel.id)
                    Button { favourites.toggle(channel.id) } label: {
                        HStack { Text(channel.title); Spacer(); Image(systemName: on ? "star.fill" : "star").foregroundStyle(on ? Color.yellow : Color.secondary) }
                            .frame(maxWidth: .infinity)
                    }.buttonStyle(OutlinedActionButtonStyle()).disabled(moving != nil)
                        .accessibilityValue(on ? "Favourite" : "")
                }
            }.padding(.horizontal, 36).padding(.vertical, 20)
        }.scrollClipDisabled().padding(60)
        .onExitCommand(perform: moving == nil ? nil : { moving = nil })
    }
}
