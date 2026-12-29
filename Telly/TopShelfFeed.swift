// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
#if os(tvOS)
import TVServices
#endif

/// The groups of programme cards, in the order they start in.
enum ShelfPart: String, Codable, CaseIterable {
    case watching, saved, featured
    var title: String { switch self { case .watching: return "Continue Watching"; case .saved: return "Saved"; case .featured: return "Featured" } }
    var note: String {
        switch self {
        case .watching: return "Part-watched episodes and the next one up"
        case .saved: return "Programmes you have saved"
        case .featured: return "What the channels are promoting"
        }
    }
}

/// Settings › Apple TV Home Screen: which programmes appear. Only the app needs these, so they stay out of the App Group.
struct ShelfChoices: Codable, Equatable {
    static let broadcasters: [ContentProvider] = [.bbc, .itv, .channel4, .channel5, .u]
    static let limits = [5, 10, 15, 20, 25]
    private static let key = "shelfChoices-v1"
    var order = ShelfPart.allCases
    var off: Set<ShelfPart> = []
    /// Broadcasters left out of Featured.
    var excluded: Set<String> = []
    var limit = 15

    static func load(_ defaults: UserDefaults = .standard) -> ShelfChoices {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(ShelfChoices.self, from: $0) } ?? ShelfChoices()
    }
    func save(_ defaults: UserDefaults = .standard) { defaults.set(try? JSONEncoder().encode(self), forKey: Self.key) }

    func isOn(_ part: ShelfPart) -> Bool { !off.contains(part) }
    /// The last part that is on can't be turned off: with nothing to show, the shelf would only have the live channels.
    func canTurnOff(_ part: ShelfPart) -> Bool { !isOn(part) || off.count < ShelfPart.allCases.count - 1 }
    mutating func set(_ part: ShelfPart, on: Bool) {
        if on { off.remove(part) } else if canTurnOff(part) { off.insert(part) }
    }
    /// One place up (-1) or down (+1).
    func canMove(_ part: ShelfPart, by step: Int) -> Bool { order.firstIndex(of: part).map { order.indices.contains($0 + step) } ?? false }
    mutating func move(_ part: ShelfPart, by step: Int) {
        guard canMove(part, by: step), let index = order.firstIndex(of: part) else { return }
        order.swapAt(index, index + step)
    }
    /// The broadcasters Featured draws on: those chosen that Networks hasn't turned off. If that leaves none,
    /// all that Networks leaves on.
    func channels(hidden: Set<String>) -> [ContentProvider] {
        let shown = Self.broadcasters.filter { !hidden.contains($0.rawValue) }
        let chosen = shown.filter { !excluded.contains($0.rawValue) }
        return chosen.isEmpty ? shown : chosen
    }
    /// The last one chosen stays on.
    mutating func set(_ channel: ContentProvider, on: Bool, hidden: Set<String>) {
        var chosen = Set(channels(hidden: hidden))
        if on { chosen.insert(channel) } else { chosen.remove(channel) }
        guard !chosen.isEmpty else { return }
        // Hidden broadcasters keep their choice for when Networks turns them back on.
        for shown in Self.broadcasters where !hidden.contains(shown.rawValue) {
            if chosen.contains(shown) { excluded.remove(shown.rawValue) } else { excluded.insert(shown.rawValue) }
        }
    }
    /// The parts that are on, in their order, sharing the space.
    func cards(watching: [ShelfEntry], saved: [ShelfEntry], featured: [ShelfEntry], hidden: Set<String>) -> [ShelfEntry] {
        let chosen = Set(channels(hidden: hidden))
        let promoted = featured.filter { chosen.contains(ContentProvider.of($0.id)) }
        let rows = order.filter(isOn).map { part -> [ShelfEntry] in
            switch part {
            case .watching: return watching
            case .saved: return saved
            case .featured: return promoted
            }
        }
        return ShelfEntry.share(rows, limit: limit)
    }
}

