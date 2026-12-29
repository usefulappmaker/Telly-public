// SPDX-License-Identifier: GPL-3.0-or-later
// The large episode cards, the series buttons and the way the episode row is scrolled are adapted from NuvioTVOS
// (GPL-3.0), December 2026; see NOTICE.md.
import SwiftUI
import UIKit

private enum PageLayout {
    static let side: CGFloat = 80
    static let hero: CGFloat = 650
    /// How far down the series and episodes wait while the title is showing.
    static let waiting: CGFloat = 526
    /// How far up the title goes while the episodes are showing.
    static let away: CGFloat = -690
}
private enum EpisodeCardLayout {
    static let width: CGFloat = 660
    static let height: CGFloat = 430
    static let spacing: CGFloat = 40
    static let margin: CGFloat = 28    // room for the focused card to grow
    static let step: CGFloat = width + spacing
}

/// An episode the row is to scroll to; `count` changes with every request.
struct EpisodeRowStart: Equatable { var index = 0, count = 0 }

@MainActor final class ShowState: ObservableObject {
    @Published private(set) var show: CatalogueShow?
    @Published private(set) var series: [CatalogueSeries] = []
    /// Worked out once per load: they read every episode's date.
    @Published private(set) var seriesYears: [String: String] = [:]
    @Published private(set) var seriesID = ""
    @Published private(set) var episodes: [CatalogueEpisode] = []
    private(set) var reading = EpisodeSequence.Reading.forward
    @Published private(set) var rowStart = EpisodeRowStart()
    /// "Latest episode 27 December 2026", worked out only when the episodes change.
    @Published private(set) var latest: String?
    /// The newest series alone, sent ahead of the others.
    @Published private(set) var arrived: CatalogueShow?
    /// True while only that series is here.
    @Published var partial = false
    /// The other series couldn't be loaded.
    @Published var incomplete = false
    @Published var slow = false
    /// Counts the whole programmes received; each has its dates looked up.
    @Published private(set) var revision = 0
    var datedRevision = 0
    /// True once the broadcaster's current list is in, rather than the one saved last time.
    var complete = false
    /// As the broadcaster sent it, before any dates were filled in.
    private(set) var original: CatalogueShow?
    /// Set once the viewer has moved to the episodes or picked a series; the page then stops choosing for them.
    var moved = false
    @Published var error: String?
    @Published var retry = 0
    @Published var years: String?
    @Published var finished: Date? { didSet { updateLatest() } }
    @Published var next: String?
    /// False while the title is showing, true once the series and episodes have the screen.
    @Published var browsing = false
    /// Counts requests to put focus in the episode row.
    @Published var rowFocus = 0
    /// The card focus enters the row at: where playing would start, then wherever it last was. Not published, as
    /// it changes with every move along the row.
    var entry: String?
    var focusPlaced = false
    let opened = Date()

    func offer(_ newest: CatalogueShow) { if !complete { arrived = newest } }
    /// Takes in what the broadcaster (or the copy saved last time) says, unless it is what is already showing.
    func receive(_ loaded: CatalogueShow, partial: Bool) {
        self.partial = partial
        if let original, original.episodes == loaded.episodes, original.title == loaded.title, original.summary == loaded.summary,
           original.image == loaded.image { return }
        original = loaded
        adopt(loaded)
        if !partial { revision += 1 }
    }
    private func updateLatest() { latest = show.flatMap { AirDate.latest($0, finished: finished) } }
    func adopt(_ show: CatalogueShow) {
        self.show = show
        updateLatest()
        let years = EpisodeSequence.byYear(show)
        series = years ?? EpisodeSequence.orderedSeries(show.series)
        let before = reading
        reading = EpisodeSequence.reading(show, series: series, byYear: years != nil, order: .saved())
        var found = [String: String]()
        // A year's own button already says it.
        if years == nil { for group in series { found[group.id] = AirDate.years(group) } }
        seriesYears = found
        guard !seriesID.isEmpty else { return }
        if series.contains(where: { $0.id == seriesID }) {
            select(seriesID)
            // A long series that arrives after the first one turns the row round: keep the viewer's place in it.
            if reading != before { startRow(at: entry) }
            return
        }
        // Dates can regroup the episodes by year: stay with the one the viewer was at, once they have moved.
        let kept = moved ? series.first { group in group.episodes.contains { $0.id == entry } } : nil
        select(kept?.id ?? "")
        startRow(at: kept == nil ? EpisodeSequence.rowStart(episodes, reading) { _ in false }?.id : entry)
    }
    func select(_ id: String) {
        guard show != nil else { seriesID = id; return }
        // A fresh list can lack the series that was open; the page mustn't be left without episodes.
        let group = series.first { $0.id == id } ?? EpisodeSequence.latestSeries(series)
        seriesID = group?.id ?? ""
        episodes = EpisodeSequence.displayed(group?.episodes ?? [], reading)
    }
    func startRow(at id: String?) {
        entry = id
        let index = episodes.firstIndex(where: { $0.id == id }) ?? 0
        rowStart = EpisodeRowStart(index: index, count: rowStart.count + 1)
    }
}

