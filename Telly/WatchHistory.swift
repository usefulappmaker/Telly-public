// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Combine

struct WatchRecord: Codable, Identifiable {
    let id: String
    var episode: CatalogueEpisode
    var show: CatalogueShow?
    var nextEpisode: CatalogueEpisode?
    var position: Double
    var duration: Double
    var completed: Bool
    var updatedAt: Date
    var target: Programme? { completed ? nextEpisode?.programme : episode.programme }
    var fraction: Double { min(1, max(0, position / max(1, duration))) }
    var remainingMinutes: Int { max(1, Int(ceil((duration - position) / 60))) }
}

/// How far one episode has been watched, so programme pages can mark watched and part-watched episodes.
/// Completion is sticky: rewatching the start of a finished episode doesn't un-mark it (Mark unwatched does).
struct EpisodeProgress: Codable, Equatable {
    var position: Double
    var duration: Double
    var completed: Bool
    var updatedAt: Date
    /// When the episode was last marked unwatched; a completion from before then no longer counts.
    var resetAt: Date? = nil
    var fraction: Double { min(1, max(0, position / max(1, duration))) }
    /// The newer progress, keeping a completion from either side unless it predates a Mark unwatched.
    static func combine(_ a: EpisodeProgress, _ b: EpisodeProgress) -> EpisodeProgress {
        var newer = a.updatedAt >= b.updatedAt ? a : b
        let older = a.updatedAt >= b.updatedAt ? b : a
        newer.resetAt = [a.resetAt, b.resetAt].compactMap { $0 }.max()
        if older.completed, !newer.completed, newer.resetAt.map({ older.updatedAt > $0 }) ?? true {
            newer.completed = true
            // A moment newer, so the completion also wins on the server and the other Apple TVs.
            newer.updatedAt = newer.updatedAt.addingTimeInterval(0.001)
        }
        return newer
    }
}

/// Which programmes list their newest episode first: one choice for the whole Apple TV. Soaps and programmes grouped
/// by year always do.
struct EpisodeOrder: Equatable {
    enum Newest: String, CaseIterable { case long, all, off }
    static let newestKey = "newestEpisodesFirst", longKey = "longSeriesEpisodes"
    static let lengths = [10, 15, 20, 30]
    var newest = Newest.long
    /// How many episodes make a series long: reaching the newest of that many takes too much scrolling.
    var long = 15
    static func saved(in defaults: UserDefaults = .standard) -> EpisodeOrder {
        var order = EpisodeOrder()
        if let newest = defaults.string(forKey: newestKey).flatMap(Newest.init(rawValue:)) { order.newest = newest }
        let long = defaults.integer(forKey: longKey)
        if lengths.contains(long) { order.long = long }
        return order
    }
}

