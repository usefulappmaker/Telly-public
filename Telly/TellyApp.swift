// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

@main struct TellyApp: App {
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.environment["TELLY_U_ACCOUNT_PREVIEW"] == "1" { UAccountView().preferredColorScheme(.dark) }
            else if ProcessInfo.processInfo.environment["TELLY_U_CATALOGUE_PREVIEW"] == "1" { UCatalogueValidationView().preferredColorScheme(.dark) }
            else if ProcessInfo.processInfo.environment["TELLY_C4_PREVIEW"] != nil { Channel4Preview().preferredColorScheme(.dark) }
            else if ProcessInfo.processInfo.environment["TELLY_UI_PREVIEW"] == "card-review" { ProgrammeCardReview().preferredColorScheme(.dark) }
            else if ProcessInfo.processInfo.environment["TELLY_UI_PREVIEW"] == "itv-programme" || ProcessInfo.processInfo.environment["TELLY_UI_PREVIEW"] == "itv-collection" { ITVProgrammePreview().preferredColorScheme(.dark) }
            else if ProcessInfo.processInfo.environment["TELLY_PLAYER_LAYOUT"] == "1" { PlayerLayoutValidationView().preferredColorScheme(.dark) }
            else if ProcessInfo.processInfo.environment["TELLY_UHD_LAYOUT"] == "1" { UHDLayoutValidationView().preferredColorScheme(.dark) }
            else if ProcessInfo.processInfo.environment["TELLY_IDENTITY_VALIDATE"] == "1" { IdentityValidationView().preferredColorScheme(.dark) }
            else if ProcessInfo.processInfo.environment["TELLY_EXTRAS_VALIDATE"] == "1" { ExtrasValidationView().preferredColorScheme(.dark) }
            else if ProcessInfo.processInfo.environment["TELLY_PROGRESS_VALIDATE"] == "1" { ProgressValidationView().preferredColorScheme(.dark) }
            else if ["detail", "history", "programme"].contains(ProcessInfo.processInfo.environment["TELLY_UI_PREVIEW"] ?? "") { HistoryLayoutValidationView().preferredColorScheme(.dark) }
            else if ProcessInfo.processInfo.environment["TELLY_UHD_VALIDATE"] == "1" { UHDValidationView().preferredColorScheme(.dark) }
            else { HomeView().preferredColorScheme(.dark) }
            #else
            HomeView().preferredColorScheme(.dark)
            #endif
        }
    }
}
struct ProgrammeCard: View {
    let programme: Programme
    /// Watched episodes get a WATCHED mark and dimmed artwork; part-watched ones a progress line.
    var progress: EpisodeProgress? = nil
    /// Shown above the episode where the card stands apart from its programme's page (Saved).
    var showTitle: String? = nil
    @Environment(\.isFocused) private var focused
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ProgrammeThumbnail(url: programme.image, uhd: programme.uhdListed == true, hdr: programme.hdrListed == true, provider: programme.provider)
                .opacity(progress?.completed == true && !focused ? 0.55 : 1)
                .overlay(alignment: .topLeading) {
                    if progress?.completed == true {
                        Label("WATCHED", systemImage: "checkmark").font(.system(size: 17, weight: .bold)).labelStyle(.titleAndIcon)
                            .padding(.horizontal, 10).padding(.vertical, 5).foregroundStyle(.white)
                            .background(TellyColour.watched, in: Capsule()).padding(10)
                    }
                }
                .overlay(alignment: .bottom) {
                    if let progress, !progress.completed, progress.fraction > 0.02 {
                        GeometryReader { geometry in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(.white.opacity(0.3))
                                Rectangle().fill(TellyColour.blue).frame(width: geometry.size.width * progress.fraction)
                            }
                        }.frame(height: 6).clipShape(Capsule()).padding(.horizontal, 10).padding(.bottom, 10)
                    }
                }
                .accessibilityValue(progress?.completed == true ? "Watched" : progress.map { $0.fraction > 0.02 ? "\(Int($0.fraction * 100))% watched" : "" } ?? "")
            if let showTitle {
                VStack(alignment: .leading, spacing: 4) {
                    Text(showTitle).font(.tellyCard).lineLimit(1)
                    Text(programme.episodeSubtitle ?? programme.title).font(.tellyCaption).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth: .infinity, minHeight: 64, maxHeight: 64, alignment: .topLeading)
            } else {
                Text(programme.episodeSubtitle ?? programme.title).font(.tellyCard).lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 64, maxHeight: 64, alignment: .topLeading)
            }
            HStack {
                if let date = AirDate.short(programme) { Text(date).font(.tellyCaption).foregroundStyle(.secondary).lineLimit(1) }
                Spacer(minLength: 12)
                ProviderBadge(provider: programme.provider, subdued: true)
            }.frame(minHeight: 40)
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
    }
}
struct DetailView: View {
    @StateObject private var state = DetailViewState()
    let programme: Programme
    var show: CatalogueShow? = nil
    @ObservedObject var library: Library
    @StateObject private var playback = PlaybackModel()
    @State private var channel5Pairing = false
    @State private var uPairing = false
    @EnvironmentObject private var history: WatchHistory
    @Environment(\.dismiss) private var dismiss
    private var details: Programme { state.fresh ?? programme }
    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            Text(programme.showTitle ?? programme.title).font(.tellyTitle)
            if let subtitle = programme.episodeSubtitle, !subtitle.isEmpty { Text(subtitle).font(.tellySubheading) }
            ProviderBadge(provider: programme.provider)
            Text(programme.summary).font(.tellyBody).lineSpacing(4)
            HStack(spacing: 18) {
                if details.uhdListed == true { UHDListedBadge(hdr: details.hdrListed == true) }
                if let duration = details.durationText, !duration.isEmpty { Text(duration).font(.tellyBody).foregroundStyle(.secondary) }
                // The programme's own date comes first: it is the TV broadcast, where the fresh BBC details may only have the iPlayer date.
                if let aired = AirDate.label(programme) ?? AirDate.label(details) { Text(aired).font(.tellyBody).foregroundStyle(.secondary) }
            }
            if details.uhdListed == true && !UHDIdentityVault.isConfigured {
                Text("Connect TwinVine in Settings to enable 4K playback. Until then, this episode will play in HD.")
                    .font(.tellyBody).foregroundStyle(.secondary)
            }
            if let guidance = programme.guidance, !guidance.isEmpty { Text(guidance).font(.tellyBody).foregroundStyle(.orange) }
            if history.resumePosition(for: programme.id) > 0 {
                Text("Your saved position will resume automatically.").font(.tellyBody).foregroundStyle(.secondary)
            }
            if programme.premium == true { Text(programme.provider == .channel4 ? "Channel 4+ · subscription playback is not available in this build." : "ITV Premium · account playback is not available in this build.").font(.tellyBody).foregroundStyle(.orange) }
            Text(playback.status).font(.tellyBody).foregroundStyle(.secondary)
            if let error = playback.error { Text(error).foregroundStyle(.orange).font(.tellyBody) }
            HStack(spacing: 24) {
                Button {
                    playback.start(programme, history: history, show: show) { state.playing = true }
                } label: {
                    Image(systemName: "play.fill").font(.system(size: 27)).frame(width: 32, height: 36)
                }.accessibilityLabel(playback.loading ? "Finding the best stream" : "Play at the best available quality")
                    .disabled(playback.loading || programme.premium == true).buttonStyle(OutlinedActionButtonStyle(square: true))
                if !playback.loading, history.resumePosition(for: programme.id) > 0 {
                    Button("Start over") { playback.start(programme, history: history, show: show, restart: true) { state.playing = true } }
                }
                if !playback.loading {
                    let watched = history.progress(for: programme.id)?.completed == true
                    Button(watched ? "Mark unwatched" : "Mark watched") { history.setWatched(programme.id, !watched) }
                }
                if playback.loading { Button("Cancel") { playback.stop() } }
                EpisodeBookmarkButton(programme: programme, show: show, library: library)
                Button("Close") { dismiss() }
            }.buttonStyle(OutlinedActionButtonStyle())
        }.padding(70)
        .task {
            #if DEBUG
            if ProcessInfo.processInfo.environment["TELLY_UI_PREVIEW"] == "detail" { return }
            #endif
            if programme.provider == .bbc { state.fresh = try? await PlaybackExtrasAPI().programme(programme.id) }
        }
        .onChange(of: playback.uSignInRequired) { _,required in if required { uPairing = true } }
        .sheet(isPresented:$uPairing,onDismiss:{
            if UAccountModel.shared.signedIn { playback.start(programme,history:history,show:show) { state.playing = true } }
        }) { UAccountView() }
        .onChange(of: playback.channel5SignInRequired) { _, required in if required { channel5Pairing = true } }
        .sheet(isPresented: $channel5Pairing, onDismiss: {
            if Channel5AccountModel.shared.signedIn { playback.start(programme, history: history, show: show) { state.playing = true } }
        }) { Channel5AccountView() }
        .fullScreenCover(isPresented: $state.playing, onDismiss: { playback.stop() }) { PlaybackScreen(model: playback) }
        .onDisappear { if !state.playing { playback.stop() } }
    }
}
@MainActor final class DetailViewState: ObservableObject {
    @Published var playing = false
    @Published var fresh: Programme?
}
struct UHDListedBadge: View {
    var hdr = false
    var body: some View {
        Text("4K").font(.system(size: 19, weight: .bold)).padding(.horizontal, 10).padding(.vertical, 5)
            .background(.black.opacity(0.85)).foregroundStyle(.white).cornerRadius(6)
            .accessibilityLabel("BBC lists a 4K version")
    }
}