/// Opens on the title with Play focused. Down brings up the series buttons and one row of episodes; Up goes back.
/// The page moves itself rather than scrolling, so focus can't leave it part-way.
struct ProgrammeDetailsView: View {
    private enum HeroFocus: Hashable { case play, save }
    @Environment(\.tellyBackdrop) private var backdrop
    @State private var backdropID = UUID()
    let show: CatalogueShow
    @EnvironmentObject private var history: WatchHistory
    @ObservedObject var catalogue: CatalogueStore
    @ObservedObject var library: Library
    var preferUHDSeries = false
    @StateObject private var state = ShowState()
    @StateObject private var player = EpisodePlayer()
    @FocusState private var hero: HeroFocus?
    @FocusState private var headingFocused: Bool
    private var current: CatalogueShow { state.show ?? show }
    /// Always opens at the newest episode, rather than where the viewer had got to.
    private var newestFirst: Bool { state.reading == .newest }
    private func watched(_ id: String) -> Bool { history.progress(for: id)?.completed == true }
    private var hasEpisodeRow: Bool { !state.episodes.isEmpty && !current.singleEpisode }

    // MARK: What Play plays

    private var unfinished: (series: CatalogueSeries, episode: CatalogueEpisode)? {
        guard let id = history.unfinishedEpisode(of: current.id) else { return nil }
        for group in state.series {
            if let episode = group.episodes.first(where: { $0.id == id }), episode.programme.premium != true { return (series: group, episode: episode) }
        }
        return nil
    }
    private var upNext: CatalogueEpisode? {
        EpisodeSequence.toPlay(state.episodes, state.reading, watched: watched)
    }
    /// While older series are still loading, the part-watched episode may be in one of them.
    private var target: CatalogueEpisode? {
        if let unfinished { return unfinished.episode }
        return state.partial && history.unfinishedEpisode(of: current.id) != nil ? nil : upNext
    }
    private var playTitle: String {
        guard state.show != nil else { return state.error == nil ? "Play" : "Retry" }
        guard let target else { return "Play" }
        if target.programme.premium == true { return "Full description" }
        let verb = history.resumePosition(for: target.id) > 0 ? "Resume" : "Play"
        if current.singleEpisode { return verb }
        let label = EpisodeLabel(target)
        guard let which = label.badge ?? label.name, which.count <= 40 else { return verb }
        if let other = unfinished?.series, other.id != state.seriesID { return "\(verb) \(other.title): \(which)" }
        return "\(verb) \(which)"
    }
    private var playSymbol: String {
        if state.error != nil { return "arrow.clockwise" }
        return target?.programme.premium == true ? "text.alignleft" : "play.fill"
    }
    private func pressPlay() {
        guard state.show != nil else {
            if state.error != nil { state.retry += 1 }
            return
        }
        // A second press left over from opening the page must not start anything.
        guard Date().timeIntervalSince(state.opened) > 0.8, let target else { return }
        player.play(target.programme, show: current, history: history)
    }

    // MARK: Moving between the title and the episodes

