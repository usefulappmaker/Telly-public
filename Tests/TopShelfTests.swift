import Foundation

@main struct TopShelfTests {
    @MainActor static func main() {
        func check(_ ok: Bool, _ message: String) { precondition(ok, message) }
        let art = URL(string: "https://ichef.bbci.co.uk/images/ic/640x360/p02rr4mn.jpg")!
        func show(_ id: String, categories: [String] = []) -> CatalogueShow {
            CatalogueShow(id: id, title: "Show " + id, summary: "About it", image: art, letter: "s", channel: "", categories: categories, expectedEpisodes: 4, singleEpisode: false, episodes: [])
        }
        func episode(_ id: String, _ subtitle: String) -> CatalogueEpisode {
            let programme = Programme(id: id, title: "Episode", summary: "What happens", image: art, version: "", guidance: nil)
            return CatalogueEpisode(programme: programme, subtitle: subtitle, duration: "1 hour", sliceID: "s", seriesTitle: "Series 1")
        }
        func record(_ id: String, completed: Bool = false, next: CatalogueEpisode? = nil) -> WatchRecord {
            WatchRecord(id: id, episode: episode("e1", "Series 1: Episode 1"), show: show(id, categories: ["drama-and-soaps"]), nextEpisode: next, position: 2400, duration: 3600, completed: completed, updatedAt: Date())
        }
        let watching = TopShelfFeed.entries(records: [record("b1"), record("b2", completed: true, next: episode("e2", "Series 1: Episode 2")), record("b3", completed: true)])
        check(watching.map(\.id) == ["b1", "b2"], "A finished programme with nothing next is left out")
        check(watching.allSatisfy { $0.row == "Continue Watching" } && watching[0].progress == 2400.0 / 3600 && watching[1].progress == nil, "Only part-watched episodes have a progress bar")
        check(watching[0].image.absoluteString.contains("/640x960/"), "A wide picture is cut to a poster")
        check(watching[0].link?.absoluteString == "telly://resume/b1", "Continue Watching resumes")

        let saved = TopShelfFeed.entries(saved: [show("b1"), show("itv:1a2")])
        let features = ["bbc9", "itv:9", "c4:nine"].map { HomeFeature(show: show($0), headline: "", synopsis: "Synopsis", image: nil) }
        let featured = TopShelfFeed.entries(featured: features, hidden: ["itv"])
        check(featured.map(\.id) == ["bbc9", "c4:nine"], "A hidden network isn't featured")
        check(featured[0].link?.absoluteString == "telly://show/bbc9", "Other programmes open their page")
        check(ShelfEntry.share([watching, saved, featured]).map(\.id) == ["b1", "b2", "itv:1a2", "bbc9", "c4:nine"], "Rows keep their order and nothing repeats")
        let many = (0..<20).map { show("many\($0)") }
        let mixed = ShelfEntry.share([TopShelfFeed.entries(saved: many), featured], limit: 6)
        check(mixed.count == 6 && mixed.suffix(2).map(\.id) == ["bbc9", "c4:nine"], "A long row doesn't crowd out the others")

        let all = TopShelfFeed.entries(featured: features, hidden: [])
        var choices = ShelfChoices()
        func shelf(hidden: Set<String> = []) -> [String] { choices.cards(watching: watching, saved: saved, featured: all, hidden: hidden).map(\.id) }
        check(shelf() == ["b1", "b2", "itv:1a2", "bbc9", "itv:9", "c4:nine"], "Untouched settings show every part and broadcaster")
        choices.move(.featured, by: -1); choices.move(.featured, by: -1); choices.move(.featured, by: -1)
        choices.set(.saved, on: false)
        check(choices.order == [.featured, .watching, .saved] && shelf() == ["bbc9", "itv:9", "c4:nine", "b1", "b2"], "Parts follow the chosen order and switches")
        choices.set(.watching, on: false); choices.set(.featured, on: false)
        check(!choices.isOn(.watching) && choices.isOn(.featured) && !choices.canTurnOff(.featured), "The last part stays on")
        choices.set(.itv, on: false, hidden: [])
        check(shelf() == ["bbc9", "c4:nine"], "Featured keeps to the chosen broadcasters")
        for channel in ShelfChoices.broadcasters { choices.set(channel, on: false, hidden: ["bbc"]) }
        check(choices.channels(hidden: ["bbc"]) == [.u] && !choices.excluded.contains("bbc"), "One broadcaster stays on, and a hidden one keeps its choice")
        check(choices.channels(hidden: ["bbc", "u"]) == [.itv, .channel4, .channel5], "Hiding everything chosen falls back to what is left")
        choices = ShelfChoices(); choices.limit = 5
        check(shelf().count == 5, "No more than asked for")
        let suite = "TellyShelfTests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        choices.move(.saved, by: 1); choices.save(defaults)
        check(ShelfChoices.load(defaults) == choices, "The choices are kept")

        let itvArt = URL(string: "https://ovp.itv.com/v2/images/programme/x/itv_hub/a/16x9?treatment=title&w=640&h=360&q=80")!
        check(ArtworkSize.screen(itvArt).absoluteString.hasSuffix("?treatment=&w=1920&h=1080&q=80"), "ITV's full-screen artwork has no title drawn on it")
        check(ArtworkSize.card(itvArt).absoluteString.hasSuffix("?treatment=title&w=960&h=540&q=80"), "ITV's card keeps its title")
        let five = URL(string: "https://api-images.channel5.com/a/640x360.jpg")!
        check(ArtworkSize.card(five) == five && ArtworkSize.screen(five).lastPathComponent == "1920x1080.jpg", "Channel 5's cards use the size it already has")
        let other = URL(string: "https://example.com/640x360.jpg")!
        check(ArtworkSize.screen(other) == other && ArtworkSize.card(other) == other, "Unknown artwork is left alone")

        func poster(_ image: String?, plain: String? = nil, portrait: String? = nil) -> String? {
            var programme = show("p")
            programme.image = image.flatMap { URL(string: $0) }; programme.portraitImage = portrait.flatMap { URL(string: $0) }
            return ShelfPoster.picture(for: programme, plain: plain.flatMap { URL(string: $0) })?.absoluteString
        }
        let bbc = "https://ichef.bbci.co.uk/images/ic/640x360/"
        check(poster(bbc + "titled.jpg", plain: bbc + "still.jpg", portrait: "https://example.org/poster.jpg") == "https://example.org/poster.jpg", "The broadcaster's poster comes first")
        check(poster(bbc + "titled.jpg", plain: bbc + "still.jpg") == "https://ichef.bbci.co.uk/images/ic/640x960/still.jpg", "A BBC still is cut, not the picture with the title across it")
        let tile = "https://ovp.itv.com/v2/images/programme/x/itv_hub/"
        let itv = poster(tile + "04_DesktopCTV_RailTileLandscape/16x9?treatment=&w=640&h=360&q=80", plain: "https://example.org/still.jpg")
        check(itv == tile + "07_RailTilePortrait/2x3?q=80&treatment=title&w=600&h=900", "ITV's own poster, with its title")
        let channel5 = "https://api-images.channel5.com/otis/images/show/1/"
        check(poster(channel5 + "640x360.jpg") == channel5 + "400x600.jpg", "Channel 5 cuts a poster")
        check(poster("https://ic.c4assets.com/a.jpg?resize=640:360") == "https://ic.c4assets.com/a.jpg?resize=1920:1080", "Channel 4 would squeeze a new shape, so it stays wide")
        let u = "https://uktv-res.cloudinary.com/image/private/t_web_30_showcard_horizontal_l_2x_jpg/a.jpg"
        check(poster(u) == u && poster(nil, plain: "https://example.org/still.jpg") == "https://example.org/still.jpg", "Any picture is better than leaving the programme off")
        check(poster(nil) == nil, "No picture, no card")
        let tall: [String: Any] = ["portrait": "https://ichef.bbci.co.uk/images/ic/{recipe}/tall.jpg"]
        let child: [String: Any] = ["id": "p0000001", "title": "Listed", "images": tall]
        let listing: [String: Any] = ["id": "b0000001", "title": "Listed", "initial_children": [child]]
        let listed = try! CatalogueAPI.show(listing)
        check(listed.portraitImage?.absoluteString == "https://ichef.bbci.co.uk/images/ic/640x960/tall.jpg", "A BBC listing takes its episode's poster")

        func card(_ id: String, _ image: String?, plain: String? = nil, portrait: String? = nil) -> ShelfPoster.Card {
            var programme = show(id)
            programme.image = image.flatMap { URL(string: $0) }; programme.portraitImage = portrait.flatMap { URL(string: $0) }
            return .init(id: id, show: programme, plain: plain.flatMap { URL(string: $0) })
        }
        check(ShelfPoster.proper(card("b1", bbc + "titled.jpg", plain: bbc + "still.jpg")) == nil, "A saved BBC programme without a poster has to be looked up, not cut")
        check(ShelfPoster.others(card("b1", bbc + "titled.jpg", plain: bbc + "still.jpg")).first?.absoluteString == "https://ichef.bbci.co.uk/images/ic/1920x1080/still.jpg", "If there is none, the picture without a title is cut")
        check(ShelfPoster.proper(card("itv:1a2", tile + "04_DesktopCTV_RailTileLandscape/16x9?treatment=&w=640&h=360&q=80"))?.absoluteString == itv, "ITV's poster needs no lookup")
        check(ShelfPoster.proper(card("c5:12", nil))?.absoluteString == "https://api-images.channel5.com/otis/images/show/12/400x600.jpg", "Nor does Channel 5's")
        check(ShelfPoster.proper(card("c4:x", nil, portrait: "https://ic.c4assets.com/square.jpg")) == nil, "Channel 4's square picture is not a poster")
        check(ShelfPoster.others(card("c4:x", nil, portrait: "https://ic.c4assets.com/square.jpg")).count == 1, "But it is better than nothing")

        for link in [ShelfLink.show("c4:the-great-british-bake-off"), .resume("itv:10a8290")] { check(link.url.flatMap { ShelfLink($0) } == link, "Links survive the trip") }
        for bad in ["telly://live/bbc_three", "telly://show/a/b", "telly://show/", "telly://show/b1?x=1", "https://show/b1"] { check(ShelfLink(URL(string: bad)!) == nil, "Rejects " + bad) }
        check(ShelfLink.show("no spaces").url == nil, "An odd programme id has no link")

        func profile(_ groups: [String]) -> Data {
            let plist = try! PropertyListSerialization.data(fromPropertyList: ["Entitlements": ["com.apple.security.application-groups": groups]], format: .xml, options: 0)
            return Data([0x30, 0x82, 0x00]) + plist + Data([0xff, 0x00])
        }
        let name = "group.com.example.Telly", renamed = name + ".TEAM123456"
        // Each process can open only the groups in its own profile.
        func group(app: [String], shelf: [String], in own: [String]) -> String {
            TellyShared.chooseGroup(preferred: name, app: profile(app), shelf: profile(shelf), opens: { own.contains($0) })
        }
        check(group(app: [renamed], shelf: [renamed], in: [renamed]) == renamed, "A renamed group is found in the profile")
        check(group(app: [name, renamed], shelf: [name, renamed], in: [name, renamed]) == name, "The built name comes first")
        let appList = ["group.aaa", renamed, "group.zzz"], shelfList = ["group.zzz", renamed]
        check(group(app: appList, shelf: shelfList, in: appList) == renamed && group(app: appList, shelf: shelfList, in: shelfList) == renamed, "App and extension choose alike")
        let onlyShared = ["group.zzz"]
        check(group(app: appList, shelf: onlyShared, in: appList) == "group.zzz" && group(app: appList, shelf: onlyShared, in: onlyShared) == "group.zzz", "A group both may open wins")
        check(TellyShared.chooseGroup(preferred: name, app: Data("<?xml junk </plist>".utf8), shelf: Data("junk".utf8), opens: { _ in false }) == name, "Unreadable profiles fall back")
        check(TellyShared.chooseGroup(preferred: name, app: nil, shelf: nil, opens: { _ in false }) == name, "No profile falls back")
        print("PASS: Top Shelf programmes")
    }
}
