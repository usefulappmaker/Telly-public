// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Broadcasters don't all say when a programme was first shown: the BBC's catalogue gives the iPlayer release,
/// ITV its latest showing, Channel 5 and U only when an episode joined catch-up. The BBC's programme pages have
/// its television dates (see AirDateService). TVmaze (tvmaze.com, CC BY-SA 4.0) fills those gaps and
/// supplies the years a series ran. It needs no key; only the programme's title is sent.
struct TVMazeShow: Codable {
    struct Channel: Codable {
        struct Country: Codable { let code: String? }
        let name: String?
        let country: Country?
    }
    let id: Int
    let name: String
    let premiered: String?
    let ended: String?
    let status: String?
    let network: Channel?
    let webChannel: Channel?
    struct Picture: Codable { let original: URL? }
    var image: Picture? = nil     // a poster
    var country: String? { network?.country?.code ?? webChannel?.country?.code }
    var channel: String? { network?.name ?? webChannel?.name }
    /// "2011–2025", "2015–present" while still running, or "2018" when it began and ended in one year.
    var years: String? {
        guard let first = premiered?.prefix(4), first.count == 4 else { return nil }
        guard status == "Ended" else { return "\(first)–present" }
        guard let last = ended?.prefix(4), last.count == 4, last != first else { return String(first) }
        return "\(first)–\(last)"
    }
}
struct TVMazeEpisode: Codable {
    let season: Int?
    let number: Int?
    let name: String?
    let airdate: String?
    var airtime: String? = nil    // empty when only the day is known
    var airstamp: String? = nil
}
struct TVMazeUpcoming: Codable {
    let home: Bool                // the programme belongs to the broadcaster being looked at
    let previous: TVMazeEpisode?
    let next: TVMazeEpisode?
    let checked: Date
}

