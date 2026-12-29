import Foundation

/// Guide rows are real ones from the week of 28 December 2026.
@main struct NextEpisodeTests {
    static func check(_ condition: @autoclosure () -> Bool, _ message: String) { guard condition() else { fatalError(message) } }
    static func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
    static let now = date("2026-12-28T12:00:00Z")
    static func show(_ id: String, _ title: String, _ episodes: [(series: String, subtitle: String, number: Int?, first: String?)] = []) -> CatalogueShow {
        CatalogueShow(id: id, title: title, summary: "", image: nil, letter: "a", channel: "", categories: [], expectedEpisodes: episodes.count, singleEpisode: false, episodes: episodes.enumerated().map { index, e in
            var p = Programme(id: "\(id)-\(index)", title: title, summary: "", image: nil, version: "", guidance: nil)
            p.firstBroadcastDateTime = e.first
            return CatalogueEpisode(programme: p, subtitle: e.subtitle, duration: "", sliceID: e.series, seriesTitle: e.series, parentPosition: e.number)
        })
    }
    static func event(_ provider: ContentProvider, _ title: String, _ detail: String?, _ start: String, online: String? = nil, new: Bool = false) -> GuideEvent {
        GuideEvent(provider: provider, title: AirDateMatcher.key(title), detail: detail, start: date(start), online: online.map(date), isNew: new)
    }
    static func maze(_ next: (String, String, String)?, previous: (Int, Int, String, String)? = nil, home: Bool = true) -> TVMazeUpcoming {
        TVMazeUpcoming(home: home, previous: previous.map { TVMazeEpisode(season: $0.0, number: $0.1, name: nil, airdate: $0.2, airtime: "20:00", airstamp: $0.3) },
                       next: next.map { TVMazeEpisode(season: 1, number: 1, name: nil, airdate: $0.0, airtime: $0.1, airstamp: $0.2) }, checked: now)
    }
    static func main() async throws {
        // Wording, in the Apple TV's own zone
        let singapore = TimeZone(identifier: "Asia/Singapore")!, newYork = TimeZone(identifier: "America/New_York")!, london = TimeZone(identifier: "Europe/London")!
        let friday = NextEpisode.at(date("2027-01-01T21:05:00Z"))
        check(friday.text(zone: singapore) == "Next episode Sat 2 January, 5:05 am (GMT+8)", "Friday evening in the UK is Saturday morning in Singapore: " + friday.text(zone: singapore))
        check(friday.text(zone: london) == "Next episode Fri 1 January, 9:05 pm (GMT)", "UK viewers see UK time: " + friday.text(zone: london))
        let july = NextEpisode.at(date("2027-07-02T20:00:00Z"))
        check(july.text(zone: newYork) == "Next episode Fri 2 July, 4:00 pm (EDT)" && july.text(zone: london) == "Next episode Fri 2 July, 9:00 pm (BST)", "The zone is the one in force that day: " + july.text(zone: newYork) + july.text(zone: london))
        check(friday.text(zone: newYork).hasSuffix("4:05 pm (EST)"), "American zones have their names")
        check(NextEpisode.name(singapore, now) == "GMT+8", "Zones without a short name show the difference from UK winter time")
        check(NextEpisode.on(date("2027-01-01T00:00:00Z")).text(zone: singapore) == "Next episode Fri 1 January (UK date)", "Without a time the UK day is given, and says so")

        // Reading the guide's descriptions
        check(NextEpisode.slot("Series 28 Episode 17") == .init(series: 28, number: 17) && NextEpisode.slot("Series 11 : 2. Sweets") == .init(series: 11, number: 2), "Both ways of numbering")
        check(NextEpisode.slot("Series 28") == nil && NextEpisode.slot("Series 5: 24 Hours to Go") == nil, "Other numbers aren't episode numbers")
        let soapDay = date("2026-12-28T20:30:00Z")
        check(NextEpisode.isNamedAfterItsDay("Series 67: 251. Monday 28 Dec", soapDay) && NextEpisode.isNamedAfterItsDay("30/12/2026", date("2026-12-30T19:30:00Z")), "Daily programmes carry their day")
        check(!NextEpisode.isNamedAfterItsDay("20268856. Tue 28 Dec 2025", soapDay) && !NextEpisode.isNamedAfterItsDay("8 Dec", soapDay), "Another year or day is a repeat")

        // New or repeat
        let traitors = show("b1", "The Traitors", [("Series 4", "Series 4: Episode 12", nil, "2026-01-23T21:00:00Z")])
        let traitorsGuide = [event(.bbc, "The Traitors", "Series 5: Episode 2", "2027-01-02T20:00:00Z"), event(.bbc, "The Traitors", "Series 5: Episode 1", "2027-01-01T20:00:00Z", online: "2027-01-01T21:07:00Z"),
                             event(.bbc, "The Traitors", nil, "2026-12-29T02:25:00Z"), event(.bbc, "The Traitors", "Series 4: Episode 12", "2026-12-29T20:00:00Z")]
        check(NextEpisode.find(traitors, guide: traitorsGuide, now: now) == .at(date("2027-01-01T20:00:00Z")), "A new series is found among repeats and undescribed showings")
        let soap = show("b2", "EastEnders", [("Episodes", "26/12/2026", nil, "2026-12-26T19:30:00Z")])
        check(NextEpisode.find(soap, guide: [event(.bbc, "EastEnders", "30/12/2026", "2026-12-30T19:30:00Z", online: "2026-12-30T06:00:00Z")], now: now) == .at(date("2026-12-30T06:00:00Z")), "The earlier online release counts")
        let corrie = show("itv:1", "Coronation Street", [("Series 67", "Episode 251 · Monday 28 Dec", 251, nil)])
        let corrieGuide = [event(.itv, "Coronation Street", "Series 67: 251. Monday 28 Dec", "2026-12-28T20:30:00Z"), event(.itv, "Coronation Street", "Series 68: Episode 12018", "2027-01-01T20:30:00Z"),
                           event(.itv, "Coronation Street", "Series 67: 252. Tuesday 29 Dec", "2026-12-29T20:00:00Z")]
        check(NextEpisode.find(corrie, guide: corrieGuide, now: now) == .at(date("2026-12-29T20:00:00Z")), "Tonight's episode is already online, so tomorrow's is next")
        check(NextEpisode.find(corrie, guide: corrieGuide, upcoming: maze(("2026-12-29", "07:00", "2026-12-29T07:00:00+00:00")), now: now) == .at(date("2026-12-29T07:00:00Z")), "TVmaze knows the ITVX release")
        let quiet = show("itv:2", "Coronation Street")
        check(NextEpisode.find(quiet, guide: [corrieGuide[0]], upcoming: maze(nil, previous: (2026, 251, "2026-12-28", "2026-12-28T07:00:00+00:00")), now: now) == nil, "Released this morning, so tonight is not next")
        let miranda = show("u:1", "Miranda", [("Series 1", "Episode 6", 6, nil)])
        check(NextEpisode.find(miranda, guide: [event(.u, "Miranda", "Series 2: Episode 5", "2026-12-29T23:40:00Z")], now: now) == nil, "An old series shown out of order is a repeat")
        let finished = [event(.u, "Miranda", "Series 2: Episode 1", "2026-12-29T23:40:00Z")]
        check(NextEpisode.find(miranda, guide: finished, ended: true, now: now) == nil, "A finished programme has no next episode")
        check(NextEpisode.find(miranda, guide: [event(.u, "Miranda", nil, "2026-12-29T23:40:00Z", new: true)], ended: true, now: now) != nil, "Unless the guide itself calls it new")
        check(NextEpisode.find(show("c5:1", "The Traitors", [("Series 4", "Episode 12", 12, nil)]), guide: traitorsGuide, now: now) == nil, "Another broadcaster's programme of the same name is ignored")

        // Channel 4's own date, and TVmaze's
        var gogglebox = show("c4:1", "Gogglebox", [("Series 28", "Series 28 Episode 16", 16, "2026-12-25T21:00:00Z")])
        let goggleGuide = [event(.channel4, "Gogglebox", "Series 28 Episode 17", "2027-01-01T21:05:00Z"), event(.channel4, "Gogglebox", "Series 28 Episode 16", "2027-01-01T01:00:00Z")]
        check(NextEpisode.find(gogglebox, guide: goggleGuide, now: now) == friday, "Channel 4's numbering matches the guide's")
        gogglebox.nextEpisodeLabel = "Watch new episode from Fri 1 Jan"
        check(NextEpisode.find(gogglebox, guide: goggleGuide, now: now) == friday, "The guide adds the time to Channel 4's date")
        check(NextEpisode.find(gogglebox, guide: [], now: now) == .on(date("2027-01-01T00:00:00Z")), "Channel 4's date stands alone")
        check(NextEpisode.day("Watch new episode from Fri 11 Dec", now: now) == nil, "An old label is ignored")
        let witness = show("b3", "Silent Witness", [("Series 28", "Series 28: Episode 10", nil, "2025-02-04T21:00:00Z")])
        let monday = event(.bbc, "Silent Witness", nil, "2027-01-04T21:00:00Z")
        check(NextEpisode.find(witness, guide: [monday], now: now) == nil, "A showing nobody describes can't be told from a repeat")
        check(NextEpisode.find(witness, guide: [monday], upcoming: maze(("2027-01-04", "", "2027-01-04T12:00:00+00:00")), now: now) == .at(date("2027-01-04T21:00:00Z")), "TVmaze's date with the guide's time")
        check(NextEpisode.find(witness, guide: [], upcoming: maze(("2027-01-04", "21:00", "2027-01-04T21:00:00+00:00"), home: false), now: now) == nil, "Another channel's date isn't this channel's")

        // The download and the saved copy
        final class Fixture: @unchecked Sendable { var urls = [URL](), time = NextEpisodeTests.now, online = true }
        let fixture = Fixture(), file = FileManager.default.temporaryDirectory.appendingPathComponent("telly-guide-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let page = Data(#"{"data":{"programs":[{"title":"BBC ONE Lon","events":[{"main_title":"New: The Traitors","secondary_title":null,"start_time":"2027-01-01T20:00:00+0000","on_demand":{"start_of_availability":"2027-01-01T21:07:00+0000"}}]},{"title":"Channel 4+1","events":[{"main_title":"Gogglebox","start_time":"2027-01-01T22:05:00+0000"}]},{"title":"QVC","events":[]}]}}"#.utf8)
        func guide() -> TVGuide {
            TVGuide(file: file, now: { fixture.time }) { url in
                guard fixture.online else { throw URLError(.notConnectedToInternet) }
                fixture.urls.append(url)
                return fixture.urls.count % 2 == 1 ? page : Data()
            }
        }
        let first = await guide().events()
        check(first == [event(.bbc, "Traitors", nil, "2027-01-01T20:00:00Z", online: "2027-01-01T21:07:00Z", new: true)], "Only the broadcasters' own channels are kept")
        check(fixture.urls.count == 2 && fixture.urls[1].query == "nid=64257&start=1798502400", "Each day starts at midnight, until the guide runs out")
        fixture.time += 3600
        let again = await guide().events()
        fixture.time += 86400; fixture.online = false
        let offline = await guide().events()
        check(again == first && offline == first && fixture.urls.count == 2, "The saved guide is used for half a day, and whenever a refresh fails")
        print("PASS: next episode wording and zones, new or repeat, Channel 4 and TVmaze dates, and the saved guide")
    }
}