    private func browse(_ on: Bool) {
        guard state.browsing != on else { return }
        if on { state.moved = true }
        withAnimation(.easeOut(duration: 0.3)) { state.browsing = on }
    }
    private func selectSeries(_ id: String) {
        state.select(id)
        // A soap's row, or a year's, always starts at its newest episode, even when Play resumes an older one.
        var start = EpisodeSequence.rowStart(state.episodes, state.reading, watched: watched)
        if !newestFirst, let unfinished, unfinished.series.id == id { start = unfinished.episode }
        state.startRow(at: start?.id)
    }
    /// Closing the player or a sheet normally gives focus back by itself; this makes sure of it.
    private func restoreFocus() {
        Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            if state.browsing { state.rowFocus += 1 }
            else if hero == nil { hero = target == nil ? .save : .play }
        }
    }

    // MARK: Loading

    /// The list saved last time shows first, then the newest series if it comes ahead of the rest, then everything.
    private func load() async {
        guard !state.complete else { return }
        let state = self.state
        state.error = nil; state.incomplete = false
        if state.show == nil, let saved = await catalogue.saved(show), !Task.isCancelled { take(saved, partial: false) }
        do {
            let loaded = try await catalogue.open(show) { newest in await state.offer(newest) }
            guard !Task.isCancelled else { return }
            state.complete = true
            take(loaded, partial: false)
            if target == nil {
                try? await Task.sleep(nanoseconds: 200_000_000)
                if !state.browsing { hero = .save }
            }
        } catch {
            guard !Task.isCancelled else { return }
            if state.show == nil { state.error = error.localizedDescription }
            else if state.partial { state.partial = false; state.incomplete = true }
        }
    }
    private func take(_ loaded: CatalogueShow, partial: Bool) {
        state.receive(loaded, partial: partial)
        guard !state.moved else { return }
        let uhd = preferUHDSeries ? state.series.filter { $0.episodes.contains { $0.programme.uhdListed == true } } : []
        var first = EpisodeSequence.latestSeries(uhd.isEmpty ? state.series : uhd)
        if !newestFirst, uhd.isEmpty, let unfinished { first = unfinished.series }
        selectSeries(first?.id ?? "")
    }
    private func noticeSlowLoad() async {
        state.slow = false
        try? await Task.sleep(nanoseconds: 6_000_000_000)
        if !Task.isCancelled { state.slow = true }
    }
    /// Dates arrive after the page is usable, and never hold it up or show an error.
    private func loadDates() async {
        let revision = state.revision
        guard let loaded = state.original, revision != state.datedRevision else { return }
        // What the "Next episode" line needs is fetched meanwhile, but it is worked out from the dated episodes.
        async let guide = TVGuide.shared.events()
        async let upcoming = AirDateService.shared.upcoming(loaded)
        state.years = await AirDateService.shared.years(loaded)
        state.finished = await AirDateService.shared.finished(loaded)
        let filled = await AirDateService.shared.filled(loaded)
        // A newer list may have arrived meanwhile, with a lookup of its own.
        guard !Task.isCancelled, revision == state.revision else { return }
        if let filled { state.adopt(filled) }
        _ = await (guide, upcoming)
        let next = await NextEpisode.line(for: current)
        guard !Task.isCancelled, revision == state.revision else { return }
        state.next = next; state.datedRevision = revision
    }
    private func placeFocus() async {
        guard !state.focusPlaced else { return }
        try? await Task.sleep(nanoseconds: 150_000_000)
        state.focusPlaced = true
        if hero == nil { hero = .play }
    }

    private var page: some View {
        ZStack(alignment: .topLeading) {
            heroSection
                // Not zero: tvOS won't give focus back to something it takes for hidden.
                .opacity(state.browsing ? 0.02 : 1)
                .offset(y: state.browsing ? PageLayout.away : 0)
            if hasEpisodeRow {
                episodesSection.offset(y: state.browsing ? 0 : PageLayout.waiting)
            } else if state.show == nil, state.error == nil, !show.singleEpisode {
                EpisodesLoading(channel: show.provider.title, slow: state.slow).offset(y: PageLayout.waiting)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, PageLayout.side)
    }
    var body: some View {
        page
            .defaultFocus($hero, .play)
            .onChange(of: hero) { _, value in if value != nil { browse(false) } }
            .onChange(of: headingFocused) { _, focused in
                if focused { browse(false); hero = .play }
            }
            .tellyBackdrop(current.image, model: backdrop, id: backdropID, dimmed: state.browsing, fullSize: true)
            .task { await placeFocus() }
            .task(id: state.retry) { await load() }
            .task(id: state.retry) { await noticeSlowLoad() }
            .task(id: state.revision) { await loadDates() }
            .onChange(of: state.arrived) { _, newest in
                if let newest, state.show == nil { take(newest, partial: true) }
            }
            .episodePlayer(player, library: library, returned: restoreFocus)
    }

    // MARK: Title

    /// A series shows the years it ran and its newest available episode; a film or one-off shows its own date and length.
    private var aired: String {
        var facts = [state.years, state.latest]
        if current.singleEpisode {
            guard let programme = current.episodes.first?.programme else { return "" }
            facts = [AirDate.label(programme), programme.durationText]
        }
        return facts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  •  ")
    }
    private var heroSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            Image(current.provider.logo).renderingMode(.template).resizable().scaledToFit()
                .frame(width: 120, height: 38, alignment: .leading).foregroundStyle(.white.opacity(0.6))
                .accessibilityLabel(current.provider.title)
            Text(current.title).font(.system(size: 64, weight: .bold)).lineLimit(2).minimumScaleFactor(0.7)
                .shadow(color: .black.opacity(0.5), radius: 12)
                .frame(maxWidth: 1200, alignment: .leading).layoutPriority(1)
            heroFacts.layoutPriority(1)
            Text(current.summary).font(.system(size: 27)).lineSpacing(5).foregroundStyle(.white.opacity(0.86)).lineLimit(3)
                .frame(maxWidth: 1000, alignment: .leading)
            heroButtons.padding(.top, 10).layoutPriority(1)
        }
        .padding(.bottom, 70)
        .frame(maxWidth: .infinity, minHeight: PageLayout.hero, maxHeight: PageLayout.hero, alignment: .bottomLeading)
    }
    @ViewBuilder private var heroFacts: some View {
        if current.premium == true {
            Text(current.provider == .channel4 ? "Channel 4+ · subscription playback is not available in this build" : "ITV Premium · account playback is not supported in this build")
                .font(.system(size: 25)).foregroundStyle(.secondary)
        }
        if !aired.isEmpty { Text(aired).font(.system(size: 25, weight: .medium)).foregroundStyle(.secondary) }
        if let next = state.next { Text(next).font(.system(size: 27, weight: .semibold)) }
        if let error = state.error { Text(error).font(.system(size: 25)).foregroundStyle(.orange).lineLimit(2) }
        if state.show != nil && state.episodes.isEmpty {
            Text("No episodes are currently available.").font(.system(size: 25)).foregroundStyle(.secondary)
        }
    }
    private var heroButtons: some View {
        HStack(spacing: 24) {
            if state.show == nil || state.partial || target != nil {
                Button(action: pressPlay) { Label(playTitle, systemImage: playSymbol) }
                    .buttonStyle(ProgrammePillStyle()).focused($hero, equals: .play)
                    .opacity(target == nil && state.error == nil ? 0.6 : 1)
                    .contextMenu {
                        if let target { EpisodeMenu(programme: target.programme, show: current, player: player, history: history, library: library) }
                    }
                    .accessibilityIdentifier("play-programme")
            }
            if state.show != nil || state.error != nil {
                ProgrammeBookmarkButton(show: current, library: library)
                    .buttonStyle(ProgrammePillStyle()).focused($hero, equals: .save)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).focusSection()
        .onMoveCommand { direction in
            // tvOS moves focus down by itself; this makes sure it lands on the right card.
            if direction == .down, hasEpisodeRow { state.rowFocus += 1 }
        }
    }

    // MARK: Series and episodes

    private var episodesSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Spans the page above the series buttons, so Up from any of them lands here and brings the title back.
            Text(current.title).font(.system(size: 44, weight: .semibold)).lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 60, maxHeight: 60, alignment: .leading)
                .focusable(state.browsing).focused($headingFocused).focusEffectDisabled()
                .opacity(state.browsing ? 1 : 0).padding(.top, 36)
            SeriesButtons(series: state.series, years: state.seriesYears, selected: state.seriesID, enabled: state.browsing,
                          loading: state.partial, incomplete: state.incomplete,
                          focusArrived: { browse(true) }, select: { state.moved = true; selectSeries($0) })
                .padding(.top, 4)
            EpisodeRow(state: state, show: current, library: library, player: player, focusArrived: { browse(true) })
                .padding(.top, 6)
        }
    }
}