/// Matching prefers no date to a wrong one: anything ambiguous is left blank.
enum AirDateMatcher {
    static func key(_ title: String) -> String {
        let folded = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_GB"))
            .lowercased().replacingOccurrences(of: "&", with: " and ")
        var words = folded.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        if words.count > 1, words.first == "the" { words.removeFirst() }
        return words.joined(separator: " ")
    }
    static func isHome(_ provider: ContentProvider, _ channel: String?) -> Bool {
        guard let channel else { return false }
        let prefixes: [String]
        switch provider {
        case .bbc: prefixes = ["BBC", "CBBC", "CBeebies"]
        case .itv: prefixes = ["ITV"]
        case .channel4: prefixes = ["Channel 4", "E4", "More4", "Film4"]
        case .channel5: prefixes = ["5", "Channel 5"]
        case .u: prefixes = ["U&", "UKTV", "Dave", "Alibi", "Gold", "Yesterday", "Drama"]
        }
        return prefixes.contains { channel.hasPrefix($0) }
    }
    /// Remakes share a title (All Creatures Great and Small, 1978 on the BBC and 2020 on Channel 5), so the
    /// broadcaster's own channel decides; two equally good candidates mean no match.
    static func show(titled title: String, provider: ContentProvider, in results: [TVMazeShow]) -> TVMazeShow? {
        // An entry without a first date is an abandoned plan or a duplicate, and has nothing to offer.
        let named = results.filter { key($0.name) == key(title) && $0.premiered?.isEmpty == false }
        let british = named.filter { $0.country == "GB" || $0.country == nil }
        let pool = british.isEmpty ? named : british
        let home = pool.filter { isHome(provider, $0.channel) }
        if home.count == 1 { return home[0] }
        return home.isEmpty && pool.count == 1 ? pool[0] : nil
    }
    private static func firstNumber(_ text: String, _ pattern: String) -> Int? {
        guard let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return Int(text[range].filter(\.isNumber))
    }
    /// The episode's own title, or nil for placeholders such as "Episode 3".
    private static func name(_ episode: CatalogueEpisode) -> String? {
        let text = episode.subtitle.replacingOccurrences(of: #"^Episode \d+ · "#, with: "", options: .regularExpression)
        return ownName(text)
    }
    /// Nil for "Episode 11", which is a number rather than a name.
    private static func ownName(_ title: String) -> String? {
        let value = key(title)
        return value.isEmpty || value.range(of: #"^episode \d+$"#, options: .regularExpression) != nil ? nil : value
    }
    /// The BBC's catalogue dates an episode by its arrival on iPlayer; this puts its television date in place of that.
    /// A "first broadcast" months after the release is a repeat, or a bought programme's first BBC outing, so the
    /// earlier date stays. So does a year on its own, which is all the BBC knows about most films.
    static func dated(_ episode: CatalogueEpisode, broadcast: String?, now: Date) -> CatalogueEpisode {
        guard let date = CategorySorting.date(broadcast) else { return episode }
        if episode.programme.firstBroadcastDateTime != nil {
            guard let release = AirDate.date(episode.programme), date.timeIntervalSince(release) < 183 * 86400,
                  AirDate.calendarDay(date) != AirDate.calendarDay(release) else { return episode }
        }
        var programme = episode.programme
        programme.firstBroadcastDateTime = broadcast
        programme.firstBroadcast = AirDate.day(date, short: true)
        // Ordering goes by the day it was shown too. Before the showing, the episode keeps its release day.
        return CatalogueEpisode(programme: programme, subtitle: episode.subtitle, duration: episode.duration, sliceID: episode.sliceID,
                                seriesTitle: episode.seriesTitle, parentPosition: episode.parentPosition,
                                broadcastDate: date <= now ? AirDate.calendarDay(date) : episode.broadcastDate)
    }
    /// Gives episodes the listing's dates where the broadcaster has none, one series at a time and without mixing
    /// sources: a bought series dated partly by its first ITV showing and partly by its American one would seem to
    /// span years. Episode titles match first; series and episode numbers are used where the titles that can be
    /// compared show both sides number the programme alike. `home` means the listing is of this broadcaster's own
    /// showings.
    static func filled(_ show: CatalogueShow, from listing: [TVMazeEpisode], home: Bool = false) -> CatalogueShow {
        struct Slot: Hashable { let season: Int, number: Int }
        var bySlot = [Slot: TVMazeEpisode](), byName = [String: [TVMazeEpisode]]()
        for item in listing where item.airdate?.isEmpty == false {
            if let season = item.season, let number = item.number { bySlot[Slot(season: season, number: number)] = item }
            if let name = item.name { byName[key(name), default: []].append(item) }
        }
        func slot(_ episode: CatalogueEpisode) -> Slot? {
            guard let season = firstNumber(episode.seriesTitle, #"\b(series|season)\s+\d+\b"#),
                  let number = episode.parentPosition else { return nil }
            return Slot(season: season, number: number)
        }
        let comparable = show.episodes.compactMap { episode -> Bool? in
            guard let own = name(episode), let other = slot(episode).flatMap({ bySlot[$0]?.name }).flatMap(ownName) else { return nil }
            return other == own
        }
        let sameNumbering = comparable.filter { $0 }.count * 2 >= comparable.count
        func numbered(_ episode: CatalogueEpisode) -> TVMazeEpisode? { sameNumbering ? slot(episode).flatMap { bySlot[$0] } : nil }
        func match(_ episode: CatalogueEpisode) -> TVMazeEpisode? {
            let titled = name(episode).flatMap { byName[$0] } ?? [], byNumber = numbered(episode)
            // A title used before, in another series: the number is the better guide where the listing only has that.
            if comparable.contains(true), let byNumber, byNumber.season != titled.first?.season, byNumber.name.flatMap(ownName) == nil { return byNumber }
            return titled.count == 1 ? titled[0] : byNumber
        }
        func day(_ item: TVMazeEpisode?, for episode: CatalogueEpisode) -> String? {
            guard let day = item?.airdate, CategorySorting.date(day) != nil else { return nil }
            if let made = episode.programme.productionYear, let aired = Int(day.prefix(4)), !(made - 1...made + 4).contains(aired) { return nil }
            return day
        }
        func dated(_ episode: CatalogueEpisode, _ day: String?) -> CatalogueEpisode {
            var programme = episode.programme
            programme.firstBroadcastDateTime = day.map { $0 + "T00:00:00Z" }
            programme.firstBroadcast = CategorySorting.date(day).map { AirDate.day($0, short: true) }
            return CatalogueEpisode(programme: programme, subtitle: episode.subtitle, duration: episode.duration, sliceID: episode.sliceID,
                                    seriesTitle: episode.seriesTitle, parentPosition: episode.parentPosition, broadcastDate: episode.broadcastDate)
        }
        var result = show
        for indexes in Dictionary(grouping: show.episodes.indices, by: { show.episodes[$0].sliceID }).values {
            let episodes = indexes.map { show.episodes[$0] }
            var matches = episodes.map(match)
            // When nearly all of a series is one season of the listing, an episode found in another season only shares a title.
            let seasons = Dictionary(grouping: matches.compactMap { $0?.season }, by: { $0 }).mapValues(\.count)
            if let main = seasons.max(by: { $0.value < $1.value }), main.value >= 3, main.value * 4 >= seasons.values.reduce(0, +) * 3 {
                matches = zip(episodes, matches).map { episode, found -> TVMazeEpisode? in
                    if found == nil || found?.season == main.key { return found }
                    return numbered(episode).flatMap { $0.season == main.key ? $0 : nil }
                }
            }
            let days = zip(episodes, matches).map { episode, found in day(found, for: episode) }
            // How much later than the listing the broadcaster puts each episode that both have.
            let gaps = zip(episodes, days).compactMap { episode, day -> TimeInterval? in
                guard let own = CategorySorting.date(episode.programme.firstBroadcastDateTime), let other = CategorySorting.date(day) else { return nil }
                return own.timeIntervalSince(other)
            }
            let own = episodes.filter { $0.programme.firstBroadcastDateTime != nil }.count, listed = days.compactMap { $0 }.count
            let week: TimeInterval = 7 * 86400
            // ITV's dates are worked out from its latest showings, so a full record of the first ones is better.
            let corrected = show.provider == .itv && home && listed == episodes.count && gaps.contains { $0 > week }
            let agree = gaps.isEmpty ? home || own == 0 : gaps.allSatisfy { abs($0) <= week }
            guard corrected || own < episodes.count else { continue }
            for (index, day) in zip(indexes, days) {
                let episode = show.episodes[index]
                if corrected || (!agree && listed > own) { result.episodes[index] = dated(episode, day) }
                else if agree, let day, episode.programme.firstBroadcastDateTime == nil { result.episodes[index] = dated(episode, day) }
            }
        }
        return result
    }
}

/// Answers are saved on the Apple TV: every programme's match in one file, and the episode dates of programmes
/// that needed them in a file each. A title is therefore looked up once, not at every launch. A finished series is
/// kept for good, anything else is checked again after a month, and a running series' episodes after a week.
/// If a refresh fails, the saved answer is used.
actor AirDateService {
    static let shared = AirDateService()
    struct Match: Codable {
        var id: Int?        // nil when TVmaze doesn't have the programme
        var years: String?
        var home: Bool? = nil   // it is this broadcaster's own programme; nil in answers saved by earlier versions
        var ended = false
        var finished: Date? // the day a finished series ended
        var upcoming: TVMazeUpcoming?
        var checked: Date
    }
    private struct Listing: Codable { let fetched: Date, episodes: [TVMazeEpisode] }
    private static let day: TimeInterval = 86400
    private let fetch: @Sendable (URL) async throws -> Data
    private let folder: URL
    private let now: @Sendable () -> Date
    private let pace: TimeInterval
    private lazy var matches: [String: Match] = {
        (try? JSONDecoder().decode([String: Match].self, from: Data(contentsOf: folder.appendingPathComponent("programmes-2.json")))) ?? [:]
    }()
    private var unsaved = 0
    private var nextTurn = Date.distantPast
    private var cardsWaiting = 0
    private var run = 0
    /// TVmaze allows about 20 requests in 10 seconds, so queued lookups go one at a time.
    init(folder: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("AirDates"),
         pace: TimeInterval = 0.7, now: @escaping @Sendable () -> Date = { Date() },
         fetch: @escaping @Sendable (URL) async throws -> Data = AirDateService.load) {
        self.folder = folder; self.pace = pace; self.now = now; self.fetch = fetch
    }
    @Sendable static func load(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url); request.timeoutInterval = 12
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 16_000_000 else { throw URLError(.badServerResponse) }
        return data
    }
    private func write<T: Encodable>(_ value: T, _ name: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(value) { try? data.write(to: folder.appendingPathComponent(name), options: .atomic) }
    }
    /// The whole file is rewritten, so a run of lookups shares each write.
    private func saveMatches(every count: Int = 1) {
        guard unsaved >= count else { return }
        unsaved = 0; write(matches, "programmes-2.json")
    }
    private func fresh(_ id: String) -> Match? {
        guard let match = matches[id], match.ended || now().timeIntervalSince(match.checked) < 30 * Self.day else { return nil }
        return match
    }
    private func search(_ show: CatalogueShow) async -> Match? {
        var parts = URLComponents(string: "https://api.tvmaze.com/search/shows")!
        parts.queryItems = [URLQueryItem(name: "q", value: show.title)]
        struct Row: Decodable { let show: TVMazeShow }
        guard let data = try? await fetch(parts.url!), let rows = try? JSONDecoder().decode([Row].self, from: data) else { return nil }
        let found = AirDateMatcher.show(titled: show.title, provider: show.provider, in: rows.map(\.show))
        let ended = found?.status == "Ended"
        // When every episode came out on one day, that day doesn't tell which of them is the last.
        let finished = ended && found?.ended != found?.premiered ? CategorySorting.date(found?.ended) : nil
        let match = Match(id: found?.id, years: found?.years, home: found.map { AirDateMatcher.isHome(show.provider, $0.channel) }, ended: ended, finished: finished, checked: now())
        matches[show.id] = match; unsaved += 1
        return match
    }
    /// Cards on screen go ahead of the background queue; an opened programme waits for neither.
    private func waitTurn(card: Bool) async throws {
        if card { cardsWaiting += 1 }
        defer { if card { cardsWaiting -= 1 } }
        while Date() < nextTurn || (!card && cardsWaiting > 0) { try await Task.sleep(nanoseconds: 50_000_000) }
        try Task.checkCancellation()
        nextTurn = Date().addingTimeInterval(pace)
    }
    private func match(_ show: CatalogueShow, card: Bool = false) async -> Match? {
        // Films and one-offs aren't series, so a series of the same name would be the wrong answer.
        guard !show.singleEpisode else { return nil }
        if let known = fresh(show.id) { return known }
        if card {
            guard (try? await waitTurn(card: true)) != nil else { return matches[show.id] }
            // The same programme may have been answered for another row meanwhile.
            if let known = fresh(show.id) { return known }
        }
        let found = await search(show)
        saveMatches(every: card ? 10 : 1)
        return found ?? matches[show.id]
    }
    func years(_ show: CatalogueShow, card: Bool = false) async -> String? { await match(show, card: card)?.years }
    /// TVmaze's poster of the programme.
    func poster(_ show: CatalogueShow) async -> URL? {
        guard let id = await match(show)?.id, let data = try? await fetch(URL(string: "https://api.tvmaze.com/shows/\(id)")!) else { return nil }
        return (try? JSONDecoder().decode(TVMazeShow.self, from: data))?.image?.original
    }
    func finished(_ show: CatalogueShow) async -> Date? { await match(show)?.finished }
    func ended(_ show: CatalogueShow) async -> Bool { await match(show)?.ended ?? false }
    /// The episodes either side of now, asked for only when a running programme's page is opened, at most twice a day.
    func upcoming(_ show: CatalogueShow) async -> TVMazeUpcoming? {
        guard let match = await match(show), let id = match.id, !match.ended else { return nil }
        if let known = match.upcoming, now().timeIntervalSince(known.checked) < Self.day / 2 { return known }
        struct Row: Decodable {
            struct Episodes: Decodable { let previousepisode: TVMazeEpisode?, nextepisode: TVMazeEpisode? }
            let _embedded: Episodes?
        }
        guard let data = try? await fetch(URL(string: "https://api.tvmaze.com/shows/\(id)?embed%5B%5D=nextepisode&embed%5B%5D=previousepisode")!),
              let listed = try? JSONDecoder().decode(TVMazeShow.self, from: data), let row = try? JSONDecoder().decode(Row.self, from: data) else { return match.upcoming }
        let found = TVMazeUpcoming(home: AirDateMatcher.isHome(show.provider, listed.channel), previous: row._embedded?.previousepisode, next: row._embedded?.nextepisode, checked: now())
        matches[show.id]?.upcoming = found; unsaved += 1; saveMatches()
        return found
    }
    /// The background queue: saved programmes first, with every episode date, then the rest in the order given. It
    /// saves as it goes, so the next launch carries on with whatever is left. A newer call replaces an older one,
    /// and it stops if TVmaze can't be reached.
    func prepare(saved: [CatalogueShow], then others: [CatalogueShow], paused: @Sendable () async -> Bool = { false }) async {
        run += 1
        let mine = run
        defer { saveMatches() }
        var failures = 0
        /// False when the queue should stop.
        func ask(_ request: () async -> Bool) async -> Bool {
            while await paused() { guard (try? await Task.sleep(nanoseconds: 2_000_000_000)) != nil else { return false } }
            guard mine == run, (try? await waitTurn(card: false)) != nil, mine == run else { return false }
            if await request() { failures = 0; return true }
            failures += 1
            guard failures < 5 else { return false }
            return (try? await Task.sleep(nanoseconds: UInt64(pace * 15e9))) != nil
        }
        for show in saved where !show.singleEpisode {
            if fresh(show.id) == nil { guard await ask({ await search(show) != nil }) else { return }; saveMatches() }
            guard let match = matches[show.id], let id = match.id, !current(listing(id), match) else { continue }
            guard await ask({ await fetchListing(id) != nil }) else { return }
        }
        for show in others where !show.singleEpisode && fresh(show.id) == nil {
            guard await ask({ if fresh(show.id) != nil { return true }; return await search(show) != nil }) else { return }
            saveMatches(every: 20)
        }
    }
    private func listing(_ id: Int) -> Listing? {
        (try? Data(contentsOf: folder.appendingPathComponent("episodes-\(id).json"))).flatMap { try? JSONDecoder().decode(Listing.self, from: $0) }
    }
    /// A list fetched while the series was still running may lack its last episodes.
    private func current(_ listing: Listing?, _ match: Match) -> Bool {
        guard let listing else { return false }
        return (match.ended && listing.fetched >= match.checked) || now().timeIntervalSince(listing.fetched) < 7 * Self.day
    }
    private func fetchListing(_ id: Int) async -> Listing? {
        guard let data = try? await fetch(URL(string: "https://api.tvmaze.com/shows/\(id)/episodes?specials=1")!),
              let episodes = try? JSONDecoder().decode([TVMazeEpisode].self, from: data) else { return nil }
        let fetched = Listing(fetched: now(), episodes: episodes)
        write(fetched, "episodes-\(id).json")
        return fetched
    }
    private struct Broadcast: Codable { let first: String?, checked: Date }
    private struct ProgrammeList: Decodable {
        struct Children: Decodable {
            struct Row: Decodable { let type: String, pid: String, first_broadcast_date: String? }
            let page: Int, total: Int, limit: Int, programmes: [Row]
        }
        let children: Children
    }
    private struct ProgrammeRecord: Decodable {
        struct Item: Decodable { let first_broadcast_date: String? }
        let programme: Item
    }
    private struct Page: Hashable { let pid: String, number: Int }
    private static func together(_ urls: [URL], _ fetch: @escaping @Sendable (URL) async throws -> Data) async -> [Data?] {
        await withTaskGroup(of: (Int, Data?).self) { group in
            for (index, url) in urls.enumerated() { group.addTask { (index, try? await fetch(url)) } }
            var answers = [Data?](repeating: nil, count: urls.count)
            for await (index, data) in group { answers[index] = data }
            return answers
        }
    }
    /// A date already past when it was read is kept for good. A coming one may move, and a missing one may appear.
    private func settled(_ known: Broadcast?) -> Bool {
        guard let known else { return false }
        if let date = CategorySorting.date(known.first), date <= known.checked { return true }
        return now().timeIntervalSince(known.checked) < (known.first == nil ? 7 : 1) * Self.day
    }
    /// Television dates for a BBC programme's episodes, by episode id, from the public programme pages on bbc.co.uk.
    /// One request lists a whole series (50 to a page). Only programme ids are sent.
    private func broadcasts(_ show: CatalogueShow) async -> [String: Broadcast] {
        let name = "bbc-\(show.id).json"
        var known = (try? Data(contentsOf: folder.appendingPathComponent(name))).flatMap { try? JSONDecoder().decode([String: Broadcast].self, from: $0) } ?? [:]
        // A year-only date is never replaced, so there is nothing to ask about it.
        let asked = show.episodes.filter { ($0.programme.firstBroadcastDateTime == nil || AirDate.date($0.programme) != nil) && !settled(known[$0.id]) }
        var wanted = Set(asked.map(\.id))
        guard !wanted.isEmpty else { return known }
        let stamp = now()
        var failed = false
        if show.singleEpisode {
            for id in wanted {
                guard let url = URL(string: "https://www.bbc.co.uk/programmes/\(id).json"), let data = try? await fetch(url),
                      let record = try? JSONDecoder().decode(ProgrammeRecord.self, from: data) else { failed = true; continue }
                known[id] = Broadcast(first: record.programme.first_broadcast_date, checked: stamp)
                wanted.remove(id)
            }
        } else {
            var queue = [Page](), seen = Set<Page>()
            func add(_ pid: String, _ number: Int = 1) {
                let page = Page(pid: pid, number: number)
                if seen.insert(page).inserted { queue.append(page) }
            }
            // The catalogue often names the series, newest episodes first; otherwise the programme's own list does.
            for episode in asked.sorted(by: { ($0.broadcastDate ?? "") > ($1.broadcastDate ?? "") }) {
                if episode.sliceID.contains("-structural-"), let series = episode.sliceID.split(separator: "-").last { add(String(series)) }
            }
            // Soaps run to thousands of episodes, so one visit stops after 16 requests (800 episodes), newest first.
            var budget = 16
            while !wanted.isEmpty, budget > 0, !failed {
                if queue.isEmpty { add(show.id) }
                guard !queue.isEmpty else { break }
                let batch = Array(queue.prefix(min(4, budget)))
                queue.removeFirst(batch.count); budget -= batch.count
                let urls = batch.compactMap { URL(string: "https://www.bbc.co.uk/programmes/\($0.pid)/children.json?page=\($0.number)") }
                guard urls.count == batch.count else { failed = true; break }
                let answers = await Self.together(urls, fetch)
                for (page, data) in zip(batch, answers) {
                    guard let data, let list = try? JSONDecoder().decode(ProgrammeList.self, from: data).children else { failed = true; continue }
                    for row in list.programmes {
                        if row.type == "series" { add(row.pid) }
                        else if wanted.remove(row.pid) != nil { known[row.pid] = Broadcast(first: row.first_broadcast_date, checked: stamp) }
                    }
                    if list.page == 1, list.limit > 0, list.total > list.limit {
                        for number in 2...((list.total + list.limit - 1) / list.limit) { add(page.pid, number) }
                    }
                }
            }
        }
        // What the lists don't have is not asked for again at once; after a failure it is, on the next visit.
        if !failed { for id in wanted { known[id] = Broadcast(first: known[id]?.first, checked: stamp) } }
        write(known, name)
        return known
    }
    /// The same programme with BBC television dates and any missing first-shown dates filled in, or nil when there
    /// is nothing to change.
    func filled(_ show: CatalogueShow) async -> CatalogueShow? {
        var result = show
        if show.provider == .bbc {
            let dates = await broadcasts(show), today = now()
            result.episodes = show.episodes.map { AirDateMatcher.dated($0, broadcast: dates[$0.id]?.first, now: today) }
        }
        // ITV's own dates are checked too, as they can be a repeat's.
        if show.provider == .itv || result.episodes.contains(where: { $0.programme.firstBroadcastDateTime == nil }),
           var match = await match(result), var id = match.id {
            if match.home == nil, let again = await search(result) {
                saveMatches()
                guard let found = again.id else { return result == show ? nil : result }
                match = again; id = found
            }
            var found = listing(id)
            if !current(found, match) { found = await fetchListing(id) ?? found }
            if let found { result = AirDateMatcher.filled(result, from: found.episodes, home: match.home == true) }
        }
        return result == show ? nil : result
    }
}