/// Neutral action buttons use a clear surface; focus uses a stronger
/// white outline, keeping all buttons the same height even when focused.
struct OutlinedActionButtonStyle: ButtonStyle {
    var square = false
    func makeBody(configuration: Configuration) -> some View {
        OutlinedActionSurface(content: configuration.label, pressed: configuration.isPressed, square: square)
    }
}
// focused = solid white + dark text + lift (an outline alone was hard to see moving down a list); unfocused = faint fill.
private struct OutlinedActionSurface<Content: View>: View {
    let content: Content
    let pressed: Bool
    let square: Bool
    @Environment(\.isFocused) private var focused
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        content.font(.tellyButton).foregroundStyle(focused ? Color.black : Color.white)
            .padding(.horizontal, square ? 0 : 32).frame(width: square ? 66 : nil, height: 66)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(focused ? Color.white : Color.white.opacity(0.1)))
            .scaleEffect(pressed ? 0.97 : focused ? 1.06 : 1)
            .shadow(color: .black.opacity(focused ? 0.45 : 0), radius: 16, y: 8)
            .opacity(enabled ? 1 : 0.4)
            .animation(.easeOut(duration: 0.15), value: focused)
            .focusEffectDisabled()
    }
}

/// Saves just this episode. A one-off (a film, say) is its own programme, so it is saved as that.
struct EpisodeBookmarkButton: View {
    let programme: Programme
    let show: CatalogueShow?
    @ObservedObject var library: Library
    private var oneOff: CatalogueShow? { show?.singleEpisode == true ? show : nil }
    private var saved: Bool { oneOff.map { library.contains($0) } ?? library.contains(programme) }
    private var title: String { oneOff != nil ? (saved ? "Saved" : "Save") : saved ? "Episode saved" : "Save episode" }
    var body: some View {
        Button {
            if let oneOff { library.toggle(oneOff) } else { library.toggle(programme, in: show) }
        } label: {
            Label(title, systemImage: saved ? "bookmark.fill" : "bookmark")
        }.accessibilityLabel(oneOff != nil ? (saved ? "Remove from Saved" : "Save") : saved ? "Remove saved episode" : "Save episode")
            .accessibilityIdentifier("save-episode")
    }
}

/// Saves the whole programme; sits at the start of the series row on its page.
struct ProgrammeBookmarkButton: View {
    let show: CatalogueShow
    @ObservedObject var library: Library
    private var saved: Bool { library.contains(show) }
    var body: some View {
        Button { library.toggle(show) } label: {
            Label(saved ? "Saved" : "Save", systemImage: saved ? "bookmark.fill" : "bookmark")
        }.tint(saved ? TellyColour.blue : .gray)
            .accessibilityLabel(saved ? "Remove saved programme" : "Save programme")
            .accessibilityIdentifier("save-programme")
    }
}