private struct LoadingNote: View {
    let text: String
    var body: some View {
        HStack(spacing: 18) {
            ProgressView().scaleEffect(0.7).frame(width: 40, height: 40)
            Text(text).font(.system(size: 25, weight: .medium)).foregroundStyle(.secondary)
        }
    }
}
/// Stands where the series buttons and episodes will be, so a slow broadcaster doesn't look like an empty page.
private struct EpisodesLoading: View {
    let channel: String
    let slow: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LoadingNote(text: slow ? "Still loading. \(channel) is slow to answer…" : "Loading episodes…")
                .frame(height: 110).padding(.top, 100)
            // An overlay, because the cards are wider than the screen and would otherwise push the whole page to the left.
            Color.clear.frame(height: EpisodeCardLayout.height).overlay(alignment: .topLeading) {
                HStack(spacing: EpisodeCardLayout.spacing) {
                    ForEach(0..<3, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.white.opacity(0.07))
                            .frame(width: EpisodeCardLayout.width, height: EpisodeCardLayout.height)
                    }
                }.fixedSize()
            }.padding(.top, 6 + EpisodeCardLayout.margin).accessibilityHidden(true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
/// The series as a row of buttons. They take no focus while the title is showing, so Down goes straight to the episodes.
private struct SeriesButtons: View {
    let series: [CatalogueSeries]
    let years: [String: String]
    let selected: String
    let enabled: Bool
    let loading: Bool
    let incomplete: Bool
    let focusArrived: () -> Void
    let select: (String) -> Void
    @FocusState private var focused: String?
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 18) {
                    ForEach(series) { group in button(group) }
                    if loading { LoadingNote(text: "Loading the other series…") }
                    if incomplete { Text("The other series couldn't be loaded. Open this page again to retry.").font(.system(size: 24)).foregroundStyle(.secondary) }
                }.padding(.vertical, 24).padding(.horizontal, PageLayout.side)
            }
            .scrollIndicators(.hidden).scrollClipDisabled()
            .padding(.horizontal, -PageLayout.side)
            .task(id: series.map { $0.id + (years[$0.id] ?? "") }) {
                // Once laid out, bring the open series of a long list into view; again when years arrive, as they
                // widen the buttons and push it away.
                try? await Task.sleep(nanoseconds: 50_000_000)
                if focused == nil { proxy.scrollTo(selected, anchor: .center) }
            }
        }
        .frame(height: 110).focusSection()
        .defaultFocus($focused, Optional(selected), priority: .userInitiated)
        .onChange(of: focused) { _, id in if id != nil { focusArrived() } }
    }
    private func button(_ group: CatalogueSeries) -> some View {
        Button { select(group.id) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(group.title)
                if let shown = years[group.id] { Text(shown).font(.system(size: 21, weight: .medium)).opacity(0.65) }
            }
        }
        .buttonStyle(ProgrammePillStyle(selected: group.id == selected, height: 62))
        .focused($focused, equals: group.id)
        .disabled(!enabled || series.count < 2)
        .accessibilityAddTraits(group.id == selected ? .isSelected : [])
        .id(group.id)
    }
}