enum EpisodeSequence {
    /// Kept, as building an expression costs far more than using it and a soap has a thousand episodes.
    private static let expressions = NSCache<NSString, NSRegularExpression>()
    private static func expression(_ pattern: String) -> NSRegularExpression? {
        if let known = expressions.object(forKey: pattern as NSString) { return known }
        guard let made = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        expressions.setObject(made, forKey: pattern as NSString)
        return made
    }
    private static func number(_ text: String, pattern: String) -> Int? {
        guard let expression = expression(pattern),
              let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return Int(text[range])
    }
    private static func season(_ episode: CatalogueEpisode) -> Int? {
        number(episode.seriesTitle + " " + episode.subtitle, pattern: "\\b(?:series|season)\\s+(\\d+)\\b") ??
            // Mastermind and Gardeners' World keep years of series in one list, labelled "2021/22: Episode 1".
            number(episode.subtitle, pattern: "^\\s*((?:19|20)\\d\\d)(?:\\s*[/–-]\\s*(?:\\d{4}|\\d\\d))?\\s*:")
    }
    /// "Compilations 2026: Episode 1" numbers from one again, so such extras are kept together, after the series.
    private static func extra(_ episode: CatalogueEpisode) -> String {
        guard let range = episode.subtitle.range(of: #"^[^:·]*\b(?:compilations|specials)\b[^:·]*(?=:)"#, options: [.regularExpression, .caseInsensitive]) else { return "" }
        return String(episode.subtitle[range])
    }
    private static func position(_ episode: CatalogueEpisode) -> Int? {
        if let value = episode.parentPosition, value > 0 { return value }
        let subtitle = episode.subtitle.components(separatedBy: ": ").last ?? episode.subtitle
        return number(subtitle, pattern: "^\\s*(?:episode\\s+)?(\\d+)(?:[.:]\\s*|\\s+|$)")
    }
    private static let fractionalDate: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        return formatter
    }()
    private static let plainDate = ISO8601DateFormatter()
    private static func date(_ episode: CatalogueEpisode) -> Date? {
        guard let value = episode.broadcastDate else { return nil }
        return fractionalDate.date(from:value) ?? plainDate.date(from:value)
    }
    /// BBC pages may arrive newest-first. Use explicit episode positions, then dates,
    /// and preserve source order when no comparable ordering metadata is supplied.
    static func ordered(_ episodes: [CatalogueEpisode]) -> [CatalogueEpisode] {
        // Compute keys once: large daily-programme archives otherwise repeatedly
        // parse the same dates and episode numbers during every sort comparison.
        episodes.enumerated().map { index,episode in
            (episode,index,season(episode) ?? Int.max,extra(episode),position(episode) ?? Int.max,date(episode) ?? .distantFuture)
        }.sorted { a,b in
            if a.2 != b.2 { return a.2 < b.2 }
            if a.3 != b.3 { return a.3 < b.3 }
            if a.4 != b.4 { return a.4 < b.4 }
            if a.5 != b.5 { return a.5 < b.5 }
            return a.1 < b.1
        }.map { $0.0 }
    }
    private static func rank(_ group: CatalogueSeries) -> Int? {
        number(group.title,pattern:#"\b(?:series|season)\s+(\d+)\b"#) ??
            number(group.title,pattern:#"\b((?:19|20)\d{2})\b"#) ?? group.episodes.first.flatMap(season)
    }
    /// When a run named after its story ("Becoming Mrs Hayward") began: with no number, only its date can place it.
    /// Nil for numbered series, and for extras such as Specials, which stay where they are.
    private static func namedRunStart(_ group: CatalogueSeries) -> Date? {
        let extras = #"\b(?:specials?|compilations?|episodes|extras?|best of|favourite|highlights|reunion|movie|trailer|behind the scenes)\b"#
        guard rank(group) == nil, group.title.range(of: extras, options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
        return group.episodes.compactMap(date).min()
    }
    static func orderedSeries(_ series: [CatalogueSeries]) -> [CatalogueSeries] {
        var result = series.enumerated().sorted { left, right in
            if let a = left.element.episodes.first.flatMap(season), let b = right.element.episodes.first.flatMap(season), a != b { return a < b }
            return left.offset < right.offset
        }.map(\.element)
        guard result.contains(where: { group in rank(group) != nil && group.episodes.contains(where: { date($0) != nil }) }) else { return result }
        let runs = result.compactMap { group in namedRunStart(group).map { (group: group, start: $0) } }.sorted { $0.start < $1.start }
        result.removeAll { group in runs.contains { $0.group.id == group.id } }
        // Each named run follows the last series that had begun by then.
        for run in runs {
            let earlier = result.lastIndex(where: { group in
                guard rank(group) != nil || namedRunStart(group) != nil, let start = group.episodes.compactMap(date).min() else { return false }
                return start <= run.start
            })
            let index = earlier.map { $0 + 1 } ?? result.firstIndex(where: { rank($0) != nil }) ?? result.endIndex
            result.insert(run.group, at: index)
        }
        return result
    }
    /// There is no universal soap flag across providers. Prefer genre metadata, retaining a small fallback for
    /// familiar soaps when a provider omits it. The genre must match exactly: the BBC files all drama under
    /// "drama-and-soaps". Soaps list their newest episode first, and their dates rank above episode numbers, which can
    /// start again.
    static func isSoap(_ show: CatalogueShow) -> Bool {
        if show.categories.contains(where: { ["soap", "soaps"].contains($0.lowercased()) }) { return true }
        let names = ["eastenders","coronation street","emmerdale","hollyoaks","home and away","neighbours"]
        return names.contains(show.title.trimmingCharacters(in:.whitespacesAndNewlines).lowercased())
    }
    /// The day an episode was first shown. The BBC can have one before its showing, and then its release counts.
    private static func firstShown(_ episode: CatalogueEpisode, now: Date) -> Date? {
        guard let shown = AirDate.date(episode.programme) else { return nil }
        return shown > now ? CategorySorting.date(episode.broadcastDate) ?? shown : shown
    }
    /// The same episodes grouped by the year they were first shown, newest first, for programmes that the
    /// broadcaster's own grouping doesn't put in order. Nil when it does, or when the dates aren't known. Two kinds:
    /// a long run in one list with no series (Panorama, Question Time), and series whose numbers don't follow the
    /// dates (Channel 4 numbers some by how they were made: Series 6 of 24 Hours in Police Custody was shown before
    /// Series 3).
    static func byYear(_ show: CatalogueShow, now: Date = Date()) -> [CatalogueSeries]? {
        guard !show.singleEpisode, show.episodes.count >= 3 else { return nil }
        let day: TimeInterval = 86400
        let shown = Dictionary(show.episodes.compactMap { episode in firstShown(episode, now: now).map { (episode.id, $0) } }, uniquingKeysWith: { first, _ in first })
        guard shown.count * 10 >= show.episodes.count * 9 else { return nil }
        let groups = show.series
        func seriesNumber(_ group: CatalogueSeries) -> Int? { number(group.title, pattern: "\\b(?:series|season)\\s+(\\d+)\\b") }
        var misnumbered = false
        if groups.count == 1 {
            guard shown.count >= 20, seriesNumber(groups[0]) == nil, let first = shown.values.min(), let last = shown.values.max() else { return nil }
            // A box set can be as long, but its episodes are numbered and come out within a year.
            let span = last.timeIntervalSince(first)
            let titled = show.episodes.filter { episode in
                number(episode.subtitle.components(separatedBy: ": ").last ?? "", pattern: "^\\s*(?:episode\\s+)?(\\d+)(?:[.:]\\s*|\\s+|$)") == nil
            }.count
            guard span > 365 * day || (span > 90 * day && titled * 2 > show.episodes.count) else { return nil }
        } else {
            var starts = [Int: Date]()
            for group in groups {
                guard let series = seriesNumber(group), let start = group.episodes.compactMap({ shown[$0.id] }).min() else { continue }
                starts[series] = min(start, starts[series] ?? start)
            }
            // Episodes first shown long after a later series had begun. A few are specials or leftovers.
            var late = 0
            for group in groups {
                guard let series = seriesNumber(group), let following = starts.filter({ $0.key > series }).values.min() else { continue }
                late += group.episodes.filter { shown[$0.id].map { $0.timeIntervalSince(following) > 180 * day } == true }.count
            }
            guard late >= 3, late * 10 >= shown.count else { return nil }
            misnumbered = true
        }
        func moved(_ episode: CatalogueEpisode, to title: String, id: String) -> CatalogueEpisode {
            var subtitle = episode.subtitle
            // Under a year, numbers that belong to the series left behind would only look out of order.
            if misnumbered, let prefix = subtitle.range(of: "^Episode \\d+ · ", options: .regularExpression) { subtitle.removeSubrange(prefix) }
            return CatalogueEpisode(programme: episode.programme, subtitle: subtitle, duration: episode.duration, sliceID: id, seriesTitle: title,
                                    parentPosition: episode.parentPosition, broadcastDate: shown[episode.id].map(AirDate.calendarDay))
        }
        let years = Dictionary(grouping: show.episodes.filter { shown[$0.id] != nil }, by: { String(AirDate.day(shown[$0.id]!).suffix(4)) })
        var result = years.keys.sorted(by: >).map { year in
            CatalogueSeries(id: "year-" + year, title: year, episodes: years[year]!.map { moved($0, to: year, id: "year-" + year) })
        }
        let undated = show.episodes.filter { shown[$0.id] == nil }
        if !undated.isEmpty { result.append(CatalogueSeries(id: "undated", title: "Other episodes", episodes: undated.map { moved($0, to: "Other episodes", id: "undated") })) }
        return result
    }
    private static func byDate(_ episodes: [CatalogueEpisode]) -> [CatalogueEpisode] {
        episodes.enumerated().map { index,episode in
            (episode,index,date(episode) ?? .distantFuture,position(episode) ?? Int.max)
        }.sorted { a,b in (a.2,a.3,a.1) < (b.2,b.3,b.1) }.map { $0.0 }
    }
    /// Which way a programme's episodes are listed.
    enum Reading {
        case forward    // first to last
        case backward   // last to first, for programmes with a long series (see EpisodeOrder); still watched from the first on
        case newest     // newest first by date, for soaps and programmes grouped by year; plays the newest
    }
    /// `series` as the programme page groups them. One long series turns the whole programme round, so that every
    /// series of it reads the same way.
    static func reading(_ show: CatalogueShow, series: [CatalogueSeries], byYear: Bool, order: EpisodeOrder = EpisodeOrder()) -> Reading {
        if byYear || isSoap(show) { return .newest }
        switch order.newest {
        case .all: return .backward
        case .off: return .forward
        case .long: return series.contains { $0.episodes.count >= order.long } ? .backward : .forward
        }
    }
    static func displayed(_ episodes: [CatalogueEpisode], _ reading: Reading) -> [CatalogueEpisode] {
        switch reading {
        case .forward: return ordered(episodes)
        case .backward:
            // Compilations, specials and episodes that nothing places aren't the newest, so they stay at the end.
            let list = ordered(episodes)
            func placed(_ episode: CatalogueEpisode) -> Bool { extra(episode).isEmpty && (position(episode) != nil || date(episode) != nil) }
            return Array(list.filter(placed).reversed()) + list.filter { !placed($0) }
        case .newest:
            // With no dates at all, their numbers still say.
            guard episodes.contains(where: { date($0) != nil }) else { return displayed(episodes, .backward) }
            return Array(byDate(episodes.filter { date($0) != nil }).reversed()) + episodes.filter { date($0) == nil }
        }
    }
    /// The episode a programme page offers to play, from one series in the order it is listed: the newest of a soap
    /// or a programme grouped by year, otherwise the one after the last watched, otherwise the first not watched,
    /// otherwise the first. Subscription episodes are passed over while there is anything else.
    static func toPlay(_ episodes: [CatalogueEpisode], _ reading: Reading, watched: (String) -> Bool) -> CatalogueEpisode? {
        let free = episodes.filter { $0.programme.premium != true }
        let list = free.isEmpty ? episodes : free
        if reading == .newest { return list.first }
        let story = reading == .backward ? ordered(list) : list
        return following(story, watched: watched) ?? story.first(where: { !watched($0.id) }) ?? story.first
    }
    private static func following(_ story: [CatalogueEpisode], watched: (String) -> Bool) -> CatalogueEpisode? {
        guard let last = story.lastIndex(where: { watched($0.id) }), last + 1 < story.count else { return nil }
        return story[last + 1]
    }
    /// The episode the row opens at: the one Play offers, except that a long series the viewer isn't part-way
    /// through opens at its newest, not at the far end.
    static func rowStart(_ episodes: [CatalogueEpisode], _ reading: Reading, watched: (String) -> Bool) -> CatalogueEpisode? {
        guard reading == .backward else { return toPlay(episodes, reading, watched: watched) }
        let free = episodes.filter { $0.programme.premium != true }
        return following(ordered(free), watched: watched) ?? free.first ?? episodes.first
    }
    static func latestSeries(_ series: [CatalogueSeries]) -> CatalogueSeries? {
        let best = series.enumerated().map { index,group in
            (group,index,rank(group),group.episodes.compactMap(date).max())
        }.sorted { a,b in
            if let ra = a.2, let rb = b.2, ra != rb { return ra > rb }
            if a.2 != nil && b.2 == nil { return true }
            if a.2 == nil && b.2 != nil { return false }
            if let da = a.3, let db = b.3, da != db { return da > db }
            if a.3 != nil && b.3 == nil { return true }
            if a.3 == nil && b.3 != nil { return false }
            return a.1 < b.1
        }.first?.0
        // A named run that began after the highest-numbered series ended is the newer one.
        guard let numbered = best, rank(numbered) != nil, let end = numbered.episodes.compactMap(date).max() else { return best }
        let newer = series.compactMap { group in namedRunStart(group).map { (group: group, start: $0) } }.filter { $0.start > end }
        return newer.max(by: { $0.start < $1.start })?.group ?? numbered
    }
    static func next(after current: CatalogueEpisode, in show: CatalogueShow) -> CatalogueEpisode? {
        // Grouped by year, the date alone says what comes next.
        if let years = byYear(show) {
            let timeline = byDate(years.flatMap(\.episodes).filter { date($0) != nil })
            let place = timeline.firstIndex { $0.id == current.id } ??
                AirDate.date(current.programme).flatMap { shown in timeline.lastIndex { date($0)! <= shown } }
            guard let place, place + 1 < timeline.count else { return nil }
            // As the broadcaster has it, rather than relabelled for its year.
            return show.episodes.first { $0.id == timeline[place + 1].id }
        }
        let candidates = show.episodes.filter { $0.id != current.id }
        if isSoap(show), let released = date(current) {
            // A double bill may share its release timestamp: positions break ties.
            let currentPosition = position(current)
            let dated = candidates.compactMap { episode -> (CatalogueEpisode,Date,Int)? in
                guard let date = date(episode) else { return nil }
                let p = position(episode)
                let laterInDoubleBill = date == released && episode.sliceID == current.sliceID &&
                    currentPosition != nil && p.map { $0 > currentPosition! } == true
                guard date > released || laterInDoubleBill else { return nil }
                return (episode,date,p ?? Int.max)
            }
            if let next = dated.min(by:{ ($0.1,$0.2) < ($1.1,$1.2) }) { return next.0 }
        }
        if let order = position(current) {
            if let series = season(current) {
                // Sort by BBC episode position and explicit series number, rather
                // than assuming the API is oldest-first (some shows are reversed).
                let numbered = candidates.compactMap { episode -> (CatalogueEpisode, Int, Int)? in
                    guard let s = season(episode), let p = position(episode),
                          s > series || (s == series && p > order && extra(episode) == extra(current)) else { return nil }
                    return (episode, s, p)
                }
                if let next = numbered.min(by: { ($0.1, extra($0.0), $0.2) < ($1.1, extra($1.0), $1.2) }) { return next.0 }
            } else {
                let sameSeries = candidates.filter { $0.sliceID == current.sliceID && extra($0) == extra(current) && position($0).map { $0 > order } == true }
                if let next = sameSeries.min(by: { position($0)! < position($1)! }) { return next }
            }
        }
        if let released = date(current) {
            // A whole run can share one release time, so positions break ties.
            return candidates.filter { date($0).map { $0 > released } == true }
                .min { (date($0)!, position($0) ?? Int.max) < (date($1)!, position($1) ?? Int.max) }
        }
        // Without ordering metadata, leave the programme available to browse
        // rather than guessing that a reversed API list is chronological.
        return nil
    }
}

@MainActor final class WatchHistory: ObservableObject {
    @Published private(set) var records: [WatchRecord] = []
    @Published private(set) var warning: String?
    /// The programme chosen from the Top Shelf, until Continue Watching starts it.
    @Published var resumeRequest: String?
    private let defaults: UserDefaults
    // Household sync: per-profile storage + sync state
    private static var key: String { "continueWatching-v1-" + ProfileStore.currentID }
    private static var removedKey: String { "continueWatching-removed-v1-" + ProfileStore.currentID }
    private var removed: [String: Date] = [:]
    /// Per-episode progress (Continue Watching keeps one record per programme, so earlier episodes would be forgotten).
    @Published private(set) var episodes: [String: EpisodeProgress] = [:]
    private var episodesRemoved: [String: Date] = [:]
    private static var episodesKey: String { "episodeProgress-v1-" + ProfileStore.currentID }
    private static var episodesRemovedKey: String { "episodeProgress-removed-v1-" + ProfileStore.currentID }
    static let episodeLimit = 600
    private var syncTask: Task<Void, Never>?
    private var lastSync = Date.distantPast
    private var observers: [NSObjectProtocol] = []
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        ProfileStore.migrateLegacy(defaults)   // Household sync
        loadLocal()
        startHASync()
    }
    private func loadLocal() {
        records = []; removed = [:]
        if let data = defaults.data(forKey: Self.key) {
            do {
                records = try JSONDecoder().decode([WatchRecord].self, from: data)
                    .filter { $0.position.isFinite && $0.duration.isFinite && $0.position >= 0 && $0.duration > 0 }
                    .sorted { $0.updatedAt > $1.updatedAt }
            } catch { warning = "Viewing history could not be read. New progress can still be saved." }
        }
        if let data = defaults.data(forKey: Self.removedKey),
           let saved = try? JSONDecoder().decode([String: Date].self, from: data) { removed = saved }
        episodes = [:]; episodesRemoved = [:]
        if let data = defaults.data(forKey: Self.episodesKey),
           let saved = try? JSONDecoder().decode([String: EpisodeProgress].self, from: data) { episodes = saved.filter { $0.value.duration > 0 } }
        if let data = defaults.data(forKey: Self.episodesRemovedKey),
           let saved = try? JSONDecoder().decode([String: Date].self, from: data) { episodesRemoved = saved }
    }
    func progress(for episodeID: String) -> EpisodeProgress? { episodes[episodeID] }
    /// Mark watched / Mark unwatched on the episode screen. Unwatched forgets the episode's progress.
    func setWatched(_ episodeID: String, _ watched: Bool, now: Date = Date()) {
        if watched {
            var value = episodes[episodeID] ?? EpisodeProgress(position: 1, duration: 1, completed: true, updatedAt: now, resetAt: episodesRemoved[episodeID])
            value.completed = true; value.position = value.duration; value.updatedAt = now
            episodes[episodeID] = value; episodesRemoved[episodeID] = nil
        } else {
            episodes[episodeID] = nil; episodesRemoved[episodeID] = now
        }
        persistEpisodes()
    }
    private func recordEpisode(_ id: String, position: Double, duration: Double, completed: Bool, now: Date) {
        var value = episodes[id] ?? EpisodeProgress(position: 0, duration: duration, completed: false, updatedAt: now, resetAt: episodesRemoved[id])
        if abs(value.position - position) < 0.5, value.duration == duration, value.completed || !completed { return }
        value.position = min(position, duration); value.duration = duration
        value.completed = value.completed || completed; value.updatedAt = now
        episodes[id] = value; episodesRemoved[id] = nil
        if episodes.count > Self.episodeLimit {
            for key in episodes.sorted(by: { $0.value.updatedAt < $1.value.updatedAt }).prefix(episodes.count - Self.episodeLimit).map(\.key) { episodes[key] = nil }
        }
        persistEpisodes()
    }
    private func persistEpisodes() {
        if let data = try? JSONEncoder().encode(episodes) { defaults.set(data, forKey: Self.episodesKey) }
        if let data = try? JSONEncoder().encode(episodesRemoved) { defaults.set(data, forKey: Self.episodesRemovedKey) }
        scheduleHASync()
    }
    static func isComplete(position: Double, duration: Double, ended: Bool = false) -> Bool {
        guard position.isFinite, duration.isFinite, duration > 0 else { return false }
        return ended || (position / duration >= 0.95 && duration - position <= 120)
    }
    func resumePosition(for episodeID: String) -> Double {
        guard let record = records.first(where: { $0.episode.id == episodeID }), !record.completed else { return 0 }
        return record.position
    }
    /// The episode of this programme that was left part-way, unless it has since been marked watched.
    func unfinishedEpisode(of showID: String) -> String? {
        guard let record = records.first(where: { $0.id == showID || $0.show?.id == showID }), !record.completed,
              episodes[record.episode.id]?.completed != true else { return nil }
        return record.episode.id
    }
    func update(episode: CatalogueEpisode, show: CatalogueShow?, next: CatalogueEpisode?, position: Double, duration: Double, ended: Bool = false, now: Date = Date()) {
        guard position.isFinite, duration.isFinite, duration > 0, position >= 0, position >= 5 || ended else { return }
        let id = show?.id ?? episode.programme.showID ?? episode.id
        let completed = Self.isComplete(position: position, duration: duration, ended: ended)
        recordEpisode(episode.id, position: position, duration: duration, completed: completed, now: now)
        if let old = records.first(where: { $0.id == id }), old.episode.id == episode.id,
           abs(old.position - position) < 0.5, old.completed == completed { return }
        var compact = show
        compact?.episodes = []; compact?.indexedAt = nil
        let oldNext = records.first { $0.id == id && $0.episode.id == episode.id }?.nextEpisode
        let record = WatchRecord(id: id, episode: episode, show: compact, nextEpisode: next ?? oldNext,
                                 position: min(position, duration), duration: duration, completed: completed, updatedAt: now)
        records.removeAll { $0.id == id }; records.insert(record, at: 0)
        records = Array(records.prefix(40)); persist()
    }
    func remove(_ id: String) {
        records.removeAll { $0.id == id }
        removed[id] = Date(); saveRemoved()   // Household sync
        persist()
    }
    private func persist() {
        do { defaults.set(try JSONEncoder().encode(records), forKey: Self.key); warning = nil }
        catch { warning = "Viewing progress could not be saved." }
        scheduleHASync()   // Household sync
    }

    // MARK: - Household sync (optional household sync)
    private func saveRemoved() {
        if let data = try? JSONEncoder().encode(removed) { defaults.set(data, forKey: Self.removedKey) }
    }
    private func startHASync() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: TellyLifecycle.willEnterForeground, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.scheduleHASync(now: true) } })
        observers.append(nc.addObserver(forName: TellyLifecycle.didEnterBackground, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.scheduleHASync(now: true) } })
        observers.append(nc.addObserver(forName: ProfileStore.changed, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.loadLocal(); self?.scheduleHASync(now: true) } })
        scheduleHASync(now: true)
        // Pick up the other Apple TV's progress while Beeb sits open: check once a minute while on screen.
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                guard let self else { return }
                if TellyLifecycle.isActive, Date().timeIntervalSince(self.lastSync) > 55 {
                    self.scheduleHASync(now: true)
                }
            }
        }
    }
    /// Debounced: 3 s after the last change, but at least every 30 s while changes keep coming (playback).
    private func scheduleHASync(now: Bool = false) {
        let overdue = Date().timeIntervalSince(lastSync) > 30
        if overdue, syncTask != nil, !now { return }
        syncTask?.cancel()
        let delay: UInt64 = (now || overdue) ? 0 : 3_000_000_000
        syncTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
            guard !Task.isCancelled else { return }
            await self?.haSync()
            self?.syncTask = nil
        }
    }
    private func haSync() async {
        lastSync = Date()
        let profile = ProfileStore.currentID
        guard let recordsJSON = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(records)),
              let reply = await TellySyncClient.exchange(kind: "history", profile: profile, records: recordsJSON,
                                                        removed: removed.mapValues { $0.timeIntervalSinceReferenceDate }),
              profile == ProfileStore.currentID else { return }   // ignore a reply for a profile we've switched away from
        adopt(reply)
        let episodeRecords: [[String: Any]] = episodes.map { id, value in
            var record: [String: Any] = ["id": id, "position": value.position, "duration": value.duration, "completed": value.completed,
                                         "updatedAt": value.updatedAt.timeIntervalSinceReferenceDate]
            if let reset = value.resetAt { record["resetAt"] = reset.timeIntervalSinceReferenceDate }
            return record
        }
        guard let episodeReply = await TellySyncClient.exchange(kind: "episodes", profile: profile, records: episodeRecords,
                                                               removed: episodesRemoved.mapValues { $0.timeIntervalSinceReferenceDate }),
              profile == ProfileStore.currentID else { return }
        adoptEpisodes(episodeReply)
    }
    /// Per episode the newest change wins, except that completion is sticky; Mark unwatched (a removal) wins over
    /// anything that isn't newer, so it is applied before local and remote progress are combined.
    func adoptEpisodes(_ reply: [String: Any]) {
        var gone = episodesRemoved
        for (id, t) in reply["removed"] as? [String: Double] ?? [:] {
            let date = Date(timeIntervalSinceReferenceDate: t)
            if gone[id].map({ date > $0 }) ?? true { gone[id] = date }
        }
        func surviving(_ id: String, _ value: EpisodeProgress) -> EpisodeProgress? {
            guard let reset = gone[id] else { return value }
            guard value.updatedAt > reset else { return nil }
            var value = value
            value.resetAt = max(value.resetAt ?? reset, reset)
            return value
        }
        var merged = [String: EpisodeProgress]()
        for (id, value) in episodes { merged[id] = surviving(id, value) }
        for item in reply["records"] as? [[String: Any]] ?? [] {
            guard let id = item["id"] as? String, let duration = item["duration"] as? Double, duration > 0, duration.isFinite,
                  let position = item["position"] as? Double, position.isFinite else { continue }
            let value = EpisodeProgress(position: max(0, min(position, duration)), duration: duration,
                                        completed: item["completed"] as? Bool ?? false,
                                        updatedAt: Date(timeIntervalSinceReferenceDate: item["updatedAt"] as? Double ?? 0),
                                        resetAt: (item["resetAt"] as? Double).map { Date(timeIntervalSinceReferenceDate: $0) })
            guard let value = surviving(id, value) else { continue }
            merged[id] = merged[id].map { EpisodeProgress.combine($0, value) } ?? value
        }
        for id in merged.keys { gone[id] = nil }   // newer progress supersedes the removal; resetAt remembers it
        if merged.count > Self.episodeLimit {
            for key in merged.sorted(by: { $0.value.updatedAt < $1.value.updatedAt }).prefix(merged.count - Self.episodeLimit).map(\.key) { merged[key] = nil }
        }
        if merged != episodes || gone != episodesRemoved {
            episodes = merged; episodesRemoved = gone
            if let data = try? JSONEncoder().encode(episodes) { defaults.set(data, forKey: Self.episodesKey) }
            if let data = try? JSONEncoder().encode(episodesRemoved) { defaults.set(data, forKey: Self.episodesRemovedKey) }
        }
    }
    /// Merge the server's state with whatever changed locally while the request was in flight.
    private func adopt(_ reply: [String: Any]) {
        let decoder = JSONDecoder()
        let incoming: [WatchRecord] = (reply["records"] as? [Any] ?? []).compactMap { item in
            guard let data = try? JSONSerialization.data(withJSONObject: item) else { return nil }
            return try? decoder.decode(WatchRecord.self, from: data)
        }.filter { $0.position.isFinite && $0.duration.isFinite && $0.position >= 0 && $0.duration > 0 }
        var gone = removed
        for (id, t) in reply["removed"] as? [String: Double] ?? [:] {
            let date = Date(timeIntervalSinceReferenceDate: t)
            if gone[id].map({ date > $0 }) ?? true { gone[id] = date }
        }
        var byID: [String: WatchRecord] = [:]
        for record in records + incoming where byID[record.id].map({ record.updatedAt > $0.updatedAt }) ?? true {
            byID[record.id] = record
        }
        for (id, t) in gone {
            if let record = byID[id] { if record.updatedAt > t { gone[id] = nil } else { byID[id] = nil } }
        }
        let merged = Array(byID.values.sorted { $0.updatedAt > $1.updatedAt }.prefix(40))
        let encoder = JSONEncoder()
        if (try? encoder.encode(merged)) != (try? encoder.encode(records)) {
            records = merged
            if let data = try? encoder.encode(records) { defaults.set(data, forKey: Self.key) }
        }
        if gone != removed { removed = gone; saveRemoved() }
    }
}

/// Wall-clock deadline avoids extending the countdown when UI rendering is busy.
struct NextEpisodeCountdown {
    let deadline: Date
    init(now: Date = Date()) { deadline = now.addingTimeInterval(15) }
    func remaining(at now: Date = Date()) -> Int { max(0,Int(ceil(deadline.timeIntervalSince(now)))) }
}
