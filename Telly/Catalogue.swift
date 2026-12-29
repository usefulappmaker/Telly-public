// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

struct CatalogueEpisode: Codable, Identifiable, Hashable {
    let programme: Programme
    let subtitle: String
    let duration: String
    let sliceID: String
    let seriesTitle: String
    var parentPosition: Int? = nil
    var broadcastDate: String? = nil
    var id: String { programme.id }
    /// "Episode 3 · Name" for every broadcaster that supplies a number. A name that already says which episode it
    /// is ("Episode 3", "Episode 3 - The Verdict", "Series 4 Episode 3") is not numbered a second time.
    static func label(number: Int?, name: String?) -> String {
        let name = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let number, number > 0 else { return name.isEmpty ? "Episode" : name }
        if name.isEmpty || name.caseInsensitiveCompare("Episode") == .orderedSame { return "Episode \(number)" }
        // The broadcaster's own "Episode 3 - Name" or "3. Name" takes the same form as the rest.
        let own = "^(?:episode\\s+\(number)\\s*(?:[:.·–-]\\s*|$)|\(number)\\.\\s+)"
        if let prefix = name.range(of: own, options: [.regularExpression, .caseInsensitive]) {
            let rest = name[prefix.upperBound...]
            return rest.isEmpty ? "Episode \(number)" : "Episode \(number) · \(rest)"
        }
        if name.range(of: #"\bepisode\s+\d+\b"#, options: [.regularExpression, .caseInsensitive]) != nil { return name }
        return "Episode \(number) · \(name)"
    }
}
/// An episode as its card names it, under a button that already names the series: "Episode 5" and "The Story".
/// A daily programme's badge is its date. Anything not recognised is kept whole as the name, and words in front of
/// a number are dropped only when the series button says them.
struct EpisodeLabel: Equatable {
    let badge: String?
    let name: String?
    // "25/12/2026 (Part 2)", "2008: 25/12/2008 - Part 1", "Late News: 27/12/2026"
    private static let dated = try! NSRegularExpression(pattern: #"^(?:(.+?): )??(\d{1,2})/(\d{1,2})/(\d{4})(?: (?:- )?([^\d\s-].*))?$"#)
    // "Thu, 24 Dec 2026"
    private static let worded = try! NSRegularExpression(pattern: #"^(?:(.+?): )??((?:[A-Z][a-z]{2},? )?\d{1,2} (?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) \d{4})$"#)
    // "Series 2: 5. The Story", "Series 1: Episode 3", "Episode 5 · Name", "Season 17: Shada: Part 6 (Animated)"
    private static let numbered = try! NSRegularExpression(pattern: #"^(?:(.+?): )??(?:(\d+)\. (.+)|(episode|part) (\d+)(?:(?: ·|:| -| –) (.+)| (\(.+\)))?)$"#, options: .caseInsensitive)
    private static func groups(_ expression: NSRegularExpression, _ text: String) -> [String?]? {
        guard let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<match.numberOfRanges).map { index -> String? in
            guard let range = Range(match.range(at: index), in: text) else { return nil }
            return String(text[range])
        }
    }
    private static func joined(_ parts: [String?], by separator: String) -> String? {
        let text = parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: separator)
        return text.isEmpty ? nil : text
    }
    /// What the words in front add to the series button.
    private static func context(_ prefix: String?, _ series: String) -> String? {
        guard let prefix, prefix != series else { return nil }
        return prefix.hasPrefix(series + ": ") ? String(prefix.dropFirst(series.count + 2)) : prefix
    }
    init(badge: String?, name: String?) { self.badge = badge; self.name = name }
    init(_ episode: CatalogueEpisode) {
        let text = episode.subtitle.trimmingCharacters(in: .whitespacesAndNewlines), series = episode.seriesTitle
        if let part = Self.groups(Self.dated, text), let day = part[2], let month = part[3], let year = part[4],
           let date = CategorySorting.date("\(year)-\(month)-\(day)") {
            var rest = part[5]
            if let words = rest, words.hasPrefix("("), words.hasSuffix(")") { rest = String(words.dropFirst().dropLast()) }
            let before = Self.context(part[1], series)
            self.init(badge: AirDate.day(date, short: true), name: Self.joined([before == year ? nil : before, rest], by: ": "))
        } else if let part = Self.groups(Self.worded, text) {
            self.init(badge: part[2], name: Self.context(part[1], series))
        } else if let part = Self.groups(Self.numbered, text) {
            let before = Self.context(part[1], series)
            if let number = part[2] {
                // "3. Episode 3" says it twice.
                let name = part[3]?.replacingOccurrences(of: "^episode \(number)(?:\\s*[:·–-]\\s*|$)", with: "", options: [.regularExpression, .caseInsensitive])
                self.init(badge: "Episode " + number, name: Self.joined([before, name], by: ": "))
            } else {
                let badge = Self.joined([part[4]?.capitalized, part[5]], by: " ")
                let name = Self.joined([before, part[6]], by: ": ")
                self.init(badge: badge, name: Self.joined([name, part[7]], by: " "))
            }
        } else { self.init(badge: nil, name: text.isEmpty ? nil : text) }
    }
}
struct CatalogueSeries: Identifiable {
    let id: String
    let title: String
    let episodes: [CatalogueEpisode]
}
struct CatalogueShow: Codable, Identifiable, Hashable {
    let id: String
    var title: String
    var summary: String
    var image: URL?
    var letter: String
    var channel: String
    var categories: [String]
    var expectedEpisodes: Int
    var singleEpisode: Bool
    var episodes: [CatalogueEpisode]
    var indexedAt: Date?
    var uhdListed: Bool? = nil
    var hdrListed: Bool? = nil
    var uhdEpisodeCount: Int? = nil
    var discoveryEpisodeID: String? = nil
    var providerURL: URL? = nil
    var portraitImage: URL? = nil
    var premium: Bool? = nil
    var catalogueDate: Date? = nil
    var productionYear: Int? = nil
    /// The broadcaster's own note of when the next episode arrives: "Watch new episode from Fri 1 Jan".
    var nextEpisodeLabel: String? = nil
    var series: [CatalogueSeries] {
        if let numbered = Self.seriesFromSubtitles(episodes) { return numbered }
        var order = [String](), groups = [String: [CatalogueEpisode]]()
        for e in episodes {
            if groups[e.sliceID] == nil { order.append(e.sliceID) }
            groups[e.sliceID, default: []].append(e)
        }
        return order.map { CatalogueSeries(id: $0, title: groups[$0]?.first?.seriesTitle ?? "Episodes", episodes: groups[$0] ?? []) }
    }
    /// Long-running programmes (Have I Got News for You) often come without series slices, so every episode lands
    /// in one list that opens at the oldest series. When the subtitles name two or more series ("Series 72:
    /// Episode 7"), group by them instead. Specials join the series broadcast nearest to them (within six weeks);
    /// any others form a Specials group, kept first so the newest series stays last (the default tab).
    static func seriesFromSubtitles(_ episodes: [CatalogueEpisode]) -> [CatalogueSeries]? {
        guard episodes.count > 1, Set(episodes.map(\.sliceID)).count == 1, let expression = try? NSRegularExpression(pattern: "^\\s*(?:series|season)\\s+(\\d+)\\b", options: .caseInsensitive) else { return nil }
        func number(_ episode: CatalogueEpisode) -> Int? {
            let text = episode.subtitle
            guard let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { return nil }
            return Int(text[range])
        }
        let iso = ISO8601DateFormatter(), fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func date(_ episode: CatalogueEpisode) -> Date? { episode.broadcastDate.flatMap { fractional.date(from: $0) ?? iso.date(from: $0) } }
        var groups = [Int: [CatalogueEpisode]](), loose = [CatalogueEpisode]()
        for episode in episodes { if let n = number(episode) { groups[n, default: []].append(episode) } else { loose.append(episode) } }
        guard groups.count >= 2 else { return nil }
        var specials = [CatalogueEpisode]()
        for episode in loose {
            guard let when = date(episode) else { specials.append(episode); continue }
            let nearest = groups.compactMap { n, list -> (Int, TimeInterval)? in
                let gaps = list.compactMap(date).map { abs($0.timeIntervalSince(when)) }
                return gaps.min().map { (n, $0) }
            }.min { $0.1 < $1.1 }
            if let nearest, nearest.1 <= 42 * 86400 { groups[nearest.0, default: []].append(episode) } else { specials.append(episode) }
        }
        func regrouped(_ e: CatalogueEpisode, _ id: String, _ title: String) -> CatalogueEpisode {
            CatalogueEpisode(programme: e.programme, subtitle: e.subtitle, duration: e.duration, sliceID: id, seriesTitle: title,
                             parentPosition: e.parentPosition, broadcastDate: e.broadcastDate)
        }
        let numbered = groups.keys.sorted().map { n in
            CatalogueSeries(id: "series-\(n)", title: "Series \(n)", episodes: (groups[n] ?? []).map { regrouped($0, "series-\(n)", "Series \(n)") })
        }
        let extra = specials.isEmpty ? [] : [CatalogueSeries(id: "specials", title: "Specials", episodes: specials.map { regrouped($0, "specials", "Specials") })]
        return extra + numbered
    }
}
/// Receives a programme with only some of its series, while the rest are still on their way.
typealias PartialShow = @Sendable (CatalogueShow) async -> Void
/// Broadcasters' pictures come in any size asked for; the catalogue asks for 640 wide, enough for a small card.
enum ArtworkSize {
    private static func sized(_ url: URL, _ width: Int, _ height: Int) -> URL {
        let sizes: [(host: String, from: String, to: String)] = [
            ("ichef.bbci.co.uk", "/ic/640x360/", "/ic/\(width)x\(height)/"),
            ("ovp.itv.com", "w=640", "w=\(width)"), ("ovp.itv.com", "h=360", "h=\(height)"),
            ("ic.c4assets.com", "resize=640:360", "resize=\(width):\(height)"),
            ("api-images.channel5.com", "/640x360.", "/\(width)x\(height)."),
        ]
        var text = url.absoluteString
        for size in sizes where url.host == size.host { text = text.replacingOccurrences(of: size.from, with: size.to) }
        return URL(string: text) ?? url
    }
    /// For the large episode cards and the home screen. Channel 5 takes many seconds over any size it hasn't made before.
    static func card(_ url: URL) -> URL { url.host == "api-images.channel5.com" ? url : sized(url, 960, 540) }
    /// To fill the screen. ITV's is also asked for without the title drawn on it.
    static func screen(_ url: URL) -> URL {
        let text = sized(url, 1920, 1080).absoluteString
        switch url.host {
        case "ovp.itv.com": return URL(string: text.replacingOccurrences(of: "treatment=title", with: "treatment=")) ?? url
        case "uktv-res.cloudinary.com": return URL(string: text.replacingOccurrences(of: "t_web_30_showcard_horizontal_l_2x_jpg", with: "t_web_30_hero_l_2x_jpg")) ?? url
        default: return URL(string: text) ?? url
        }
    }
}
struct CataloguePage {
    let shows: [CatalogueShow]
    let total: Int
    let page: Int
    let perPage: Int
}
struct EpisodePage {
    let episodes: [CatalogueEpisode]
    let total: Int
    let page: Int
    let perPage: Int
}
struct CatalogueAPI {
    static let letters = ["0-9"] + (97...122).compactMap { UnicodeScalar($0).map(String.init) }
    let fetch: (URL) async throws -> Data
    init(fetch: @escaping (URL) async throws -> Data = { try await BBCService().fetch($0) }) { self.fetch = fetch }
    static func image(_ raw: Any?) -> URL? {
        guard let s = raw as? String else { return nil }
        return URL(string: s.replacingOccurrences(of: "{recipe}", with: "640x360"))
    }
    static func portraitImage(_ raw: Any?) -> URL? {
        let images = raw as? [String: Any] ?? [:]
        guard let value = images["portrait"] as? String, !value.isEmpty else { return nil }
        return URL(string: value.replacingOccurrences(of: "{recipe}", with: "640x960"))
    }
    static func programmeImage(_ raw: Any?) -> URL? {
        let images = raw as? [String: Any] ?? [:]
        return ["promotional_with_logo", "standard", "promotional"].compactMap { key -> URL? in
            guard let value = images[key] as? String, !value.isEmpty else { return nil }
            return image(value)
        }.first
    }
    static func episodeImage(_ raw: Any?) -> URL? {
        let images = raw as? [String: Any] ?? [:]
        // Standard is the episode still; promotional artwork is often shared by the whole show.
        return ["standard", "promotional", "promotional_with_logo"].compactMap { key -> URL? in
            guard let value = images[key] as? String, !value.isEmpty else { return nil }
            return image(value)
        }.first
    }
    static func episode(_ value: [String: Any]) throws -> CatalogueEpisode {
        guard let id = value["id"] as? String, id.range(of: "^[a-z0-9]{8}$", options: .regularExpression) != nil, let title = value["title"] as? String else {
            throw BBCError.message("BBC's episode catalogue format has changed.")
        }
        let versions = value["versions"] as? [[String: Any]] ?? []
        let eligible = versions.filter { eligibleVersion($0) }
        let version = eligible.first(where: { $0["uhd"] as? Bool == true })
            ?? eligible.first(where: { $0["kind"] as? String == "original" }) ?? eligible.first ?? versions.first ?? [:]
        let subtitle = value["subtitle"] as? String ?? ""
        let slice = value["slice_id"] as? String ?? "episodes"
        let seriesTitle: String
        if slice != "episodes", let separator = subtitle.range(of: ": ") {
            seriesTitle = String(subtitle[..<separator.lowerBound])
        } else { seriesTitle = "Episodes" }
        let guidance = ((version["guidance"] as? [String: Any])?["text"] as? [String: Any])?["large"] as? String
        var p = Programme(id: id, title: subtitle.isEmpty ? title : "\(title) — \(subtitle)",
                          summary: ["large", "medium", "small"].compactMap { (value["synopses"] as? [String: Any])?[$0] as? String }.first ?? "",
                          image: episodeImage(value["images"]),
                          version: version["id"] as? String ?? "", guidance: guidance)
        p.uhdListed = !["available", ""].contains(value["status"] as? String ?? "") ? false : eligible.contains { $0["uhd"] as? Bool == true }
        p.hdrListed = version["hdr"] as? Bool
        p.firstBroadcast = version["first_broadcast"] as? String
        p.firstBroadcastDateTime = version["first_broadcast_date_time"] as? String
        p.durationText = (version["duration"] as? [String: Any])?["text"] as? String
        p.showID = value["tleo_id"] as? String
        p.showTitle = title
        p.episodeSubtitle = subtitle.isEmpty ? nil : subtitle
        return CatalogueEpisode(programme: p, subtitle: subtitle.isEmpty ? title : subtitle,
                                duration: (version["duration"] as? [String: Any])?["text"] as? String ?? "",
                                sliceID: slice, seriesTitle: seriesTitle, parentPosition: value["parent_position"] as? Int, broadcastDate: value["release_date_time"] as? String)
    }
    /// UHD can belong to a replacement edit, and the catalogue HDR flag is not an HLG test.
    static func eligibleVersion(_ version: [String: Any], now: Date = Date()) -> Bool {
        guard !["audio-described", "signed"].contains(version["kind"] as? String ?? "") else { return false }
        let availability = version["availability"] as? [String: Any] ?? [:]
        func date(_ key: String) -> Date? {
            guard let raw = availability[key] as? String else { return nil }
            let parser = ISO8601DateFormatter()
            if let date = parser.date(from: raw) { return date }
            parser.formatOptions.insert(.withFractionalSeconds)
            return parser.date(from: raw)
        }
        if let start = date("start"), start > now { return false }
        if let end = date("end"), end <= now { return false }
        return true
    }
    static func container(_ data: Data, key: String) throws -> [String: Any] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let body = root[key] as? [String: Any], body["elements"] is [[String: Any]],
              body["count"] is Int, body["page"] is Int, let perPage = body["per_page"] as? Int, perPage > 0 else {
            throw BBCError.message("BBC's catalogue is unavailable or its format has changed. Your saved catalogue is retained.")
        }
        return body
    }
    static func show(_ value: [String: Any], letter: String = "") throws -> CatalogueShow {
        guard let id = value["id"] as? String, id.range(of: "^[a-z0-9]{8}$", options: .regularExpression) != nil, let title = value["title"] as? String else {
            throw BBCError.message("A catalogue listing is missing its title or identifier.")
        }
        let children = try (value["initial_children"] as? [[String: Any]] ?? []).map(episode)
        let count = value["count"] as? Int ?? children.count
        let single = value["tleo_type"] as? String == "episode"
        var show = CatalogueShow(id: id, title: title,
            summary: (value["synopses"] as? [String: Any])?["medium"] as? String ?? "",
            image: programmeImage(value["images"]), letter: letter,
            channel: ((value["master_brand"] as? [String: Any])?["titles"] as? [String: Any])?["small"] as? String ?? "BBC",
            categories: value["categories"] as? [String] ?? [], expectedEpisodes: count, singleEpisode: single,
            episodes: children, indexedAt: single && children.count >= count ? Date() : nil)
        show.uhdListed = children.contains { $0.programme.uhdListed == true } ? true : nil
        show.hdrListed = children.contains { $0.programme.uhdListed == true && $0.programme.hdrListed == true }
        // The BBC's listings give most programmes no poster of their own, but their episodes carry one.
        show.portraitImage = ([value] + (value["initial_children"] as? [[String: Any]] ?? []))
            .lazy.compactMap { Self.portraitImage($0["images"]) }.first
        show.catalogueDate = CategorySorting.knownDate(show)
        return show
    }
    static func parseShows(_ data: Data, letter: String) throws -> CataloguePage {
        let body = try container(data, key: "atoz_programmes")
        let shows = try (body["elements"] as! [[String: Any]]).map { try Self.show($0, letter: letter) }
        return CataloguePage(shows: shows, total: body["count"] as! Int, page: body["page"] as! Int, perPage: body["per_page"] as! Int)
    }
    static func parseEpisodes(_ data: Data) throws -> EpisodePage {
        let body = try container(data, key: "programme_episodes")
        return EpisodePage(episodes: try (body["elements"] as! [[String: Any]]).map(episode),
                           total: body["count"] as! Int, page: body["page"] as! Int, perPage: body["per_page"] as! Int)
    }
    func details(_ show: CatalogueShow) async throws -> CatalogueShow {
        if show.singleEpisode && show.indexedAt != nil { return show }
        var result = show, page = 1, all = [CatalogueEpisode](), seen = Set<String>()
        while true {
            try Task.checkCancellation()
            let url = URL(string: "https://ibl.api.bbc.co.uk/ibl/v1/programmes/\(show.id)/episodes?page=\(page)&per_page=200")!
            let response = try Self.parseEpisodes(await fetch(url))
            guard response.page == page else { throw BBCError.message("BBC returned the wrong episode page.") }
            let additions = response.episodes.filter { seen.insert($0.id).inserted }
            all += additions
            if page * response.perPage >= response.total {
                guard all.count == response.total else { throw BBCError.message("BBC's episode list changed during paging. The previous list is retained.") }
                result.expectedEpisodes = response.total
                break
            }
            guard !additions.isEmpty else { throw BBCError.message("BBC's episode pagination stopped early.") }
            page += 1
            try await Task.sleep(nanoseconds: 150_000_000)
        }
        result.episodes = all; result.indexedAt = Date()
        result.uhdListed = all.contains { $0.programme.uhdListed == true }
        result.hdrListed = all.contains { $0.programme.uhdListed == true && $0.programme.hdrListed == true }
        result.uhdEpisodeCount = all.filter { $0.programme.uhdListed == true }.count
        return result
    }
}


/// When a programme was first shown, as text for cards and programme pages.
enum AirDate {
    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.timeZone = TimeZone(identifier: "Europe/London"); f.dateFormat = format
        return f
    }
    private static let full = formatter("d MMMM yyyy"), abbreviated = formatter("d MMM yyyy"), numeric = formatter("yyyy-MM-dd")
    static func day(_ date: Date, short: Bool = false) -> String { (short ? abbreviated : full).string(from: date) }
    /// The UK day alone, in the form the BBC's catalogue dates its episodes.
    static func calendarDay(_ date: Date) -> String { numeric.string(from: date) + "T00:00:00.000Z" }
    static func date(_ programme: Programme) -> Date? { yearOnly(programme) == nil ? CategorySorting.date(programme.firstBroadcastDateTime) : nil }
    /// The BBC sends 1 January where it only knows the year, mostly for films; its label is then just "2021".
    private static func yearOnly(_ programme: Programme) -> String? {
        programme.firstBroadcast.flatMap { $0.range(of: #"^\d{4}$"#, options: .regularExpression) != nil ? $0 : nil }
    }
    /// For cards: "7 Jan 2024", or a year when that is all that is known.
    static func short(_ programme: Programme) -> String? {
        date(programme).map { day($0, short: true) } ?? yearOnly(programme) ?? programme.productionYear.map(String.init)
    }
    /// For programme pages, saying what the date is.
    static func label(_ programme: Programme, now: Date = Date()) -> String? {
        if let shown = date(programme) { return (shown > now ? "Airs " : "First shown ") + day(shown) }
        if let year = yearOnly(programme) { return "Released " + year }
        return programme.productionYear.map { "Made in \($0)" }
    }
    /// The newest first-shown date among a programme's available episodes. It is the final episode only when the
    /// programme has finished for good on that day; a broadcaster may no longer have, or not yet have, the last one.
    static func latest(_ show: CatalogueShow, finished: Date? = nil, now: Date = Date()) -> String? {
        let shown = show.episodes.compactMap { episode -> Date? in
            guard let aired = date(episode.programme) else { return nil }
            // iPlayer can have an episode before its television showing; until then its release counts. Only BBC ids have no colon.
            if aired > now, !episode.programme.id.contains(":") { return CategorySorting.date(episode.broadcastDate) }
            return aired
        }
        guard let newest = shown.filter({ $0 <= now }).max() else { return nil }
        let isFinal = finished.map { abs($0.timeIntervalSince(newest)) < 2 * 86400 } ?? false
        return (isFinal ? "Final episode " : "Latest episode ") + day(newest)
    }
    /// "2011", or "2021–2022" for a series shown across two years.
    static func years(_ series: CatalogueSeries) -> String? {
        let years = series.episodes.compactMap { date($0.programme).map { String(day($0).suffix(4)) } }
        guard let first = years.min(), let last = years.max() else { return nil }
        return first == last ? first : "\(first)–\(last)"
    }
}

/// Persist only genuine broadcast/release dates, never refresh/artwork timestamps
/// or an episode's availability-window start.
enum CategorySortOrder: String, CaseIterable {
    case date = "Date", alphabetical = "A-Z"
    static let preferenceKey = "categorySortOrder-v1"
}
enum CategorySorting {
    private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime,.withFractionalSeconds]; return f
    }()
    private static let plain = ISO8601DateFormatter()
    static func date(_ value: String?) -> Date? {
        guard let value else { return nil }
        if let date = fractional.date(from:value) ?? plain.date(from:value) { return date }
        let cleaned = value.replacingOccurrences(of:#"(?i)^first shown:\s*"#,with:"",options:.regularExpression)
        for format in ["EEE d MMM yyyy","d MMM yyyy","yyyy-MM-dd"] {
            let f = DateFormatter(); f.locale = Locale(identifier:"en_GB_POSIX"); f.timeZone = TimeZone(secondsFromGMT:0); f.dateFormat = format
            if let date = f.date(from:cleaned) { return date }
        }
        return nil
    }
    static func knownDate(_ show: CatalogueShow, cached: [String:Date] = [:]) -> Date? {
        let dates = [show.catalogueDate,cached[show.id]] + show.episodes.map { date($0.programme.firstBroadcastDateTime) }
        return dates.compactMap { $0 }.filter { $0.timeIntervalSince1970.isFinite }.max()
    }
    static func sorted(_ shows: [CatalogueShow], by order: CategorySortOrder, cached: [String:Date] = [:]) -> [CatalogueShow] {
        let keyed = shows.map { show -> (CatalogueShow,Date?) in
            let stored = [show.catalogueDate,cached[show.id]].compactMap { $0 }.max()
            return (show,order == .date ? (stored ?? knownDate(show)) : nil)
        }
        return keyed.sorted { a,b in
            if order == .date {
                if let da = a.1, let db = b.1, da != db { return da > db }
                if a.1 != nil && b.1 == nil { return true }
                if a.1 == nil && b.1 != nil { return false }
            }
            let comparison = a.0.title.localizedStandardCompare(b.0.title)
            return comparison == .orderedSame ? a.0.id < b.0.id : comparison == .orderedAscending
        }.map { $0.0 }
    }
}