/// Every episode of the series in one row, built as it is scrolled: a soap can have more than a thousand.
private struct EpisodeRow: View {
    @ObservedObject var state: ShowState
    let show: CatalogueShow
    let library: Library
    let player: EpisodePlayer
    let focusArrived: () -> Void
    @EnvironmentObject private var history: WatchHistory
    @FocusState private var focused: String?
    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: EpisodeCardLayout.spacing) {
                ForEach(state.episodes) { episode in card(episode) }
            }
            .padding(.vertical, EpisodeCardLayout.margin).padding(.horizontal, PageLayout.side)
            .background(alignment: .topLeading) { EpisodeRowScroller(start: state.rowStart).frame(width: 1, height: 1) }
        }
        .scrollIndicators(.hidden).scrollClipDisabled()
        .padding(.horizontal, -PageLayout.side)
        .frame(height: EpisodeCardLayout.height + EpisodeCardLayout.margin * 2)
        .focusSection()
        .defaultFocus($focused, focused ?? state.entry, priority: .userInitiated)
        .onChange(of: focused) { old, new in moved(from: old, to: new) }
        .onChange(of: state.rowFocus) { _, _ in if let entry = state.entry { focused = entry } }
    }
    private func moved(from old: String?, to new: String?) {
        guard let new else { return }
        focusArrived()
        fetchPictures(around: new)
        // Coming in from above, tvOS may pick whichever card is nearest instead.
        if old == nil, let entry = state.entry, entry != new, state.episodes.contains(where: { $0.id == entry }) { focused = entry }
        else { state.entry = new }
    }
    /// Cards are built, and their pictures fetched, only as they near the screen; this looks a few further ahead.
    private func fetchPictures(around id: String) {
        guard let index = state.episodes.firstIndex(where: { $0.id == id }) else { return }
        let near = state.episodes[max(0, index - 5)...min(state.episodes.count - 1, index + 5)].compactMap { $0.programme.image.map(ArtworkSize.card) }
        Task(priority: .utility) {
            await withTaskGroup(of: Void.self) { group in
                for url in near { group.addTask { _ = try? await ProgrammeArtworkLoader.shared.image(url) } }
            }
        }
    }
    private func card(_ episode: CatalogueEpisode) -> some View {
        Button { player.play(episode.programme, show: show, history: history) } label: {
            EpisodeCard(episode: episode, progress: history.progress(for: episode.id))
        }
        .buttonStyle(EpisodeCardStyle()).focused($focused, equals: episode.id)
        .contextMenu { EpisodeMenu(programme: episode.programme, show: show, player: player, history: history, library: library) }
        .accessibilityIdentifier("episode-" + episode.id)
    }
}

