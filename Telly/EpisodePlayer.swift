// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Plays an episode straight from a card. The programme page, Saved and Continue Watching share it through
/// `episodePlayer`, which supplies the loading note, errors, sign-in, the full-screen player and the full description.
@MainActor final class EpisodePlayer: ObservableObject {
    enum Sheet: Identifiable {
        case signIn(ContentProvider)
        case description(Programme, CatalogueShow?)
        case programme(CatalogueShow)
        var id: String {
            switch self {
            case .signIn(let provider): return "sign-in-" + provider.rawValue
            case .description(let programme, _): return programme.id
            case .programme(let show): return "programme-" + show.id
            }
        }
    }
    private struct Request {
        let programme: Programme
        let show: CatalogueShow?
        let history: WatchHistory
        let restart: Bool
        let catalogue: CatalogueStore?
    }
    let playback = PlaybackModel()
    @Published var playing = false
    @Published var sheet: Sheet?
    @Published private(set) var preparing = false
    /// Why nothing could be played, when that isn't the stream's own error.
    @Published private var problem: String?
    private var request: Request?
    private var operation: Task<Void, Never>?
    /// The account being asked for, and whether it was already signed in when the sheet opened.
    private var signingIn: (provider: ContentProvider, already: Bool)?
    var busy: Bool { preparing || playback.loading }
    var failure: String? { problem ?? playback.error }
    func dismissFailure() { problem = nil; playback.error = nil }

    /// Resumes a part-watched episode unless `restart`. Pass the catalogue when `show` was stored without its
    /// episodes: they load while the stream starts, so the next episode is known by the time it is wanted.
    func play(_ programme: Programme, show: CatalogueShow?, history: WatchHistory, restart: Bool = false, catalogue: CatalogueStore? = nil) {
        guard !busy, !playing else { return }
        guard programme.premium != true else { sheet = .description(programme, show); return }
        let request = Request(programme: programme, show: show, history: history, restart: restart, catalogue: catalogue)
        self.request = request
        begin(request)
    }
    /// Continue Watching: carries on with an unfinished episode, or plays the one after a finished one.
    func resume(_ record: WatchRecord, history: WatchHistory, catalogue: CatalogueStore) {
        guard !busy, !playing else { return }
        guard record.completed else {
            var show = record.show
            show?.episodes = [record.episode] + (record.nextEpisode.map { [$0] } ?? [])
            play(record.episode.programme, show: show, history: history, catalogue: catalogue)
            return
        }
        // Which episode follows can have changed since, so here the programme does have to load first.
        operation?.cancel(); dismissFailure(); preparing = true
        operation = Task { [weak self] in
            var show: CatalogueShow?, failed: Error?
            if let saved = record.show {
                do { show = try await catalogue.open(saved) } catch { failed = error }
            }
            guard let self, !Task.isCancelled else { return }
            self.preparing = false
            var known = record.nextEpisode
            if let show, show.indexedAt != nil { known = show.episodes.first { $0.id == known?.id } }
            if let next = show.flatMap({ EpisodeSequence.next(after: record.episode, in: $0) }) ?? known {
                self.play(next.programme, show: show ?? record.show, history: history)
            } else {
                self.problem = failed?.localizedDescription ?? "No next episode is currently available."
                if let show { self.sheet = .programme(show) }
            }
        }
    }
    /// From a press-and-hold menu, which has to close before a sheet can open.
    func describe(_ programme: Programme, show: CatalogueShow?) {
        Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            sheet = .description(programme, show)
        }
    }
    func cancel() {
        operation?.cancel(); operation = nil
        preparing = false; playback.stop()
    }
    private func begin(_ request: Request) {
        operation?.cancel(); problem = nil
        guard let catalogue = request.catalogue, let show = request.show else {
            start(request, request.programme, request.show); return
        }
        // Only ITV's streams are found through the programme's listing; the others need no more than the episode's id.
        let ready = request.programme.provider != .itv || request.programme.itvPlaylistURL != nil
        if ready { start(request, request.programme, show) } else { preparing = true }
        operation = Task { [weak self] in
            let opened = try? await catalogue.open(show)
            guard let self, !Task.isCancelled else { return }
            if ready {
                if let opened { self.playback.learned(opened) }
                return
            }
            self.preparing = false
            let fresh = opened?.episodes.first { $0.id == request.programme.id }?.programme
            self.start(request, fresh ?? request.programme, opened ?? show)
        }
    }
    private func start(_ request: Request, _ programme: Programme, _ show: CatalogueShow?) {
        playback.start(programme, history: request.history, show: show, restart: request.restart) { [weak self] in self?.playing = true }
    }
    private func signedIn(_ provider: ContentProvider) -> Bool {
        switch provider {
        case .itv: return ITVAccountModel.shared.signedIn
        case .channel5: return Channel5AccountModel.shared.signedIn
        case .u: return UAccountModel.shared.signedIn
        case .bbc, .channel4: return false
        }
    }
    func signIn(_ provider: ContentProvider) {
        Task {
            switch provider {
            case .itv: await ITVAccountModel.shared.reload()
            case .channel5: await Channel5AccountModel.shared.reload()
            case .u: await UAccountModel.shared.reload()
            case .bbc, .channel4: return
            }
            signingIn = (provider: provider, already: signedIn(provider))
            sheet = .signIn(provider)
        }
    }
    /// Plays the episode once its account is signed in. An account that already was is not retried by itself, or a
    /// refused session would bring the sheet straight back.
    func sheetDismissed() {
        guard let asked = signingIn else { return }
        signingIn = nil
        if !asked.already, signedIn(asked.provider), let request { begin(request) }
    }
}