/// The picture for a programme's card: the broadcaster's own poster, or else a 2:3 cut of a wide picture.
enum ShelfPoster {
    /// What a card's poster can be found from.
    struct Card { let id: String, show: CatalogueShow?, plain: URL? }
    /// The broadcaster's 2:3 poster, when its address is known without asking. Channel 4's are square.
    static func proper(_ card: Card) -> URL? {
        switch ContentProvider.of(card.id) {
        case .bbc, .u: return card.show?.portraitImage
        case .itv: return [card.show?.image, card.plain].lazy.compactMap { $0 }.filter { $0.host == "ovp.itv.com" }.compactMap(cut).first
        case .channel5: return card.show?.portraitImage ?? URL(string: "https://api-images.channel5.com/otis/images/show/\(card.id.dropFirst(3))/400x600.jpg")
        case .channel4: return nil
        }
    }
    /// Pictures of other shapes, best first, for when there is no poster anywhere.
    static func others(_ card: Card) -> [URL] {
        ([card.show?.portraitImage] + inOrder(card.show, card.plain)).compactMap { $0 }.map(ArtworkSize.screen)
    }
    private static func inOrder(_ show: CatalogueShow?, _ plain: URL?) -> [URL?] {
        // The BBC's programme pictures carry the title right across them, so a cut would slice through it.
        plain?.host == "ichef.bbci.co.uk" ? [plain, show?.image] : [show?.image, plain]
    }
    /// `plain` is a picture without the title written on it: an episode still, or Home's artwork.
    static func picture(for show: CatalogueShow?, plain: URL?) -> URL? {
        if let poster = show?.portraitImage { return poster }
        let pictures = inOrder(show, plain).compactMap { $0 }
        // A programme with no picture that can be cut keeps its wide one rather than being left off.
        return pictures.lazy.compactMap(cut).first
            ?? pictures.first.map { $0.host == "ic.c4assets.com" ? ArtworkSize.screen($0) : ArtworkSize.card($0) }
    }
    /// Nil where the image server can't do it. Channel 4's and U's only squeeze a picture into a new shape.
    private static func cut(_ url: URL) -> URL? {
        switch url.host {
        case "ichef.bbci.co.uk": return replacing(#"/ic/\d+x\d+/"#, in: url, with: "/ic/640x960/")
        case "api-images.channel5.com": return replacing(#"/\d+x\d+(?=\.jpg$)"#, in: url, with: "/400x600")
        case "ovp.itv.com":
            // ITV has real posters under the same address as its wide pictures.
            guard let tall = replacing(#"/itv_hub/[^/?]+/\d+x\d+"#, in: url, with: "/itv_hub/07_RailTilePortrait/2x3"),
                  var parts = URLComponents(url: tall, resolvingAgainstBaseURL: false) else { return nil }
            // Without the title treatment ITV can answer with a blank background.
            parts.queryItems = (parts.queryItems ?? []).filter { !["treatment", "w", "h"].contains($0.name) }
                + [URLQueryItem(name: "treatment", value: "title"), URLQueryItem(name: "w", value: "600"), URLQueryItem(name: "h", value: "900")]
            return parts.url
        default: return nil
        }
    }
    private static func replacing(_ pattern: String, in url: URL, with text: String) -> URL? {
        let address = url.absoluteString
        guard let range = address.range(of: pattern, options: .regularExpression) else { return nil }
        return URL(string: address.replacingCharacters(in: range, with: text))
    }
}

/// Fills the Top Shelf from Continue Watching, Saved and what Home features.
@MainActor enum TopShelfFeed {
    private static let featuredKey = "shelfFeatured-v1", showsKey = "shelfShows-v1"
    /// What Home is featuring, set by Home. It is remembered, so it is still here after Featured has been switched
    /// off and on again, or in a launch that never opens Home.
    static var featured: [HomeFeature] {
        get { UserDefaults.standard.data(forKey: featuredKey).flatMap { try? JSONDecoder().decode([HomeFeature].self, from: $0) } ?? [] }
        set { if !newValue.isEmpty { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: featuredKey) } }
    }

    /// Called as the app is left, just before the home screen appears.
    static func publish(records: [WatchRecord], saved: [CatalogueShow], kids: Bool) {
        guard let defaults = TellyShared.defaults else { return }
        let old = TellyShared.shelfEntries, oldShows = shows, posters = TellyShared.shelfPosters
        let new = chosen(records: records, saved: saved, kids: kids).map { entry in
            var entry = entry; entry.poster = posters[entry.id]?.file; return entry
        }
        guard new != old else { return }
        let known = Dictionary((saved + (kids ? [] : featured).map(\.show)).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let kept = Dictionary(uniqueKeysWithValues: new.filter { !$0.resumes }.compactMap { entry in
            (known[entry.id] ?? oldShows[entry.id]).map { (entry.id, $0) }
        })
        defaults.set(try? JSONEncoder().encode(kept), forKey: showsKey)
        TellyShared.shelfEntries = new
        reload()
    }
    private static func chosen(records: [WatchRecord], saved: [CatalogueShow], kids: Bool) -> [ShelfEntry] {
        let hidden = Set(TellyShared.hiddenNetworks)
        return ShelfChoices.load().cards(watching: entries(records: records), saved: entries(saved: saved),
                                         featured: entries(featured: kids ? [] : featured, hidden: hidden), hidden: hidden)
    }
    /// The cards that would be shown now, with what is known about their pictures.
    static func posterCards(records: [WatchRecord], saved: [CatalogueShow], kids: Bool) -> [ShelfPoster.Card] {
        var known = [String: ShelfPoster.Card]()
        func add(_ id: String, _ show: CatalogueShow?, _ plain: URL?) {
            // The same programme can be on two rows, and only one of them may know its poster.
            guard let first = known[id] else { known[id] = .init(id: id, show: show, plain: plain); return }
            known[id] = .init(id: id, show: first.show?.portraitImage == nil ? show ?? first.show : first.show, plain: first.plain ?? plain)
        }
        for record in records { add(record.id, record.show, (record.target ?? record.episode.programme).image) }
        for show in saved { add(show.id, show, show.episodes.first?.programme.image) }
        for feature in kids ? [] : featured { add(feature.show.id, feature.show, feature.image) }
        return chosen(records: records, saved: saved, kids: kids).compactMap { known[$0.id] }
    }
    static func setProgrammes(_ on: Bool) { TellyShared.shelfProgrammes = on; reload() }
    private static func reload() {
        #if os(tvOS)
        TVTopShelfContentProvider.topShelfContentDidChange()
        #endif
    }
    private static var shows: [String: CatalogueShow] {
        TellyShared.defaults?.data(forKey: showsKey).flatMap { try? JSONDecoder().decode([String: CatalogueShow].self, from: $0) } ?? [:]
    }
    /// The programme behind a card. Only programmes on the shelf can be opened by a link.
    static func show(_ id: String) -> CatalogueShow? { shows[id] }

    static func entries(records: [WatchRecord]) -> [ShelfEntry] {
        records.compactMap { record in
            // A finished programme with nothing next has nothing to play.
            guard let episode = record.completed ? record.nextEpisode : record.episode,
                  let image = ShelfPoster.picture(for: record.show, plain: episode.programme.image) else { return nil }
            return ShelfEntry(id: record.id, title: record.show?.title ?? episode.programme.showTitle ?? episode.programme.title,
                              row: ShelfPart.watching.title, image: image,
                              progress: record.completed ? nil : record.fraction, resumes: true)
        }
    }
    static func entries(saved: [CatalogueShow]) -> [ShelfEntry] {
        saved.compactMap { show in
            ShelfPoster.picture(for: show, plain: show.episodes.first?.programme.image).map { entry(show, .saved, image: $0) }
        }
    }
    static func entries(featured: [HomeFeature], hidden: Set<String>) -> [ShelfEntry] {
        featured.filter { !hidden.contains($0.show.provider.rawValue) }.compactMap { feature in
            ShelfPoster.picture(for: feature.show, plain: feature.image).map { entry(feature.show, .featured, image: $0) }
        }
    }
    private static func entry(_ show: CatalogueShow, _ part: ShelfPart, image: URL) -> ShelfEntry {
        ShelfEntry(id: show.id, title: show.title, row: part.title, image: image)
    }
}
