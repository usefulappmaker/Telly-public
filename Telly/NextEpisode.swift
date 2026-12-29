// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// One showing in Freeview's TV guide, on a channel belonging to one of Telly's broadcasters.
struct GuideEvent: Codable, Equatable {
    let provider: ContentProvider
    let title: String      // as AirDateMatcher.key
    let detail: String?    // "Series 28 Episode 17", "30/12/2026"; often missing
    let start: Date
    let online: Date?      // when catch-up begins; EastEnders is on iPlayer from 6 am
    let isNew: Bool
}

/// When a programme's next new episode can first be watched. The guide is full of repeats, so a showing counts
/// only when something proves it new; otherwise the page says nothing.
enum NextEpisode: Equatable {
    case at(Date)
    case on(Date)          // only the day is known, in UK time

    struct Slot: Hashable, Comparable {
        let series: Int, number: Int
        static func < (a: Slot, b: Slot) -> Bool { (a.series, a.number) < (b.series, b.number) }
    }
    private static let london: Calendar = {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/London")!; return c
    }()
    private static func captures(_ text: String, _ pattern: String) -> [Int]? {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).flatMap { Int(text[$0]) } }
    }
    /// "Series 28 Episode 17", "Series 4: 2. Gibraltar", "Series 5: Episode 1".
    static func slot(_ text: String) -> Slot? {
        guard let n = captures(text, #"\b(?:series|season)\s+(\d+)\b\s*[:,]?\s*(?:episode\s+(\d+)\b|(\d+)(?:\.|\s*$))"#), n.count == 2 else { return nil }
        return Slot(series: n[0], number: n[1])
    }
    static func slot(_ episode: CatalogueEpisode) -> Slot? {
        if let slot = Self.slot(episode.subtitle) { return slot }
        guard let series = captures(episode.seriesTitle, #"\b(?:series|season)\s+(\d+)\b"#)?.first, let number = episode.parentPosition else { return nil }
        return Slot(series: series, number: number)
    }
    /// Daily programmes are named after the day they are shown: "30/12/2026", "Series 67: 251. Monday 28 Dec".
    static func isNamedAfterItsDay(_ detail: String, _ start: Date) -> Bool {
        let day = london.dateComponents([.day, .month, .year], from: start)
        guard let d = day.day, let m = day.month, let y = day.year else { return false }
        let month = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][m - 1]
        return detail.range(of: #"\b0?\#(d)/0?\#(m)/\#(y)\b|\b0?\#(d) \#(month)[a-z]*\b(?! (?!\#(y))\d{4})"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
    /// Channel 4's own "Fri 1 Jan" has no year. A saved page may be old, so a day already gone is ignored.
    static func day(_ label: String?, now: Date) -> Date? {
        guard let label, let range = label.range(of: #"\b\d{1,2} [A-Z][a-z]{2}\b"#, options: .regularExpression) else { return nil }
        let year = london.component(.year, from: now)
        return [year, year + 1].compactMap { CategorySorting.date("\(label[range]) \($0)") }
            .first { $0 >= london.startOfDay(for: now) && $0.timeIntervalSince(now) < 90 * 86400 }
    }

    static func find(_ show: CatalogueShow, guide: [GuideEvent], upcoming: TVMazeUpcoming? = nil, ended: Bool = false, now: Date = Date()) -> NextEpisode? {
        guard !show.singleEpisode else { return nil }
        let title = AirDateMatcher.key(show.title)
        let available = Set(show.episodes.compactMap { Self.slot($0) }), newest = available.max()
        let latest = show.episodes.compactMap { AirDate.date($0.programme) }.max().map(london.startOfDay)
        // Another broadcaster's dates say nothing about when this one gets the episode.
        let maze = upcoming?.home == true ? upcoming : nil
        let previous = maze?.previous.flatMap { e in e.season.flatMap { s in e.number.map { Slot(series: s, number: $0) } } }
        let showings = guide.filter { event in
            guard event.provider == show.provider, event.title == title, event.start > now, event.online.map({ $0 > now }) ?? true else { return false }
            if let slot = event.detail.flatMap({ Self.slot($0) }) {
                if available.contains(slot) { return false }
                if let previous, previous.series == slot.series, slot.number <= previous.number { return false }
            }
            let day = london.startOfDay(for: event.start)
            if let latest, latest >= day { return false }
            // Today's episode may already be online before it is on television.
            if let last = maze?.previous, let stamp = CategorySorting.date(last.airstamp), stamp <= now,
               let aired = CategorySorting.date(last.airdate), london.isDate(aired, inSameDayAs: day) { return false }
            return true
        }
        let proven = showings.filter { event in
            if event.isNew { return true }
            guard !ended, let detail = event.detail else { return false }
            if isNamedAfterItsDay(detail, event.start) { return true }
            guard let slot = Self.slot(detail), let newest else { return false }
            // The rest of the newest series, or the start of the one after it; soaps number straight on.
            return slot.series == newest.series ? slot.number > newest.number
                : slot.series == newest.series + 1 && (slot.number == 1 || slot.number > newest.number)
        }
        var times = proven.map { min($0.start, $0.online ?? $0.start) }
        func onDay(_ day: Date) -> NextEpisode {
            if let time = times.filter({ london.isDate($0, inSameDayAs: day) }).min() { return .at(time) }
            let that = showings.filter { london.isDate($0.start, inSameDayAs: day) }
            return that.count == 1 ? .at(that[0].start) : .on(day)
        }
        if let day = Self.day(show.nextEpisodeLabel, now: now) { return onDay(day) }
        var unknownTime: Date?
        if !ended, let next = maze?.next, let day = CategorySorting.date(next.airdate), latest.map({ $0 < london.startOfDay(for: day) }) ?? true {
            // Without a time of day, TVmaze's timestamp is only a placeholder.
            if next.airtime?.isEmpty == false, let stamp = CategorySorting.date(next.airstamp) { if stamp > now { times.append(stamp) } }
            else if day >= london.startOfDay(for: now) { unknownTime = day }
        }
        return times.min().map { NextEpisode.at($0) } ?? unknownTime.map(onDay)
    }

    /// In the Apple TV's own day and time, naming the zone so nobody takes it for UK time.
    func text(zone: TimeZone = .current) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.amSymbol = "am"; f.pmSymbol = "pm"
        switch self {
        case .on(let day):
            f.timeZone = Self.london.timeZone; f.dateFormat = "EEE d MMMM"
            return "Next episode \(f.string(from: day)) (UK date)"
        case .at(let date):
            f.timeZone = zone; f.dateFormat = "EEE d MMMM, h:mm a"
            return "Next episode \(f.string(from: date)) (\(Self.name(zone, date)))"
        }
    }
    /// Short names such as EDT are only known to the regions that use them; elsewhere they read "GMT-4".
    static func name(_ zone: TimeZone, _ date: Date) -> String {
        let style: NSTimeZone.NameStyle = zone.isDaylightSavingTime(for: date) ? .shortDaylightSaving : .shortStandard
        let names = ["en_AU", "en_CA", "en_GB", "en_IE", "en_IN", "en_NZ", "en_US", "en_ZA"].compactMap { zone.localizedName(for: style, locale: Locale(identifier: $0)) }
        if zone.secondsFromGMT(for: date) == 0 { return "GMT" }  // otherwise "GMT+0"
        return names.first { $0.range(of: #"\d"#, options: .regularExpression) == nil } ?? names.first ?? zone.abbreviation(for: date) ?? zone.identifier
    }

    static func line(for show: CatalogueShow) async -> String? {
        guard !show.singleEpisode else { return nil }
        async let guide = TVGuide.shared.events()
        async let upcoming = AirDateService.shared.upcoming(show)
        async let ended = AirDateService.shared.ended(show)
        return await find(show, guide: guide, upcoming: upcoming, ended: ended)?.text()
    }
}

/// Freeview's guide covers all five broadcasters for about eight days. Nothing about the viewer or the programme
/// is sent. Only the broadcasters' own channels are kept, saved on the Apple TV and renewed twice a day.
actor TVGuide {
    static let shared = TVGuide()
    private struct Saved: Codable { let fetched: Date, events: [GuideEvent] }
    private let fetch: @Sendable (URL) async throws -> Data
    private let file: URL
    private let now: @Sendable () -> Date
    private lazy var saved: Saved? = try? JSONDecoder().decode(Saved.self, from: Data(contentsOf: file))
    private var loading: Task<[GuideEvent]?, Never>?

    init(file: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("AirDates/guide.json"),
         now: @escaping @Sendable () -> Date = { Date() }, fetch: @escaping @Sendable (URL) async throws -> Data = AirDateService.load) {
        self.file = file; self.now = now; self.fetch = fetch
    }
    /// If a refresh fails, the saved guide is used.
    func events() async -> [GuideEvent] {
        if let saved, now().timeIntervalSince(saved.fetched) < 12 * 3600 { return saved.events }
        if let loading { return await loading.value ?? saved?.events ?? [] }
        let task = Task { [fetch, start = now()] in await Self.download(from: start, fetch) }
        loading = task
        let found = await task.value
        loading = nil
        guard let found else { return saved?.events ?? [] }
        let fresh = Saved(fetched: now(), events: found)
        saved = fresh
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(fresh).write(to: file, options: .atomic)
        return found
    }
    private static func download(from now: Date, _ fetch: @Sendable (URL) async throws -> Data) async -> [GuideEvent]? {
        let midnight = (now.timeIntervalSince1970 / 86400).rounded(.down) * 86400
        var events = [GuideEvent]()
        for day in 0..<9 {
            // 64257 is Freeview's London area.
            guard let data = try? await fetch(URL(string: "https://www.freeview.co.uk/api/tv-guide?nid=64257&start=\(Int(midnight) + day * 86400)")!) else { return nil }
            if data.isEmpty { break }  // further ahead than the guide goes
            guard let found = autoreleasepool(invoking: { parse(data) }) else { return nil }
            events += found
        }
        return events.isEmpty ? nil : events
    }
    static func provider(_ channel: String) -> ContentProvider? {
        // The hour-later channels repeat what has already been shown.
        guard !channel.contains("+1"), !channel.contains("JaVu") else { return nil }
        let homes: [(ContentProvider, [String])] = [
            (.bbc, ["BBC ONE", "BBC TWO", "BBC THREE", "BBC FOUR", "CBBC", "CBeebies"]), (.itv, ["ITV1", "ITV2", "ITV3", "ITV4", "ITV Quiz"]),
            (.channel4, ["Channel 4", "E4", "More 4", "4seven", "Film4"]), (.u, ["U&"])]
        if let home = homes.first(where: { $0.1.contains { channel.hasPrefix($0) } }) { return home.0 }
        return ["5", "5 HD", "5USA", "5STAR", "5DRAMA", "5ACTION"].contains(channel) ? .channel5 : nil
    }
    static func parse(_ data: Data) -> [GuideEvent]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let channels = (root["data"] as? [String: Any])?["programs"] as? [[String: Any]] else { return nil }
        let iso = ISO8601DateFormatter(), basic = DateFormatter()
        basic.locale = Locale(identifier: "en_US_POSIX"); basic.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        func date(_ value: Any?) -> Date? { (value as? String).flatMap { basic.date(from: $0) ?? iso.date(from: $0) } }
        return channels.flatMap { channel -> [GuideEvent] in
            guard let provider = (channel["title"] as? String).flatMap({ Self.provider($0) }) else { return [] }
            return (channel["events"] as? [[String: Any]] ?? []).compactMap { event in
                guard var title = event["main_title"] as? String, let start = date(event["start_time"]) else { return nil }
                let isNew = title.lowercased().hasPrefix("new: ")
                if isNew { title = String(title.dropFirst(5)) }
                return GuideEvent(provider: provider, title: AirDateMatcher.key(title), detail: event["secondary_title"] as? String, start: start,
                                  online: date((event["on_demand"] as? [String: Any])?["start_of_availability"]), isNew: isNew)
            }
        }
    }
}