extension View {
    /// Hosts everything around playback for the cards inside. `catalogue` is for programmes stored without their
    /// episodes; `errorsExpire` is for screens people stay on, such as Home; `returned` runs when the player or a
    /// sheet closes.
    func episodePlayer(_ player: EpisodePlayer, library: Library, catalogue: CatalogueStore? = nil, errorsExpire: Bool = false, returned: @escaping () -> Void = {}) -> some View {
        modifier(EpisodePlayerHost(player: player, library: library, catalogue: catalogue, errorsExpire: errorsExpire, returned: returned))
    }
}
private struct EpisodePlayerHost: ViewModifier {
    @ObservedObject var player: EpisodePlayer
    @ObservedObject private var playback: PlaybackModel
    let library: Library
    let catalogue: CatalogueStore?
    let errorsExpire: Bool
    let returned: () -> Void
    init(player: EpisodePlayer, library: Library, catalogue: CatalogueStore?, errorsExpire: Bool, returned: @escaping () -> Void) {
        self.player = player; self.playback = player.playback
        self.library = library; self.catalogue = catalogue; self.errorsExpire = errorsExpire; self.returned = returned
    }
    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) { note }
            .onChange(of: playback.itvSignInRequired) { _, required in if required { player.signIn(.itv) } }
            .onChange(of: playback.channel5SignInRequired) { _, required in if required { player.signIn(.channel5) } }
            .onChange(of: playback.uSignInRequired) { _, required in if required { player.signIn(.u) } }
            .sheet(item: $player.sheet, onDismiss: { player.sheetDismissed(); returned() }) { screen(for: $0) }
            .fullScreenCover(isPresented: $player.playing, onDismiss: { playback.stop(); returned() }) { PlaybackScreen(model: playback) }
            .modifier(LoadingBackAction(active: player.busy) { player.cancel() })
            .onDisappear { if !player.playing { player.cancel() } }
            .task(id: player.failure) {
                guard errorsExpire, player.failure != nil else { return }
                do { try await Task.sleep(nanoseconds: 12_000_000_000) } catch { return }
                if !player.playing { player.dismissFailure() }
            }
    }
    /// Never takes focus, so the card that was pressed keeps it.
    @ViewBuilder private var note: some View {
        if player.busy {
            HStack(spacing: 24) {
                FTVLoadingBars()
                Text(player.preparing ? "Opening the programme…" : playback.status)
                Text("Press Back to cancel").foregroundStyle(.secondary)
            }.modifier(PlaybackNoteStyle())
        } else if !player.playing, let error = player.failure {
            Text(error).foregroundStyle(.orange).lineLimit(3).modifier(PlaybackNoteStyle())
        }
    }
    @ViewBuilder private func screen(for sheet: EpisodePlayer.Sheet) -> some View {
        switch sheet {
        case .signIn(let provider):
            if provider == .itv { ITVAccountView() }
            else if provider == .channel5 { Channel5AccountView() }
            else { UAccountView() }
        case .programme(let show):
            if let catalogue { CatalogueShowView(show: show, catalogue: catalogue, library: library) }
        case .description(let programme, let show):
            if let catalogue {
                SavedEpisodeView(saved: SavedEpisode(programme: programme, show: show), catalogue: catalogue, library: library)
            } else {
                DetailView(programme: programme, show: show, library: library)
            }
        }
    }
}
private struct PlaybackNoteStyle: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.tellyBody).padding(.horizontal, 36).padding(.vertical, 20)
            .background(.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .frame(maxWidth: 1300).padding(.bottom, 10).allowsHitTesting(false)
            .accessibilityIdentifier("playback-note")
    }
}

/// The press-and-hold menu of an episode, wherever its card is.
struct EpisodeMenu: View {
    let programme: Programme
    let show: CatalogueShow?
    let player: EpisodePlayer
    @ObservedObject var history: WatchHistory
    @ObservedObject var library: Library
    var catalogue: CatalogueStore? = nil
    /// A one-off (a film, say) is its own programme, so it is saved as that.
    private var oneOff: CatalogueShow? { show?.singleEpisode == true ? show : nil }
    private var saveTitle: String {
        // Saved lists some one-offs as episodes, and there the menu has to remove that entry.
        if library.contains(programme) { return "Remove saved episode" }
        guard let oneOff else { return "Save episode" }
        return library.contains(oneOff) ? "Remove from Saved" : "Save"
    }
    private func toggleSaved() {
        if let oneOff, !library.contains(programme) { library.toggle(oneOff) } else { library.toggle(programme, in: show) }
    }
    var body: some View {
        let watched = history.progress(for: programme.id)?.completed == true
        if programme.premium != true {
            Button("Play from the start") { player.play(programme, show: show, history: history, restart: true, catalogue: catalogue) }
        }
        Button(watched ? "Mark as unwatched" : "Mark as watched") { history.setWatched(programme.id, !watched) }
        Button(saveTitle, action: toggleSaved)
        Button("Full description") { player.describe(programme, show: show) }
    }
}
