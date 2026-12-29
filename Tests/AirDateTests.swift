import Foundation

@main struct AirDateTests {
    static func check(_ condition: @autoclosure () -> Bool, _ message: String) { guard condition() else { fatalError(message) } }
    static func programme(_ id: String, first: String? = nil, text: String? = nil, made: Int? = nil) -> Programme {
        var p = Programme(id: id, title: "Example", summary: "", image: nil, version: "", guidance: nil)
        p.firstBroadcastDateTime = first; p.firstBroadcast = text; p.productionYear = made
        return p
    }
    static func show(_ id: String, _ title: String, _ episodes: [CatalogueEpisode] = [], single: Bool = false) -> CatalogueShow {
        CatalogueShow(id: id, title: title, summary: "", image: nil, letter: "a", channel: "", categories: [], expectedEpisodes: episodes.count, singleEpisode: single, episodes: episodes)
    }
    static func episode(_ id: String, _ subtitle: String, series: String, number: Int?, first: String? = nil, made: Int? = nil) -> CatalogueEpisode {
        CatalogueEpisode(programme: programme(id, first: first, made: made), subtitle: subtitle, duration: "", sliceID: series, seriesTitle: series, parentPosition: number)
    }
    static func listing(_ rows: [(Int, Int, String, String)]) -> [TVMazeEpisode] {
        rows.map { TVMazeEpisode(season: $0.0, number: $0.1, name: $0.2, airdate: $0.3) }
    }
    static func results(_ rows: [[String: Any]]) throws -> [TVMazeShow] {
        try JSONDecoder().decode([TVMazeShow].self, from: JSONSerialization.data(withJSONObject: rows))
    }
    static func row(_ id: Int, _ name: String, _ premiered: String, _ channel: String?, _ country: String?, ended: String? = nil) -> [String: Any] {
        var value: [String: Any] = ["id": id, "name": name, "premiered": premiered, "status": ended == nil ? "Running" : "Ended"]
        if let ended { value["ended"] = ended }
        if let channel { value["network"] = ["name": channel, "country": country.map { ["code": $0] } as Any] }
        return value
    }
    /// Cut down from real bbc.co.uk/programmes responses.
    static func children(_ rows: [(String, String, String?)], page: Int = 1, total: Int? = nil, limit: Int = 50) -> Data {
        let list: [[String: Any]] = rows.map { ["type": $0.0, "pid": $0.1, "first_broadcast_date": $0.2 as Any? ?? NSNull()] }
        return try! JSONSerialization.data(withJSONObject: ["children": ["page": page, "total": total ?? rows.count, "limit": limit, "programmes": list]])
    }
    /// An episode as the catalogue gives it: dated by the day it reached iPlayer.
    static func released(_ id: String, _ day: String, slice: String = "episodes", text: String? = nil) -> CatalogueEpisode {
        CatalogueEpisode(programme: programme(id, first: day + "T00:00:00.000Z", text: text), subtitle: "", duration: "",
                         sliceID: slice, seriesTitle: "Series 1", broadcastDate: day + "T00:00:00.000Z")
    }
    final class BBC: @unchecked Sendable {
        var time = CategorySorting.date("2026-12-28T12:00:00Z")!, online = true
        private let lock = NSLock()
        private var requests = [String]()
        func record(_ request: String) { lock.lock(); defer { lock.unlock() }; requests.append(request) }
        var asked: [String] { lock.lock(); defer { lock.unlock() }; return requests.sorted() }
    }
    static func broadcastDates() async throws {
        let bbc = BBC()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("telly-bbc-dates-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let pages: [String: Data] = [
            "m002zm8v/children.json?page=1": children([("episode", "m0035d6k", "2026-12-27T20:00:00Z"), ("episode", "m0035d2k", "2026-12-26T20:00:00Z"), ("episode", "m002zm8w", "2026-12-25T20:10:00Z")]),
            "m000vbrk/children.json?page=1": children([("series", "m000vbrj", "2021-04-19T07:20:00+01:00")]),
            "m000vbrj/children.json?page=1": children([("episode", "m000vkv4", "2021-04-26T07:20:00+01:00")], total: 2, limit: 1),
            "m000vbrj/children.json?page=2": children([("episode", "m000vmdn", "2021-04-27T07:20:00+01:00")], page: 2, total: 2, limit: 1),
            "p089g8vv/children.json?page=1": children([("episode", "p089j7rb", "2022-04-24T23:00:00+01:00"), ("episode", "p089gyxd", "2020-04-27T21:30:00+01:00")]),
            "b006xtbj/children.json?page=1": children([("episode", "b007bs5r", "1995-09-03T20:30:00+01:00")]),
            "m0035d2k.json": Data(#"{"programme":{"pid":"m0035d2k","first_broadcast_date":"2026-12-26T20:00:00Z"}}"#.utf8)]
        func service(_ name: String = "a") -> AirDateService {
            AirDateService(folder: folder.appendingPathComponent(name), now: { bbc.time }) { url in
                guard bbc.online else { throw URLError(.notConnectedToInternet) }
                let request = String(url.absoluteString.dropFirst("https://www.bbc.co.uk/programmes/".count))
                bbc.record(request)
                guard let data = pages[request] else { throw URLError(.badServerResponse) }
                return data
            }
        }
        let slice = "m002zm8t-structural-1-m002zm8v"
        let midwife = show("m002zm8t", "Call the Midwife: Sisters in Arms",
                           ["m0035d6k", "m0035d2k", "m002zm8w"].map { released($0, "2026-12-25", slice: slice, text: "25 Dec 2026") })
        bbc.online = false
        let offline = await service().filled(midwife)
        check(offline == nil, "A failed lookup leaves the iPlayer dates")
        bbc.online = true
        let found = await service().filled(midwife)
        let dated = found ?? midwife
        check(dated.episodes.map { AirDate.short($0.programme) } == ["27 Dec 2026", "26 Dec 2026", "25 Dec 2026"], "A box set takes its UK television days")
        check(dated.episodes.map(\.broadcastDate) == ["2026-12-27T00:00:00.000Z", "2026-12-26T00:00:00.000Z", "2026-12-25T00:00:00.000Z"], "Ordering uses the same days")
        check(AirDate.latest(dated, now: bbc.time) == "Latest episode 27 December 2026", "The latest line follows")
        check(bbc.asked == ["m002zm8v/children.json?page=1"], "One request covers the series")
        bbc.time += 400 * 86400
        let kept = await service().filled(midwife)
        check(kept == found && bbc.asked.count == 1, "A past date is kept for good")

        // On iPlayer before the television showing
        bbc.time = CategorySorting.date("2026-12-26T09:00:00Z")!
        let early = await service("early").filled(midwife)
        let coming = early ?? midwife
        check(AirDate.label(coming.episodes[1].programme, now: bbc.time) == "Airs 26 December 2026" && coming.episodes[1].broadcastDate == "2026-12-25T00:00:00.000Z", "A coming showing is named, and ordering keeps the release day")
        check(AirDate.latest(coming, now: bbc.time) == "Latest episode 25 December 2026", "An episode out before its showing still counts")
        bbc.time += 2 * 86400
        _ = await service("early").filled(midwife)
        check(bbc.asked.count == 3, "A date that was still to come is checked again")

        // The programme's own list, its series and their pages
        bbc.time = CategorySorting.date("2026-12-28T12:00:00Z")!
        let bluey = show("m000vbrk", "Bluey", ["m000vkv4", "m000vmdn", "m0000000"].map { released($0, "2021-04-26") })
        let walked = await service("walk").filled(bluey)
        check(walked?.episodes.map { AirDate.short($0.programme) } == ["26 Apr 2021", "27 Apr 2021", "26 Apr 2021"], "Series are followed page by page; an unlisted episode keeps its date")
        _ = await service("walk").filled(bluey)
        check(bbc.asked.count == 6, "What the lists lack is not asked for again at once")

        // Repeats, earlier first showings, films and one-offs
        let people = show("p089g8rs", "Normal People", ["p089gyxd", "p089j7rb"].map { released($0, "2020-04-26", slice: "p089g8rs-structural-1-p089g8vv") })
        let repeated = await service("other").filled(people)
        check(repeated?.episodes.map { AirDate.short($0.programme) } == ["27 Apr 2020", "26 Apr 2020"], "A repeat two years on is not a first showing")
        let comedy = show("b006xtbg", "Keeping Up Appearances", [released("b007bs5r", "2002-06-23", slice: "b006xtbg-structural-5-b006xtbj")])
        let older = await service("other").filled(comedy)
        check(older?.episodes.map { AirDate.short($0.programme) } == ["3 Sep 1995"], "An earlier broadcast is the first showing")
        let requests = bbc.asked.count
        let film = show("m0012w6j", "Paddington", [released("m0012w6j", "2014-01-01", text: "2014")], single: true)
        let unchanged = await service("other").filled(film)
        check(unchanged == nil && bbc.asked.count == requests, "A year-only film is left alone")
        let oneOff = await service("other").filled(show("m0035d2k", "A One-off", [released("m0035d2k", "2026-12-25")], single: true))
        check(oneOff?.episodes.map { AirDate.short($0.programme) } == ["26 Dec 2026"] && bbc.asked.contains("m0035d2k.json"), "A one-off has a page of its own")
    }
    static func main() async throws {
        // Text
        let now = ISO8601DateFormatter().date(from: "2026-12-28T12:00:00Z")!
        let dated = programme("a", first: "2012-07-23T20:30:00.000Z", text: "9:30pm 23 Jul 2012")
        check(AirDate.short(dated) == "23 Jul 2012" && AirDate.label(dated, now: now) == "First shown 23 July 2012", "Full date on cards and pages")
        let film = programme("b", first: "2021-01-01T00:00:00.000Z", text: "2021")
        check(AirDate.short(film) == "2021" && AirDate.label(film, now: now) == "Released 2021", "BBC year-only dates never become 1 January")
        check(AirDate.label(programme("c", first: "2027-01-02T21:00:00Z"), now: now) == "Airs 2 January 2027", "Early releases say when they air")
        check(AirDate.label(programme("d", made: 1997), now: now) == "Made in 1997" && AirDate.short(programme("e")) == nil, "Production year is labelled as such; unknown stays blank")

        // ITV sends its latest or next repeat
        let repeated: [String: Any] = ["broadcastDateTime": "2027-01-01T18:00:00Z", "availabilityFrom": "2025-07-03T18:00:00Z", "productionYear": 1997]
        check(ITVCatalogueAPI.firstShown([repeated], now: now) == [nil], "An ITV repeat is not a first showing")
        let recent: [String: Any] = ["broadcastDateTime": "2026-12-27T20:30:00Z", "availabilityFrom": "2026-12-27T07:00:00Z", "productionYear": 2025]
        check(ITVCatalogueAPI.firstShown([recent], now: now) == ["2026-12-27T20:30:00Z"], "A new ITV episode keeps its date")
        func itv(_ shown: String?, added: String, made: Int) -> [String: Any] {
            var value: [String: Any] = ["availabilityFrom": added + "T07:00:00Z", "productionYear": made]
            value["broadcastDateTime"] = shown.map { $0 + "T22:00:00Z" }
            return value
        }
        let boxSet = ["2026-12-27", "2027-01-05", "2027-01-07"].map { itv($0, added: "2026-12-27", made: 2024) }
        check(ITVCatalogueAPI.firstShown(boxSet, now: now) == ["2026-12-27T22:00:00Z", "2026-12-27T07:00:00Z", "2026-12-27T07:00:00Z"], "A new box set goes by the day it was added until each episode has been on television")
        let weekly = ["2026-09-20", "2026-09-27", "2026-10-05"].map { itv($0, added: "2026-09-20", made: 2022) }
        check(ITVCatalogueAPI.firstShown(weekly, now: now) == ["2026-09-20T22:00:00Z", "2026-09-27T22:00:00Z", "2026-10-05T22:00:00Z"], "Episodes added together keep their own television days")
        let archive = [itv("2015-01-12", added: "2025-11-06", made: 2014), itv("2024-09-23", added: "2025-11-06", made: 2014), itv(nil, added: "2025-11-06", made: 2014)]
        check(ITVCatalogueAPI.firstShown(archive, now: now) == ["2015-01-12T22:00:00Z", nil, nil], "An older series keeps its first showings but not a repeat, nor the day it was added")

        // Choosing the programme
        let creatures = try results([row(42836, "All Creatures Great and Small", "2020-09-01", "5", "GB"), row(8090, "All Creatures Great and Small", "1978-01-08", "BBC One", "GB", ended: "1990-12-24")])
        check(AirDateMatcher.show(titled: "All Creatures Great & Small", provider: .channel5, in: creatures)?.id == 42836, "The broadcaster decides between remakes")
        check(AirDateMatcher.show(titled: "All Creatures Great and Small", provider: .bbc, in: creatures)?.years == "1978–1990", "Ended series show both years")
        check(AirDateMatcher.show(titled: "All Creatures Great and Small", provider: .itv, in: creatures) == nil, "An ambiguous title is left blank")
        let vera = try results([row(1, "Vera", "2023-01-21", "RTS1", "RS"), row(2, "Vera", "2011-05-01", "ITV1", "GB", ended: "2025-01-02"), row(3, "Marta a Věra", "2014-03-31", "ČT1", "CZ")])
        check(AirDateMatcher.show(titled: "Vera", provider: .itv, in: vera)?.id == 2, "Foreign namesakes are ignored")
        check(AirDateMatcher.show(titled: "Midsomer Murders", provider: .itv, in: try! results([row(328, "Midsomer Murders", "1998-03-22", nil, nil)]))?.years == "1998–present", "A programme without a listed channel still matches; running series say so")

        var unmade = row(49611, "Ludwig", "", "BBC One", "GB", ended: ""); unmade["premiered"] = NSNull(); unmade["ended"] = NSNull()
        check(AirDateMatcher.show(titled: "Ludwig", provider: .bbc, in: try! results([row(68919, "Ludwig", "2024-09-25", "BBC iPlayer", "GB"), unmade]))?.id == 68919, "An entry that was never shown doesn't make a title ambiguous")

        // Filling episodes
        let maze = listing([(1, 1, "Hidden Depths", "2011-05-01"), (1, 2, "Telling Tales", "2011-05-08"), (2, 1, "The Ghost Position", "2012-04-22")])
        let source = show("itv:1", "Vera", [
            episode("1", "Episode 1 · Hidden Depths", series: "Series 1", number: 1, made: 2009),
            episode("2", "Episode 2 · Telling Tales", series: "Series 1", number: 2, first: "2000-01-01T00:00:00Z"),
            episode("3", "Episode 1 · Episode 1", series: "Series 2", number: 1)])
        let filled = AirDateMatcher.filled(source, from: maze)
        check(filled.episodes.map { AirDate.short($0.programme) } == ["1 May 2011", "8 May 2011", "22 Apr 2012"], "Missing dates fill by title, then number; a series doesn't mix sources that disagree")
        check(filled.episodes.map(\.id) == source.episodes.map(\.id) && filled.episodes[0].sliceID == "Series 1", "Filling never changes identity or order")
        check(AirDate.latest(filled, now: now) == "Latest episode 22 April 2012", "Newest known date summarises the programme")
        let ended = CategorySorting.date("2012-04-22")
        check(AirDate.latest(filled, finished: ended, now: now) == "Final episode 22 April 2012", "A finished programme's last episode is its final one")
        check(AirDate.latest(filled, finished: CategorySorting.date("2025-01-02"), now: now) == "Latest episode 22 April 2012", "Not final when the broadcaster lacks the last episode")
        check(filled.series.map { AirDate.years($0) } == ["2011", "2012"] && AirDate.years(source.series[1]) == nil, "Each series shows its year or years; unknown stays blank")
        let renumbered = show("u:1", "Vera", [
            episode("4", "Unlisted Story", series: "Series 1", number: 1), episode("5", "Hidden Depths", series: "Series 1", number: 2),
            episode("6", "Episode 1", series: "Series 2", number: 1)])
        check(AirDateMatcher.filled(renumbered, from: maze).episodes.map { AirDate.short($0.programme) } == [nil, "1 May 2011", nil], "Numbers are ignored when titles show they disagree")
        // The listing has names for only some episodes, and one title was used before
        let sparse = listing([(5, 1, "The Great Show", "2017-09-26"), (18, 1, "Episode 1", "2024-04-23"), (20, 1, "Pigs in Clover", "2025-03-27"), (20, 2, "Episode 2", "2025-04-03"), (24, 1, "Episode 1", "2026-10-29")])
        let vet = show("c5:1", "The Vet", [
            episode("8", "Episode 1 · Wedding Bells", series: "Series 18", number: 1), episode("9", "Episode 1 · Pigs in Clover", series: "Series 20", number: 1),
            episode("10", "Episode 2 · The Great Show", series: "Series 20", number: 2), episode("11", "Episode 1", series: "Series 24", number: 1)])
        check(AirDateMatcher.filled(vet, from: sparse).episodes.map { AirDate.short($0.programme) } == ["23 Apr 2024", "27 Mar 2025", "3 Apr 2025", "29 Oct 2026"], "An unnamed episode in the listing isn't a disagreement, and a reused title gives way to the number")
        // One source for each series
        let imported = listing([(1, 1, "Pilot", "2022-05-05"), (1, 2, "Chapel Hill", "2022-05-05"), (1, 3, "The Great Dissembler", "2022-05-12")])
        func bought(_ days: [String?]) -> CatalogueShow {
            show("itv:3", "The Staircase", zip(["Pilot", "Chapel Hill", "The Great Dissembler"], days).enumerated().map { index, item in
                episode("s\(index)", "Episode \(index + 1) · \(item.0)", series: "Series 1", number: index + 1, first: item.1.map { $0 + "T21:00:00Z" })
            })
        }
        func days(_ show: CatalogueShow, home: Bool) -> [String?] { AirDateMatcher.filled(show, from: imported, home: home).episodes.map { AirDate.short($0.programme) } }
        check(days(bought(["2026-07-25", "2026-07-25", "2026-08-01"]), home: false) == ["25 Jul 2026", "25 Jul 2026", "1 Aug 2026"], "A bought series keeps the days this channel showed it")
        check(days(bought(["2026-07-25", nil, nil]), home: false) == ["5 May 2022", "5 May 2022", "12 May 2022"], "Partly dated, it takes them all from the fuller source")
        check(days(bought(["2026-07-25", "2026-07-25", nil]), home: false) == ["5 May 2022", "5 May 2022", "12 May 2022"], "Never some from each")
        check(days(bought(["2022-05-05", "2022-05-06", nil]), home: false) == ["5 May 2022", "6 May 2022", "12 May 2022"], "Sources that agree can complete each other")
        check(days(bought(["2026-07-25", "2026-07-25", "2026-08-01"]), home: true) == ["5 May 2022", "5 May 2022", "12 May 2022"], "ITV's own series go by the record of first showings")
        let stray = listing([(2, 1, "The Nail Biter", "2013-06-06"), (2, 2, "Career Suicide", "2013-06-13"), (2, 3, "You're Fired", "2013-06-20"), (5, 9, "Confidential", "2017-03-09")])
        let salon = show("c5:2", "Hair", [
            episode("h1", "Episode 1 · The Nail Biter", series: "Series 2", number: 1), episode("h2", "Episode 2 · Career Suicide", series: "Series 2", number: 2),
            episode("h3", "Episode 3 · You're Fired", series: "Series 2", number: 3), episode("h4", "Episode 4 · Confidential", series: "Series 2", number: 4)])
        check(AirDateMatcher.filled(salon, from: stray).episodes.map { AirDate.short($0.programme) } == ["6 Jun 2013", "13 Jun 2013", "20 Jun 2013", nil], "A title shared with a much later series gives no date")
        let remake = show("itv:2", "Vera", [episode("7", "Episode 1", series: "Series 1", number: 1, made: 2024)])
        check(AirDateMatcher.filled(remake, from: maze).episodes[0].programme.firstBroadcastDateTime == nil, "A date far from the production year is refused")

        // Lookups and the saved copy
        final class Fixture: @unchecked Sendable { var paths = [String](), time = Date(timeIntervalSince1970: 1_800_000_000), online = true, status = "Running" }
        let fixture = Fixture()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("telly-air-dates-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        func service() -> AirDateService {
            AirDateService(folder: folder, pace: 0.01, now: { fixture.time }) { url in
                guard fixture.online else { throw URLError(.notConnectedToInternet) }
                fixture.paths.append(url.path)
                guard url.path == "/search/shows" else { return Data(#"[{"season":1,"number":1,"name":"Hidden Depths","airdate":"2011-05-01"}]"#.utf8) }
                guard url.query?.contains("Vera") == true else { return Data("[]".utf8) }
                return Data(#"[{"score":1,"show":{"id":2,"name":"Vera","premiered":"2011-05-01","ended":"2025-01-02","status":"\#(fixture.status)","network":{"name":"ITV1","country":{"code":"GB"}},"webChannel":null}}]"#.utf8)
            }
        }
        fixture.online = false
        let offline = await service().filled(source)
        check(offline == nil, "A failed first lookup leaves the page as it was")
        fixture.online = true
        let first = service()
        let years = await first.years(source), looked = await first.filled(source)
        check(years == "2011–present" && looked?.episodes[0].programme.firstBroadcastDateTime == "2011-05-01T00:00:00Z", "One search supplies both the years and the episode dates")
        check(fixture.paths == ["/search/shows", "/shows/2/episodes"], "One search and one episode list")
        let relaunched = await service().filled(source)
        check(relaunched == looked && fixture.paths.count == 2, "A new launch uses the saved copy without the network")
        fixture.time += 31 * 86400; fixture.online = false
        let stale = await service().filled(source)
        check(stale == looked, "The saved copy survives a failed refresh")
        fixture.online = true; fixture.status = "Ended"
        _ = await service().filled(source)
        check(fixture.paths.count == 4, "A running series is refreshed in time")
        fixture.time += 900 * 86400
        let finished = await service().years(source)
        _ = await service().filled(source)
        let finale = await service().finished(source)
        check(finale == CategorySorting.date("2025-01-02"), "The day it ended is kept")
        check(finished == "2011–2025" && fixture.paths.count == 4, "A finished series is never looked up again")
        let unknown = show("u:9", "Nothing Like It")
        _ = await service().years(unknown); _ = await service().years(unknown)
        check(fixture.paths.count == 5, "An unknown title is remembered too")
        let shared = service(), another = show("itv:4", "Vera")
        async let left = shared.years(another, card: true)
        async let right = shared.years(another, card: true)
        let both = await [left, right]
        check(both == ["2011–2025", "2011–2025"] && fixture.paths.count == 6, "The same card in two rows asks once")
        await shared.prepare(saved: [], then: [])   // finishing the queue writes anything still unsaved
        let oneOff = await service().years(show("itv:3", "Vera", single: true))
        check(oneOff == nil && fixture.paths.count == 6, "Films never take a series' years")
        let queue = [another, show("c5:1", "First Unknown"), show("c5:2", "A Film", single: true), show("c5:3", "Second Unknown")]
        await service().prepare(saved: [], then: queue)
        check(fixture.paths.count == 8, "The background queue asks only about programmes it doesn't know")
        await service().prepare(saved: [], then: queue)
        check(fixture.paths.count == 8, "After a restart the queue has nothing left to ask")
        fixture.online = false
        await service().prepare(saved: [], then: [show("c5:4", "Third Unknown")])
        fixture.online = true
        await service().prepare(saved: [], then: [show("c5:4", "Third Unknown")])
        check(fixture.paths.count == 9, "A programme that couldn't be asked about is tried again")
        // Saved programmes hold no episode list of their own, yet all their dates are fetched ahead of the rest
        try FileManager.default.removeItem(at: folder); fixture.paths = []
        await service().prepare(saved: [show("itv:5", "Vera")], then: [show("c5:5", "Fourth Unknown")])
        check(fixture.paths == ["/search/shows", "/shows/2/episodes", "/search/shows"], "Saved programmes come first, with their episodes")
        fixture.online = false
        var opened = source; opened = CatalogueShow(id: "itv:5", title: opened.title, summary: "", image: nil, letter: "v", channel: "ITV", categories: [], expectedEpisodes: 3, singleEpisode: false, episodes: opened.episodes)
        let ready = await service().filled(opened)
        check(ready?.episodes[0].programme.firstBroadcast == "1 May 2011", "A saved programme opens with its dates, even offline")
        try await broadcastDates()
        print("PASS: BBC television dates, first-shown text, year-only films, ITV repeats, remakes, title/number matching and the saved copy")
    }
}
