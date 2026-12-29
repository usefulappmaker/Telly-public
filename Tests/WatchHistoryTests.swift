import Foundation

private extension Programme {
    func with(id: String) -> Programme { Programme(id: id, title: title, summary: summary, image: image, version: version, guidance: guidance) }
}

@main struct WatchHistoryTests {
    @MainActor static func main() throws {
        func episode(_ id: String, season: Int = 1, number: Int, date: String? = nil) -> CatalogueEpisode {
            var programme = Programme(id: id, title: "Example", summary: "", image: nil, version: "v0000001", guidance: nil)
            programme.showID = "b0000001"; programme.showTitle = "Example"; programme.episodeSubtitle = "Series \(season): \(number). Episode title"
            return CatalogueEpisode(programme: programme, subtitle: programme.episodeSubtitle!, duration: "1 hour", sliceID: "s\(season)", seriesTitle: "Series \(season)", parentPosition: number, broadcastDate: date)
        }
        let one = episode("b0000002", number: 1), two = episode("b0000003", number: 2), three = episode("b0000004", number: 3), nextSeries = episode("b0000005", season: 2, number: 1)
        var show = CatalogueShow(id: "b0000001", title: "Example", summary: "", image: nil, letter: "e", channel: "BBC", categories: [], expectedEpisodes: 4, singleEpisode: false, episodes: [nextSeries, three, two, one], indexedAt: Date())
        precondition(EpisodeSequence.ordered(show.episodes).map(\.id) == [one.id, two.id, three.id, nextSeries.id], "Programme page starts at Episode 1, in series order")
        precondition(EpisodeSequence.orderedSeries(show.series).map(\.title) == ["Series 1", "Series 2"], "Chronological series ordering remains available for succession")
        precondition(EpisodeSequence.next(after: one, in: show)?.id == two.id, "API newest-first must not reverse watch order")
        precondition(EpisodeSequence.next(after: three, in: show)?.id == nextSeries.id, "Advance to the first episode of the next series")
        precondition(EpisodeSequence.next(after: nextSeries, in: show) == nil, "Final episode has no invented successor")
        precondition(EpisodeSequence.latestSeries(show.series)?.title == "Series 2", "Programme page defaults to most recent season")
        precondition(EpisodeSequence.displayed([three,two,one],.forward).map(\.id) == [one.id,two.id,three.id], "Normal series keep forward episode order")
        // The BBC files all drama under "drama-and-soaps", which must not make a drama behave like a soap.
        var drama = show
        drama.categories = ["drama-and-soaps"]
        precondition(!EpisodeSequence.isSoap(drama) && EpisodeSequence.displayed([nextSeries,three,two,one],.forward).map(\.id) == [one.id,two.id,three.id,nextSeries.id], "BBC drama lists first to last")
        precondition(EpisodeSequence.next(after: one,in:drama)?.id == two.id, "BBC drama plays on")
        var soap = show
        soap.title = "EastEnders"; soap.categories = ["drama-and-soaps","soaps"]
        precondition(EpisodeSequence.isSoap(soap), "Use available soap category tags")
        precondition(EpisodeSequence.displayed([one,three,two],.newest).map(\.id) == [three.id,two.id,one.id], "Soaps list their newest episode first")
        precondition(EpisodeSequence.next(after: one,in:soap)?.id == two.id, "Soaps play on to the following episode")
        var doubleOne = one, doubleTwo = two, tomorrow = three
        doubleOne.broadcastDate = "2026-10-27T06:00:00Z"; doubleTwo.broadcastDate = doubleOne.broadcastDate
        tomorrow.broadcastDate = "2026-10-28T06:00:00Z"
        soap.episodes = [tomorrow,doubleTwo,doubleOne]
        precondition(EpisodeSequence.next(after:doubleOne,in:soap)?.id == doubleTwo.id,"Same-time double bill uses episode position before tomorrow")
        soap.categories = []
        precondition(EpisodeSequence.isSoap(soap), "Known soap fallback when tags are omitted")
        soap.title = "Long-running documentary"; soap.expectedEpisodes = 1011
        precondition(!EpisodeSequence.isSoap(soap), "Episode count alone does not make a soap")
        let oldYear = CatalogueEpisode(programme:one.programme,subtitle:"Old",duration:"",sliceID:"year25",seriesTitle:"2025",broadcastDate:"2025-12-31T20:00:00Z")
        let newYear = CatalogueEpisode(programme:two.programme,subtitle:"New",duration:"",sliceID:"year26",seriesTitle:"2026",broadcastDate:"2026-01-01T20:00:00Z")
        soap.episodes = [oldYear,newYear]
        precondition(EpisodeSequence.latestSeries(soap.series)?.title == "2026", "Year-based series select latest year")
        let unknownA = CatalogueSeries(id:"a",title:"Specials",episodes:[oldYear]), unknownB = CatalogueSeries(id:"b",title:"Episodes",episodes:[newYear])
        precondition(EpisodeSequence.latestSeries([unknownA,unknownB])?.id == "b", "Undated season labels use episode broadcast dates")
        soap.title = "EastEnders"
        let archive = (1...1011).map { episode("archive-\($0)",number:$0) }
        let listed = EpisodeSequence.displayed(archive,EpisodeSequence.reading(soap, series: soap.series, byYear: false))
        precondition(listed.map(\.id) == (1...1011).reversed().map { "archive-\($0)" }, "A 1,011-episode soap archive is one list, newest first")
        // What Play offers.
        func toPlay(_ episodes: [CatalogueEpisode], _ reading: EpisodeSequence.Reading = .forward, watched: Set<String> = []) -> String? {
            EpisodeSequence.toPlay(episodes, reading, watched: { watched.contains($0) })?.id
        }
        precondition(toPlay(listed,.newest,watched:["archive-1"]) == "archive-1011", "A soap plays its newest episode")
        precondition(toPlay(EpisodeSequence.displayed([doubleOne,tomorrow,one],.newest),.newest) == tomorrow.id, "An undated extra is not a soap's newest episode")
        precondition(toPlay([one,two,three]) == one.id && toPlay([one,two,three],watched:[two.id]) == three.id, "Play follows the last watched episode")
        precondition(toPlay([one,two,three],watched:[three.id]) == one.id && toPlay([one,two],watched:[one.id,two.id]) == one.id && toPlay([]) == nil, "Then the first unwatched, then the first")
        var paid = one.programme; paid.premium = true
        let paidOne = CatalogueEpisode(programme:paid,subtitle:"Episode 1",duration:"",sliceID:"s1",seriesTitle:"Series 1",parentPosition:1)
        precondition(toPlay([paidOne,two]) == two.id && toPlay([paidOne]) == one.id, "Subscription episodes only when there is nothing else")
        // Badge and name on an episode's card; the series button shows the series.
        func label(_ subtitle: String, _ series: String, _ badge: String?, _ name: String?) {
            let found = EpisodeLabel(CatalogueEpisode(programme:one.programme,subtitle:subtitle,duration:"",sliceID:"s",seriesTitle:series))
            precondition(found == EpisodeLabel(badge:badge,name:name), "\(subtitle) gave \(found)")
        }
        label("Series 2: 5. The Story","Series 2","Episode 5","The Story")
        label("Becoming Mrs Hayward: 1. Chapter 11","Becoming Mrs Hayward","Episode 1","Chapter 11")
        label("Series 1: Episode 3","Series 1","Episode 3",nil)
        label("Series 1: 3. Episode 3","Series 1","Episode 3",nil)
        label("Lethal Legacy: Episode 4","Lethal Legacy","Episode 4",nil)
        label("40th Anniversary: Part 2","40th Anniversary","Part 2",nil)
        label("Episode 5 · The Name","Series 1","Episode 5","The Name")
        label("7: Public Property: 11. Just Like You","7","Episode 11","Public Property: Just Like You")
        label("Season 17: Shada: Part 6 (Animated)","Season 17","Part 6","Shada (Animated)")
        label("21/01/2026","Episodes","21 Jan 2026",nil)
        label("2026: 26/12/2026","Episodes","26 Dec 2026",nil)
        label("25/12/2026 (Part 2)","Episodes","25 Dec 2026","Part 2")
        label("Late News: 27/12/2026","Episodes","27 Dec 2026","Late News")
        label("Thu, 24 Dec 2026","Episodes","Thu, 24 Dec 2026",nil)
        // Nothing is lost when the button doesn't say it, or the form is unknown.
        label("The Peter Sellers Story: Episode 3","Episodes","Episode 3","The Peter Sellers Story")
        label("Series 24: Week 12 Results","Series 24",nil,"Series 24: Week 12 Results")
        label("99/99/2026","Episodes",nil,"99/99/2026")
        // Years of a series in one list (Gardeners' World), with extras that number from one again.
        func labelled(_ id: String, _ subtitle: String, _ number: Int, series: String = "Episodes", date: String? = nil) -> CatalogueEpisode {
            CatalogueEpisode(programme:one.programme.with(id:id),subtitle:subtitle,duration:"",sliceID:series,seriesTitle:series,parentPosition:number,broadcastDate:date)
        }
        let years = [labelled("y1","2025: Episode 1",1),labelled("y2","2025: Episode 2",2),labelled("y3","2026: Episode 1",1),labelled("x1","Compilations 2026: Episode 1",1)]
        precondition(EpisodeSequence.ordered([years[3],years[2],years[1],years[0]]).map(\.subtitle) == years.map(\.subtitle), "Year by year, then the extras")
        // A later run named after its story instead of numbered (The Other Bennet Sister).
        let first = labelled("s1","Series 1: 10. Chapter 10",10,series:"Series 1",date:"2026-03-29T00:00:00Z")
        let run = [2,1].map { labelled("r\($0)","Becoming Mrs Hayward: \($0). Chapter \(10 + $0)",$0,series:"Becoming Mrs Hayward",date:"2026-12-20T00:00:00Z") }
        var bennet = show
        bennet.episodes = run + [first]
        let tabs = EpisodeSequence.orderedSeries(bennet.series)
        precondition(tabs.map(\.title) == ["Series 1","Becoming Mrs Hayward"] && EpisodeSequence.latestSeries(tabs)?.title == "Becoming Mrs Hayward", "A named run takes its place by date and opens the page")
        precondition(EpisodeSequence.next(after: first, in: bennet)?.subtitle == run[1].subtitle, "It starts at its first episode")
        // Grouped by year when the broadcaster's own grouping is out of order.
        let today = CategorySorting.date("2026-12-28T12:00:00Z")!
        func aired(_ id: String, _ subtitle: String, _ day: String?, series: String = "Episodes", number: Int? = nil) -> CatalogueEpisode {
            var programme = Programme(id: id, title: subtitle, summary: "", image: nil, version: "", guidance: nil)
            programme.firstBroadcastDateTime = day.map { $0 + "T20:00:00Z" }
            return CatalogueEpisode(programme: programme, subtitle: subtitle, duration: "", sliceID: series, seriesTitle: series, parentPosition: number, broadcastDate: programme.firstBroadcastDateTime)
        }
        func programme(_ episodes: [CatalogueEpisode]) -> CatalogueShow { var value = show; value.title = "Long-running"; value.categories = []; value.episodes = episodes; return value }
        func days(from first: String, every: Double, _ count: Int) -> [String] {
            (0..<count).map { String(ISO8601DateFormatter().string(from: CategorySorting.date(first)!.addingTimeInterval(Double($0) * every * 86400)).prefix(10)) }
        }
        let reports = programme(days(from: "2025-06-02", every: 21, 26).enumerated().map { aired("p\($0.offset)", "Report \($0.offset)", $0.element) }.reversed())
        let reportYears = EpisodeSequence.byYear(reports, now: today) ?? []
        precondition(reportYears.map(\.title) == ["2026","2025"] && EpisodeSequence.latestSeries(reportYears)?.title == "2026", "A long run without series is split by year, newest first")
        let newest = EpisodeSequence.displayed(reportYears[0].episodes,.newest)
        precondition(newest.first?.id == "p25" && toPlay(newest,.newest) == "p25" && EpisodeSequence.displayed(reportYears[1].episodes,.newest).last?.id == "p0", "A year lists and plays its newest episode first")
        precondition(EpisodeSequence.next(after: reports.episodes.first { $0.id == "p10" }!, in: reports)?.id == "p11", "The next one shown follows, whatever its year")
        let topical = programme(days(from: "2026-01-22", every: 10, 32).enumerated().map { aired("q\($0.offset)", "Debate about \($0.offset)", $0.element) })
        precondition(EpisodeSequence.byYear(topical, now: today)?.map(\.title) == ["2026"], "A topical programme with one year of episodes opens at the newest too")
        let boxSet = programme(days(from: "2026-01-22", every: 7, 26).enumerated().map { aired("b\($0.offset)", "Episode \($0.offset + 1)", $0.element, number: $0.offset + 1) })
        precondition(EpisodeSequence.byYear(boxSet, now: today) == nil, "One numbered run within a year isn't split by year")
        // A series of 15 or more lists its newest first, and turns the programme's shorter series round with it.
        func weekly(_ series: Int, _ count: Int) -> [CatalogueEpisode] {
            days(from: "202\(series)-01-05", every: 7, count).enumerated().map { aired("s\(series)e\($0.offset + 1)", "Series \(series): Episode \($0.offset + 1)", $0.element, series: "Series \(series)", number: $0.offset + 1) }
        }
        func reading(_ episodes: [CatalogueEpisode]) -> EpisodeSequence.Reading { let value = programme(episodes); return EpisodeSequence.reading(value, series: value.series, byYear: false) }
        precondition(reading(weekly(1,14) + weekly(2,14)) == .forward && reading(weekly(1,15) + weekly(2,6)) == .backward, "The length of a series decides, not the programme's total")
        func chosen(_ newest: EpisodeOrder.Newest, _ long: Int = 15, _ count: Int = 12) -> EpisodeSequence.Reading {
            let value = programme(weekly(1,count)); return EpisodeSequence.reading(value, series: value.series, byYear: false, order: EpisodeOrder(newest: newest, long: long))
        }
        precondition(chosen(.long) == .forward && chosen(.long,10) == .backward && chosen(.all) == .backward && chosen(.off,15,40) == .forward, "The viewer's choice decides")
        precondition(EpisodeSequence.reading(soap, series: soap.series, byYear: false, order: EpisodeOrder(newest: .off)) == .newest, "A soap lists its newest first whatever is chosen")
        let extras = aired("best", "Specials: Episode 1", "2022-06-01", series: "Series 2", number: 1)
        let long = EpisodeSequence.displayed([extras] + weekly(2,16),.backward)
        precondition(long.first?.id == "s2e16" && long.dropLast().last?.id == "s2e1" && long.last?.id == "best", "Newest first, then the extras")
        func rowStart(_ watched: Set<String>) -> String? { EpisodeSequence.rowStart(long, .backward, watched: { watched.contains($0) })?.id }
        precondition(toPlay(long,.backward) == "s2e1" && toPlay(long,.backward,watched:["s2e3"]) == "s2e4", "Play still goes through a long series from the start")
        precondition(rowStart([]) == "s2e16" && rowStart(["s2e3"]) == "s2e4", "Its row opens at the newest, or where the viewer has got to")
        // Channel 4 numbers some series by how they were made.
        let police = programme([
            aired("c1","Episode 1 · Left for Dead","2018-03-05",series:"Series 6",number:1), aired("c2","Episode 3 · Sudden Death","2019-04-15",series:"Series 6",number:3),
            aired("c3","Episode 25 · Murder in the Woods","2020-01-15",series:"Series 3",number:25), aired("c4","Episode 4 · The Predator","2023-12-17",series:"Series 3",number:4),
            aired("c5","Episode 1 · Rikki Neave","2022-07-04",series:"Series 4",number:1), aired("c6","Episode 22 · The Ambush","2026-09-06",series:"Series 4",number:22),
            aired("c7","Episode 15 · The Hit","2026-12-15",series:"Series 5",number:15)])
        let policeYears = EpisodeSequence.byYear(police, now: today) ?? []
        precondition(policeYears.map(\.title) == ["2026","2023","2022","2020","2019","2018"], "Series out of order by date are replaced by years")
        precondition(EpisodeSequence.displayed(policeYears[0].episodes,.newest).map(\.subtitle) == ["The Hit","The Ambush"], "Their numbers go with them")
        precondition(EpisodeSequence.next(after: police.episodes[5], in: police)?.subtitle == "Episode 15 · The Hit" && EpisodeSequence.next(after: police.episodes[6], in: police) == nil, "Dates decide what is next, and the newest has nothing after it")
        var inOrder = [CatalogueEpisode]()
        for series in 1...6 { for number in 1...4 { inOrder.append(aired("t\(series)-\(number)", "Episode \(number)", "\(2018 + series)-0\(number)-10", series: "Series \(series)", number: number)) } }
        let steady = programme(inOrder + [aired("special","Episode 5","2025-12-25",series:"Series 3",number:5)])
        precondition(EpisodeSequence.byYear(steady, now: today) == nil, "Series in order stay as they are, late special and all")
        precondition(EpisodeSequence.byYear(programme(police.episodes + [aired("c8","Undated",nil,series:"Series 5")]), now: today) == nil, "Too few dates is no reason to regroup")
        let now = Date(timeIntervalSince1970:1000), countdown = NextEpisodeCountdown(now:Date(timeIntervalSince1970:1000))
        precondition(countdown.remaining(at:now) == 15 && countdown.remaining(at:now.addingTimeInterval(14.2)) == 1, "Fifteen second countdown")
        precondition(countdown.remaining(at:now.addingTimeInterval(15)) == 0 && countdown.remaining(at:now.addingTimeInterval(100)) == 0,"Countdown reaches zero without going negative")
        show.episodes.removeAll { $0.id == one.id }
        precondition(EpisodeSequence.next(after: one, in: show)?.id == two.id, "Completed episode can expire without losing next-episode ordering")
        var dated = CatalogueEpisode(programme: one.programme, subtitle: "Monday", duration: "", sliceID: "days", seriesTitle: "Episodes", broadcastDate: "2026-10-12T20:00:00.000Z")
        var datedNext = CatalogueEpisode(programme: two.programme, subtitle: "Tuesday", duration: "", sliceID: "days", seriesTitle: "Episodes", broadcastDate: "2026-10-13T20:00:00.000Z")
        show.episodes = [datedNext, dated]
        precondition(EpisodeSequence.next(after: dated, in: show)?.id == datedNext.id, "Unnumbered episodes use broadcast dates")
        dated.broadcastDate = nil; datedNext.broadcastDate = nil; show.episodes = [datedNext, dated]
        precondition(EpisodeSequence.next(after: dated, in: show) == nil, "Do not guess order without metadata")
        show.episodes = [three, two, one]; show.expectedEpisodes = 3
        let suite = "TellyHistoryTests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = WatchHistory(defaults: defaults)
        history.update(episode: one, show: show, next: two, position: 120, duration: 3600)
        precondition(history.records.count == 1 && history.resumePosition(for: one.id) == 120, "Save resume position")
        precondition(history.records[0].show?.episodes.isEmpty == true, "History never embeds a full show catalogue")
        let reopened = WatchHistory(defaults: defaults)
        precondition(reopened.resumePosition(for: one.id) == 120 && reopened.records[0].nextEpisode?.id == two.id, "Progress and next episode persist across launches")
        let time = history.records[0].updatedAt
        history.update(episode: one, show: show, next: two, position: 120, duration: 3600)
        precondition(history.records[0].updatedAt == time, "Paused clock does not rewrite history or recency")
        history.update(episode: one, show: show, next: two, position: 3480, duration: 3600)
        precondition(history.records[0].completed && history.records[0].target?.id == two.id && history.resumePosition(for: one.id) == 0, "Finished episode offers the next episode")
        history.update(episode: two, show: show, next: three, position: 50, duration: 3600)
        precondition(history.records.count == 1 && history.records[0].episode.id == two.id && !history.records[0].completed, "Only one entry per programme, following the episode now watched")
        history.update(episode: two, show: show, next: nil, position: 55, duration: 3600)
        precondition(history.records[0].nextEpisode?.id == three.id, "Keep a known successor when a compact show is used")
        history.update(episode: two, show: show, next: three, position: 5, duration: 3600)
        precondition(history.resumePosition(for: two.id) == 5, "Start over replaces the bookmark after playback actually advances")
        history.update(episode: two, show: show, next: three, position: .nan, duration: 3600)
        history.update(episode: two, show: show, next: three, position: 100, duration: .infinity)
        precondition(history.resumePosition(for: two.id) == 5, "Unknown/invalid media times do not corrupt saved progress")
        history.update(episode: two, show: show, next: three, position: 3600, duration: 3600, ended: true)
        precondition(history.records[0].completed, "Actual end notification marks completion")
        precondition(!WatchHistory.isComplete(position: 3420, duration: 3600), "95 percent alone does not skip more than two minutes")
        precondition(WatchHistory.isComplete(position: 95, duration: 100), "Completion scales to short programmes")
        history.remove(show.id)
        precondition(WatchHistory(defaults: defaults).records.isEmpty, "Removing a programme persists")
        defaults.set(Data("bad JSON".utf8), forKey: "continueWatching-v1-" + ProfileStore.currentID)   // per-profile key since profiles
        let corrupt = WatchHistory(defaults: defaults)
        precondition(corrupt.records.isEmpty && corrupt.warning != nil, "Corrupt history does not prevent launch")
        corrupt.update(episode: one, show: show, next: two, position: 15, duration: 3600)
        precondition(corrupt.warning == nil && WatchHistory(defaults: defaults).records.count == 1, "New progress recovers from corrupt storage")
        // Per-episode progress: watched and part-watched marks survive moving on to later episodes.
        let episodeSuite = "BeebEpisodeTests-" + UUID().uuidString
        let episodeDefaults = UserDefaults(suiteName: episodeSuite)!
        defer { episodeDefaults.removePersistentDomain(forName: episodeSuite) }
        let marks = WatchHistory(defaults: episodeDefaults)
        marks.update(episode: one, show: show, next: two, position: 3590, duration: 3600, ended: true)
        marks.update(episode: two, show: show, next: three, position: 900, duration: 3600)
        precondition(marks.progress(for: one.id)?.completed == true, "A finished episode stays watched after moving on")
        precondition(marks.progress(for: two.id).map { !$0.completed && abs($0.fraction - 0.25) < 0.01 } == true, "A part-watched episode keeps its progress")
        marks.update(episode: one, show: show, next: two, position: 60, duration: 3600)
        precondition(marks.progress(for: one.id)?.completed == true, "Rewatching the start doesn't un-mark a finished episode")
        marks.setWatched(three.id, true)
        precondition(marks.progress(for: three.id)?.completed == true, "Mark watched")
        marks.setWatched(one.id, false)
        precondition(marks.progress(for: one.id) == nil, "Mark unwatched forgets the episode's progress")
        let syncNow = Date().timeIntervalSinceReferenceDate
        marks.adoptEpisodes(["records": [["id": "b0000099", "position": 10.0, "duration": 100.0, "completed": false, "updatedAt": syncNow + 10]],
                             "removed": [two.id: syncNow + 100]])
        precondition(marks.progress(for: "b0000099")?.position == 10, "Progress from another Apple TV is adopted")
        precondition(marks.progress(for: two.id) == nil, "A newer Mark unwatched from another Apple TV removes local progress")
        marks.adoptEpisodes(["records": [["id": three.id, "position": 1.0, "duration": 100.0, "completed": false, "updatedAt": syncNow - 1000]], "removed": [:]])
        precondition(marks.progress(for: three.id)?.completed == true, "Older remote progress doesn't overwrite a newer local mark")
        // Completion is sticky between Apple TVs, whichever change is newer, until the episode is marked unwatched.
        func remote(_ id: String, _ completed: Bool, _ at: Double, reset: Double? = nil) -> [String: Any] {
            var record: [String: Any] = ["id": id, "position": completed ? 100.0 : 10.0, "duration": 100.0, "completed": completed, "updatedAt": at]
            if let reset { record["resetAt"] = reset }
            return record
        }
        func adopt(_ records: [[String: Any]], removed: [String: Double] = [:]) { marks.adoptEpisodes(["records": records, "removed": removed]) }
        adopt([remote(three.id, false, syncNow + 200)])
        precondition(marks.progress(for: three.id).map { $0.completed && $0.position == 10 } == true, "Newer part-watched progress from another Apple TV keeps the watched mark")
        precondition(marks.progress(for: three.id)!.updatedAt.timeIntervalSinceReferenceDate > syncNow + 200, "The kept mark is newer, so it reaches the server and the other Apple TV")
        let settled = marks.progress(for: three.id)!
        adopt([remote(three.id, true, settled.updatedAt.timeIntervalSinceReferenceDate)])
        precondition(marks.progress(for: three.id)!.updatedAt == settled.updatedAt, "An echoed record doesn't keep changing")
        adopt([remote("b0000098", false, syncNow + 20)]); adopt([remote("b0000098", true, syncNow + 10)])
        precondition(marks.progress(for: "b0000098").map { $0.completed && $0.position == 10 } == true, "An older completion arriving late marks the episode watched")
        adopt([], removed: [three.id: syncNow + 300])
        precondition(marks.progress(for: three.id) == nil, "Mark unwatched on another Apple TV clears the mark")
        adopt([remote("b0000097", true, syncNow + 10)]); adopt([remote("b0000097", false, syncNow + 40, reset: syncNow + 30)])
        precondition(marks.progress(for: "b0000097")?.completed == false, "Marked unwatched then part-watched elsewhere clears an earlier completion")
        adopt([remote("b0000096", true, syncNow + 10)]); adopt([remote("b0000096", false, syncNow + 40)], removed: ["b0000096": syncNow + 30])
        precondition(marks.progress(for: "b0000096")?.completed == false, "A removal between a completion and newer progress clears the completion")
        adopt([remote("b0000097", true, syncNow + 50, reset: syncNow + 30)])
        precondition(marks.progress(for: "b0000097")?.completed == true, "Finishing it again after Mark unwatched counts")
        marks.setWatched(nextSeries.id, true); marks.setWatched(nextSeries.id, false)
        marks.update(episode: nextSeries, show: show, next: nil, position: 60, duration: 3600, now: Date().addingTimeInterval(1))
        precondition(marks.progress(for: nextSeries.id)?.resetAt != nil, "Playing again after Mark unwatched remembers it for the other Apple TVs")
        adopt([remote(nextSeries.id, true, syncNow - 500)])
        precondition(marks.progress(for: nextSeries.id)?.completed == false, "A completion from before Mark unwatched doesn't return")
        // Progress saved before resetAt existed still loads.
        let legacy = try! JSONDecoder().decode(EpisodeProgress.self, from: Data(#"{"position":1,"duration":2,"completed":true,"updatedAt":0}"#.utf8))
        precondition(legacy.completed && legacy.resetAt == nil, "Earlier saved progress decodes")
        // Removing a profile leaves none of its data, and nobody else's is touched.
        for id in ["gone", "kept"] { for key in ["continueWatching-v1-", "continueWatching-removed-v1-", "savedShows-v3-", "savedShows-meta-v1-", "savedEpisodes-v1-", "favouriteChannels-v1-", "episodeProgress-v1-", "episodeProgress-removed-v1-"] { episodeDefaults.set(Data([1]), forKey: key + id) } }
        ProfileStore.removeLocalData(for: "gone", in: episodeDefaults)
        let left = episodeDefaults.dictionaryRepresentation().keys
        precondition(!left.contains { $0.hasSuffix("-gone") } && left.filter { $0.hasSuffix("-kept") }.count == 8, "Removing a profile clears only its own stores")
        marks.setWatched(three.id, true)
        let reloaded = WatchHistory(defaults: episodeDefaults)
        precondition(reloaded.progress(for: three.id)?.completed == true && reloaded.progress(for: one.id) == nil, "Episode marks are kept")
        print("PASS: latest season/year selection, first-to-last ordering, chronological succession, 15-second deadline, history persistence and recovery, per-episode watched marks and their sync")
    }
}
