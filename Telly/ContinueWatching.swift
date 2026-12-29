// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The screen it is on hosts `player`, so the loading note shows even when this row has scrolled out of sight.
struct ContinueWatchingRow: View {
    @EnvironmentObject private var history: WatchHistory
    @ObservedObject var catalogue: CatalogueStore
    let player: EpisodePlayer
    var body: some View {
        if !history.records.isEmpty {
            VStack(alignment: .leading, spacing: 18) {
                Text("Continue Watching").font(.tellyHeading)
                if let warning = history.warning { Text(warning).font(.tellyBody).foregroundStyle(.orange) }
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 28) {
                        ForEach(history.records) { record in
                            Button { open(record) } label: { ContinueCard(record: record).frame(width: 390) }
                                .buttonStyle(ProgrammeCardStyle())
                                .contextMenu { Button("Remove from Continue Watching") { history.remove(record.id) } }
                        }
                    }.padding(.vertical, 30).padding(.horizontal, 24)
                }.scrollClipDisabled().padding(.horizontal, -24)
            }
            .onChange(of: history.resumeRequest, initial: true) { _, id in
                guard let id else { return }
                history.resumeRequest = nil
                if let record = history.records.first(where: { $0.id == id }) { open(record) }
            }
        }
    }
    private func open(_ record: WatchRecord) { player.resume(record, history: history, catalogue: catalogue) }
}
struct ContinueCard: View {
    let record: WatchRecord
    private var episode: CatalogueEpisode { record.completed ? record.nextEpisode ?? record.episode : record.episode }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ProgrammeThumbnail(url: episode.programme.image ?? record.show?.image, uhd: episode.programme.uhdListed == true, hdr: episode.programme.hdrListed == true, provider: episode.programme.provider)
            Text(record.show?.title ?? episode.programme.showTitle ?? episode.programme.title)
                .font(.tellyCard).lineLimit(1).frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32, alignment: .leading)
            Text(episode.subtitle).font(.tellyCaption).foregroundStyle(.secondary).lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 28, maxHeight: 28, alignment: .leading)
            ProgressView(value: record.completed ? 0 : record.fraction).tint(Color(white: 0.75))
                .opacity(record.completed ? 0 : 1).accessibilityHidden(record.completed)
            HStack {
                Text(record.completed ? (record.nextEpisode == nil ? "Check for next episode" : "Up next") : "Resume · \(record.remainingMinutes) min left")
                    .font(.tellyCaption).foregroundStyle(.white).lineLimit(1)
                Spacer(minLength: 12)
                ProviderBadge(provider: episode.programme.provider, subdued: true)
            }.frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40, alignment: .leading)
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
    }
}
