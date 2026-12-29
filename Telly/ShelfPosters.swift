// SPDX-License-Identifier: GPL-3.0-or-later
import CryptoKit
import UIKit
import Vision

/// Makes the posters for the Apple TV home screen: a programme's proper 2:3 artwork with its channel's logo lightly in
/// the corner, saved where the Top Shelf extension can read it.
actor ShelfPosters {
    static let shared = ShelfPosters()
    private typealias Found = (image: UIImage, source: URL, proper: Bool)
    private static let size = CGSize(width: 800, height: 1200)
    private static let day: TimeInterval = 86400
    private var working = false
    /// When a card's picture last couldn't be had, so that it isn't asked for every few seconds.
    private var failed = [String: Date]()

    /// True when there is a new poster to show.
    func make(_ cards: [ShelfPoster.Card]) async -> Bool {
        guard !working, let folder = TellyShared.posterFolder else { return false }
        working = true
        defer { working = false }
        var made = TellyShared.shelfPosters, changed = false
        for card in cards {
            if Task.isCancelled { break }
            if await PlaybackActivity.active { break }
            let old = made[card.id].flatMap { TellyShared.poster($0.file) == nil ? nil : $0 }
            if let old, Self.isCurrent(old, card) { continue }
            if let last = failed[card.id], Date().timeIntervalSince(last) < 600 { continue }
            let found = await find(card)
            // Leaving Telly cuts a lookup short, and what it had by then may be only the second-best picture.
            if Task.isCancelled { break }
            guard let found else { failed[card.id] = Date(); continue }
            // Nor does a cut picture ever take the place of a real poster.
            if let old, old.source == found.source || (old.proper && !found.proper) {
                made[card.id] = ShelfPosterFile(file: old.file, source: old.source, proper: old.proper, checked: Date())
                TellyShared.shelfPosters = made
                continue
            }
            // A new picture gets a new name, or the home screen would go on showing the one it has.
            let name = SHA256.hash(data: Data((card.id + found.source.absoluteString).utf8)).prefix(12).map { String(format: "%02x", $0) }.joined() + ".jpg"
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let data = Self.draw(found, logo: ContentProvider.of(card.id).logo),
                  (try? data.write(to: folder.appendingPathComponent(name), options: .atomic)) != nil else { failed[card.id] = Date(); continue }
            made[card.id] = ShelfPosterFile(file: name, source: found.source, proper: found.proper, checked: Date())
            TellyShared.shelfPosters = made
            changed = true
        }
        if !changed { tidy(folder, keeping: Set(cards.map(\.id)), &made) }
        return changed
    }
    /// Deletes posters that neither the next cards nor those on the home screen use.
    private func tidy(_ folder: URL, keeping wanted: Set<String>, _ made: inout [String: ShelfPosterFile]) {
        let shown = Set(TellyShared.shelfEntries.compactMap(\.poster))
        let kept = made.filter { wanted.contains($0.key) || shown.contains($0.value.file) }
        if kept.count != made.count { made = kept; TellyShared.shelfPosters = kept }
        let files = Set(kept.values.map(\.file)).union(shown)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !files.contains(name) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }
    private static func isCurrent(_ old: ShelfPosterFile, _ card: ShelfPoster.Card) -> Bool {
        let age = Date().timeIntervalSince(old.checked)
        // The lookup may only have failed for the moment.
        guard old.proper else { return age < day / 24 }
        // Broadcasters change their posters, for a new series or for Christmas.
        if let known = ShelfPoster.proper(card), known != old.source { return age < day }
        return age < 14 * day
    }

    // MARK: Finding the picture

    /// The broadcaster's poster, then TVmaze's, then the best other picture there is.
    private func find(_ card: ShelfPoster.Card) async -> Found? {
        func poster(_ url: URL?) async -> Found? {
            guard let url, let image = try? await ProgrammeArtworkLoader.shared.image(url, maxPixels: 1200),
                  (0.55...0.8).contains(image.size.width / max(1, image.size.height)) else { return nil }
            return (image, url, true)
        }
        if let found = await poster(ShelfPoster.proper(card)) { return found }
        var card = card
        // The BBC puts posters on a programme's episodes, and what was saved or watched earlier doesn't have them.
        if ContentProvider.of(card.id) == .bbc, let fresh = try? await DiscoveryAPI().show(card.id) {
            if let found = await poster(fresh.portraitImage) { return found }
            card = .init(id: card.id, show: card.show ?? fresh, plain: card.plain ?? fresh.episodes.first?.programme.image)
        }
        if let show = card.show, let found = await poster(await AirDateService.shared.poster(show)) { return found }
        for url in ShelfPoster.others(card) {
            if let image = try? await ProgrammeArtworkLoader.shared.image(url, maxPixels: 1920) { return (image, url, false) }
        }
        return nil
    }

    // MARK: Drawing

    private static func draw(_ found: Found, logo name: String) -> Data? {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let picture = found.image.size
        guard picture.width > 0, picture.height > 0 else { return nil }
        let fill = max(size.width / picture.width, size.height / picture.height)
        let drawn = CGSize(width: picture.width * fill, height: picture.height * fill)
        // A cut of a wide picture keeps what the eye goes to; a poster only loses a sliver from its edges.
        let middle = found.proper ? 0.5 : found.image.cgImage.map(centre) ?? 0.5
        let left = min(max(middle * drawn.width - size.width / 2, 0), drawn.width - size.width)
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.88) { context in
            found.image.draw(in: CGRect(x: -left, y: (size.height - drawn.height) / 2, width: drawn.width, height: drawn.height))
            guard let logo = badge(name) else { return }
            let place = CGRect(x: size.width - 44 - logo.size.width, y: 44, width: logo.size.width, height: logo.size.height)
            let point = CGPoint(x: place.midX, y: place.midY)
            let colours = [UIColor.black.withAlphaComponent(0.5).cgColor, UIColor.black.withAlphaComponent(0).cgColor] as CFArray
            if let shade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours, locations: [0, 1]) {
                context.cgContext.drawRadialGradient(shade, startCenter: point, startRadius: 0, endCenter: point, endRadius: 260, options: [])
            }
            logo.draw(in: place, blendMode: .normal, alpha: 0.85)
        }
    }
    /// The channel's logo in white.
    private static func badge(_ name: String) -> UIImage? {
        guard let logo = UIImage(named: name), logo.size.height > 0 else { return nil }
        let scale = min(68 / logo.size.height, 184 / logo.size.width)
        let target = CGSize(width: logo.size.width * scale, height: logo.size.height * scale)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            logo.draw(in: CGRect(origin: .zero, size: target))
            UIColor.white.setFill()
            UIRectFillUsingBlendMode(CGRect(origin: .zero, size: target), .sourceIn)
        }
    }
    /// How far across a picture its subject is, from 0 to 1.
    private static func centre(of picture: CGImage) -> CGFloat {
        let request = VNGenerateAttentionBasedSaliencyImageRequest()
        try? VNImageRequestHandler(cgImage: picture).perform([request])
        let found = request.results?.first?.salientObjects?.map(\.boundingBox) ?? []
        guard let first = found.first else { return 0.5 }
        return found.dropFirst().reduce(first) { $0.union($1) }.midX
    }
}

extension TopShelfFeed {
    /// Makes any posters still missing for the cards that would be shown now, and shows them.
    static func makePosters(records: [WatchRecord], saved: [CatalogueShow], kids: Bool) async {
        guard TellyShared.shelfProgrammes, !PlaybackActivity.active else { return }
        if await ShelfPosters.shared.make(posterCards(records: records, saved: saved, kids: kids)) {
            publish(records: records, saved: saved, kids: kids)
        }
    }
}