/// Puts the row's scroll where a request asks, on the scroll view underneath. Every card is the same width, so an
/// episode's place is known even when its card hasn't been built yet; scrolling to a card that doesn't exist fails.
private struct EpisodeRowScroller: UIViewRepresentable {
    let start: EpisodeRowStart
    final class Coordinator { var applied = 0 }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false; view.backgroundColor = .clear
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {
        let coordinator = context.coordinator, start = self.start
        guard coordinator.applied != start.count else { return }
        coordinator.applied = start.count
        Task { @MainActor [weak view] in
            // The scroll view learns how wide its content is a moment after the episodes arrive.
            for attempt in 0..<20 {
                guard coordinator.applied == start.count else { return }
                if let view, let scroll = Self.scrollView(around: view), scroll.bounds.width > 0 {
                    let x = CGFloat(start.index) * EpisodeCardLayout.step
                    let needed = x + PageLayout.side * 2 + EpisodeCardLayout.width
                    if scroll.contentSize.width >= needed - 1 || attempt == 19 {
                        // The scroll view runs to the screen's edges and insets its content by the safe area.
                        let inset = scroll.adjustedContentInset
                        let end = max(-inset.left, scroll.contentSize.width + inset.right - scroll.bounds.width)
                        scroll.setContentOffset(CGPoint(x: min(x - inset.left, end), y: scroll.contentOffset.y), animated: false)
                        return
                    }
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
    }
    @MainActor private static func scrollView(around view: UIView) -> UIScrollView? {
        var parent = view.superview
        while let candidate = parent {
            if let scroll = candidate as? UIScrollView { return scroll }
            parent = candidate.superview
        }
        return nil
    }
}

private struct EpisodeCard: View {
    let episode: CatalogueEpisode
    let progress: EpisodeProgress?
    @Environment(\.isFocused) private var focused
    private var programme: Programme { episode.programme }
    private var watched: Bool { progress?.completed == true }
    private var partWatched: Double? {
        guard let progress, !progress.completed, progress.fraction > 0.02 else { return nil }
        return progress.fraction
    }
    private var progressText: String {
        if watched { return "Watched" }
        return partWatched.map { "\(Int($0 * 100))% watched" } ?? ""
    }
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ProgrammeArtwork(url: programme.image.map(ArtworkSize.card))
                .frame(width: EpisodeCardLayout.width, height: EpisodeCardLayout.height).clipped()
                .opacity(watched && !focused ? 0.55 : 1)
            shade
            EpisodeCardText(episode: episode).padding(.horizontal, 24).padding(.bottom, partWatched == nil ? 22 : 40)
            if let partWatched { progressLine(partWatched) }
        }
        .frame(width: EpisodeCardLayout.width, height: EpisodeCardLayout.height)
        .background(Color(white: 0.08))
        .overlay(alignment: .topLeading) { if watched { watchedMark } }
        .overlay(alignment: .topTrailing) { if programme.uhdListed == true { UHDListedBadge(hdr: programme.hdrListed == true).padding(18) } }
        .accessibilityElement(children: .combine)
        .accessibilityValue(progressText)
    }
    private var shade: some View {
        LinearGradient(stops: [.init(color: .clear, location: 0.12), .init(color: .black.opacity(0.28), location: 0.46),
                               .init(color: .black.opacity(0.78), location: 0.78), .init(color: .black.opacity(0.94), location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }
    private var watchedMark: some View {
        Label("WATCHED", systemImage: "checkmark").font(.system(size: 17, weight: .bold)).labelStyle(.titleAndIcon)
            .padding(.horizontal, 12).padding(.vertical, 6).foregroundStyle(.white)
            .background(TellyColour.watched, in: Capsule()).padding(18).accessibilityHidden(true)
    }
    private func progressLine(_ fraction: Double) -> some View {
        let width = EpisodeCardLayout.width - 48
        return ZStack(alignment: .leading) {
            Rectangle().fill(.white.opacity(0.3))
            Rectangle().fill(TellyColour.blue).frame(width: width * CGFloat(fraction))
        }.frame(width: width, height: 6).clipShape(Capsule()).padding(.horizontal, 24).padding(.bottom, 20)
    }
}
private struct EpisodeCardText: View {
    let episode: CatalogueEpisode
    private var programme: Programme { episode.programme }
    /// The length, or why a subscription episode can't be played.
    private var note: String {
        guard programme.premium == true else { return programme.durationText ?? episode.duration }
        return (programme.provider == .channel4 ? "Channel 4+" : "ITV Premium") + " · can't be played in Telly"
    }
    /// Left out when the badge is already that date.
    private func date(besides badge: String?) -> String? {
        guard let date = AirDate.short(programme), badge?.hasSuffix(date) != true else { return nil }
        return date
    }
    var body: some View {
        let label = EpisodeLabel(episode)
        VStack(alignment: .leading, spacing: 12) {
            if let badge = label.badge {
                Text(badge).textCase(.uppercase).font(.system(size: 19, weight: .semibold)).tracking(0.5)
                    .padding(.horizontal, 15).padding(.vertical, 7).background(.black.opacity(0.52), in: Capsule())
            }
            if let name = label.name { Text(name).font(.system(size: 29, weight: .semibold)).lineLimit(label.badge == nil ? 2 : 1) }
            if !programme.summary.isEmpty {
                Text(programme.summary).font(.tellyCaption).lineSpacing(3).lineLimit(3).foregroundStyle(.white.opacity(0.8))
            }
            footer(date(besides: label.badge))
        }.foregroundStyle(.white).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func footer(_ date: String?) -> some View {
        HStack(spacing: 16) {
            Text(note).foregroundStyle(programme.premium == true ? Color.orange : Color.white.opacity(0.64))
            Spacer(minLength: 0)
            if let date { Text(date).foregroundStyle(Color.white.opacity(0.64)) }
        }.font(.system(size: 20, weight: .medium)).lineLimit(1)
    }
}
private struct EpisodeCardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { EpisodeCardSurface(content: configuration.label, pressed: configuration.isPressed) }
}
private struct EpisodeCardSurface<Content: View>: View {
    let content: Content
    let pressed: Bool
    @Environment(\.isFocused) private var focused
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 24, style: .continuous) }
    var body: some View {
        content.clipShape(shape)
            .overlay { shape.strokeBorder(Color.white, lineWidth: 4).opacity(focused ? 1 : 0) }
            .scaleEffect(pressed ? 1.01 : focused ? 1.05 : 1)
            .shadow(color: .black.opacity(focused ? 0.6 : 0), radius: 20, y: 14)
            .animation(.easeOut(duration: 0.15), value: focused)
            .focusEffectDisabled().zIndex(focused ? 1 : 0)
    }
}
/// Play, Save and the series buttons: grey until focused or selected, then white.
private struct ProgrammePillStyle: ButtonStyle {
    var selected = false
    var height: CGFloat = 70
    func makeBody(configuration: Configuration) -> some View {
        ProgrammePillSurface(content: configuration.label, selected: selected, height: height, pressed: configuration.isPressed)
    }
}
private struct ProgrammePillSurface<Content: View>: View {
    let content: Content
    let selected: Bool
    let height: CGFloat
    let pressed: Bool
    @Environment(\.isFocused) private var focused
    private var white: Bool { focused || selected }
    var body: some View {
        content.font(.tellyButton).lineLimit(1)
            .foregroundStyle(white ? Color.black : Color.white.opacity(0.85))
            .padding(.horizontal, 32).frame(height: height)
            .background { Capsule().fill(Color.white.opacity(white ? 1 : 0.16)) }
            .scaleEffect(pressed ? 0.98 : focused ? 1.07 : 1)
            .shadow(color: .black.opacity(focused ? 0.5 : 0), radius: 16, y: 8)
            .animation(.easeOut(duration: 0.15), value: focused)
            .focusEffectDisabled()
    }
}
