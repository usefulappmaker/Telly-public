// SPDX-License-Identifier: GPL-3.0-or-later
// How the rows share the space is adapted from NuvioTVOS (GPL-3.0), December 2026; see NOTICE.md.
import Foundation

/// One programme card on the Apple TV home screen. The app writes these when it is left, and the Top Shelf extension,
/// which can't see the app's own data, reads them.
struct ShelfEntry: Codable, Equatable {
    let id: String
    let title: String
    /// The heading it goes under: "Continue Watching", "Saved" or "Featured".
    let row: String
    let image: URL
    /// The finished poster's file name in `TellyShared.posterFolder`. Until there is one, `image` stands in.
    var poster: String? = nil
    /// How much of the episode has been watched, 0 to 1.
    var progress: Double? = nil
    /// Carries on with the programme. Otherwise the card opens the programme's page.
    var resumes = false
    var link: URL? { (resumes ? ShelfLink.resume(id) : .show(id)).url }

    /// Every row gets its turn, so a long Continue Watching can't crowd out the others; a programme on two rows
    /// appears once, on the earlier one. The entries stay grouped by row.
    static func share(_ rows: [[ShelfEntry]], limit: Int = 15) -> [ShelfEntry] {
        var seen = Set<String>()
        let rows = rows.map { $0.filter { seen.insert($0.id).inserted } }
        var taken = rows.map { _ in 0 }, left = limit
        while left > 0, rows.indices.contains(where: { taken[$0] < rows[$0].count }) {
            for index in rows.indices where left > 0 && taken[index] < rows[index].count { taken[index] += 1; left -= 1 }
        }
        return rows.indices.flatMap { Array(rows[$0].prefix(taken[$0])) }
    }
}

/// telly://show/<programme> opens a programme's page; telly://resume/<programme> carries on watching it.
enum ShelfLink: Equatable {
    case show(String), resume(String)
    private static func valid(_ id: String) -> Bool { id.range(of: "^[A-Za-z0-9:_-]{2,160}$", options: .regularExpression) != nil }
    var url: URL? {
        switch self {
        case .show(let id): return Self.valid(id) ? URL(string: "telly://show/\(id)") : nil
        case .resume(let id): return Self.valid(id) ? URL(string: "telly://resume/\(id)") : nil
        }
    }
    init?(_ url: URL) {
        let path = url.pathComponents.filter { $0 != "/" }
        guard url.scheme?.lowercased() == "telly", url.user == nil, url.port == nil, url.query == nil, url.fragment == nil,
              path.count == 1, Self.valid(path[0]) else { return nil }
        switch url.host {
        case "show": self = .show(path[0])
        case "resume": self = .resume(path[0])
        default: return nil
        }
    }
}

/// A poster made for the home screen, and where its picture came from.
struct ShelfPosterFile: Codable {
    let file: String
    let source: URL
    /// Artwork made as a poster, not a cut of a wide picture. Those are looked for again sooner.
    let proper: Bool
    let checked: Date
}

extension TellyShared {
    /// Written by the app, read by the extension. Apple TV lets an App Group keep files only under Caches.
    static let posterFolder: URL? = groupID.flatMap { $0.contains("$(") ? nil : FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }?
        .appendingPathComponent("Library/Caches/ShelfPosters", isDirectory: true)
    static func poster(_ file: String?) -> URL? {
        guard let file, let url = posterFolder?.appendingPathComponent(file), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }
    private static let postersKey = "shelfPosters-v1"
    /// The finished posters, by programme.
    static var shelfPosters: [String: ShelfPosterFile] {
        get { defaults?.data(forKey: postersKey).flatMap { try? JSONDecoder().decode([String: ShelfPosterFile].self, from: $0) } ?? [:] }
        set { defaults?.set(try? JSONEncoder().encode(newValue), forKey: postersKey) }
    }
    // v3: the pictures are posters. Cards saved with wide pictures are not shown in the new shape.
    private static let entriesKey = "shelfEntries-v3", programmesKey = "shelfProgrammes-v1"
    static var shelfEntries: [ShelfEntry] {
        get { defaults?.data(forKey: entriesKey).flatMap { try? JSONDecoder().decode([ShelfEntry].self, from: $0) } ?? [] }
        set { defaults?.set(try? JSONEncoder().encode(newValue), forKey: entriesKey) }
    }
    /// Settings › Apple TV Home Screen: programmes, or live channels.
    static var shelfProgrammes: Bool {
        get { defaults?.object(forKey: programmesKey) as? Bool ?? true }
        set { defaults?.set(newValue, forKey: programmesKey) }
    }
}
