//
//  ApplePodcastsSource.swift
//  Q2-Sync › Core › Library
//
//  PURPOSE
//  Reads the episodes the Podcasts app has downloaded, read-only, as
//  `PodcastShow`s (issue #20).
//
//  WHERE THE PODCASTS APP KEEPS THEM
//  ~/Library/Group Containers/243LU875E5.groups.com.apple.podcasts/
//    • Library/Cache/<UUID>.mp3: each downloaded episode. The file's name
//      is the episode's `ZMTEPISODE.ZUUID`.
//    • Documents/MTLibrary.sqlite: a Core Data store (WAL) describing every
//      episode the app knows, downloaded or not. From `ZMTEPISODE`: ZUUID,
//      ZTITLE, ZPUBDATE (seconds since 2001-01-01), ZPLAYSTATE (0 played,
//      1 in progress, 2 unplayed), ZDRMKEYURI (protected episodes), and
//      ZPODCAST → `ZMTPODCAST.Z_PK` (ZUUID, ZTITLE, ZAUTHOR, ZARTWORKTEMPLATEURL).
//    • Library/Cache/Assets/Artwork/[Show-]<md5>-<W>x<H>-bb[-blurred].heic:
//      the app's image cache. `<md5>` is the MD5 of the show's
//      ZARTWORKTEMPLATEURL (`.../{w}x{h}bb.{f}`; not ZIMAGEURL), so a show's
//      artwork is found without downloading it (#81). Seen on macOS 27.2:
//      every downloaded show had a 600x600 copy.
//  The database has no episode length (no ZDURATION on macOS 27.2), so
//  the Length column (#110) reads it from each downloaded file.
//  Seen on macOS 27.2 with 8 shows and 6 downloads. `ZPLAYCOUNT` and
//  `ZHASBEENPLAYED` didn't change when episodes were played, so they're
//  not used.
//
//  SAFETY
//  Reading only. The database is opened `?mode=ro`; Q2 Sync never writes
//  to it (it syncs with iCloud, and there's no supported way to change
//  it). The sandbox reaches the folder only through a read-only bookmark
//  the user granted. A cache file that's a link, or whose real path isn't
//  inside the folder, is never read or copied. A cache file with no
//  database row is left out.
//
//  HOW IT FITS
//  The Podcasts tab and the sync planner ask a `PodcastSource` for shows.
//  Tests use `FixturePodcastSource`, or a database they build themselves,
//  never the real Podcasts app.
//

import CryptoKit
import AVFoundation
import Foundation
import SQLite3

/// Something that can list downloaded podcast episodes. Reading only.
protocol PodcastSource: Sendable {

    /// Reads the shows with downloaded episodes, sorted by title, episodes
    /// newest first. An empty list means nothing is downloaded.
    ///
    /// - Throws: `PodcastError` if the folder or database can't be read.
    /// - Side effects: None. Reading only.
    func loadPodcasts() async throws -> [PodcastShow]

    /// The "looks healthy" check (see `PodcastHealthCheck`).
    func health() -> LibraryHealth
}

extension PodcastSource {

    /// Fixtures have no folder to check.
    func health() -> LibraryHealth { .healthy }
}

/// Problems reading the Podcasts app.
enum PodcastError: LocalizedError, Equatable {

    /// The database is missing (Podcasts never used on this Mac).
    case noDatabase

    /// The database couldn't be opened or read.
    case databaseUnreadable(underlying: String)

    /// The downloads folder couldn't be listed.
    case downloadsUnreadable(underlying: String)

    var errorDescription: String? {
        switch self {
        case .noDatabase:
            return "The Podcasts app has no library on this Mac."
        case .databaseUnreadable(let underlying):
            return "Q2 Sync couldn't read the Podcasts app's library. (\(underlying))"
        case .downloadsUnreadable(let underlying):
            return "Q2 Sync couldn't list the Podcasts app's downloads. (\(underlying))"
        }
    }
}

/// The real Podcasts app.
struct ApplePodcastsSource: PodcastSource {

    /// The Podcasts app's group container (the folder the user allows).
    static var defaultFolder: URL {
        PathGuard.realHomeDirectory.appending(
            path: "Library/Group Containers/243LU875E5.groups.com.apple.podcasts",
            directoryHint: .isDirectory)
    }

    /// The database, inside that folder.
    static let databasePath = "Documents/MTLibrary.sqlite"

    /// The downloads, inside that folder.
    static let downloadsPath = "Library/Cache"

    /// The Podcasts folder, already accessible (security scope started).
    let folder: URL

    init(folder: URL = ApplePodcastsSource.defaultFolder) {
        self.folder = folder
    }

    func loadPodcasts() async throws -> [PodcastShow] {
        let files = try PodcastDownloads.list(in: folder.appending(path: Self.downloadsPath, directoryHint: .isDirectory),
                                              folder: folder)
        guard !files.isEmpty else { return [] }
        let rows = try PodcastDatabase.rows(at: folder.appending(path: Self.databasePath),
                                            episodeIDs: Set(files.map(\.id)))
        let artwork = PodcastArtworkCache.index(
            in: folder.appending(path: PodcastArtworkCache.path, directoryHint: .isDirectory), folder: folder)
        let rowIDs = Set(rows.map(\.episodeID))
        let durations = await PodcastDurations.read(files.filter { rowIDs.contains($0.id) })
        return PodcastLibrary.shows(files: files, rows: rows, artwork: artwork, durations: durations)
    }

    func health() -> LibraryHealth {
        PodcastHealthCheck.evaluate(folder: folder)
    }
}

// MARK: - Downloads folder

/// One file in the Podcasts app's downloads folder.
struct PodcastDownload: Hashable, Sendable {
    /// The file name without its extension: the episode's UUID.
    let id: String
    let url: URL
    let size: UInt64
    let kind: PodcastEpisodeKind
}

/// Lists the downloads folder.
enum PodcastDownloads {

    /// The audio and video files directly in `downloads`. Hidden files,
    /// links, folders, other file types and anything whose real path is
    /// outside `folder` are left out.
    ///
    /// - Throws: `PodcastError.downloadsUnreadable` if it can't be listed.
    ///   A missing folder means nothing is downloaded (empty list).
    static func list(in downloads: URL, folder: URL) throws -> [PodcastDownload] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: downloads.path) else { return [] }
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let items: [URL]
        do {
            items = try fm.contentsOfDirectory(at: downloads, includingPropertiesForKeys: keys,
                                               options: [.skipsHiddenFiles])
        } catch {
            throw PodcastError.downloadsUnreadable(underlying: error.localizedDescription)
        }
        let folderPath = PathGuard.realPath(folder.path) ?? folder.standardizedFileURL.path
        return items.compactMap { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isSymbolicLink != true, values?.isRegularFile == true,
                  let kind = PodcastEpisodeKind(fileExtension: url.pathExtension),
                  let real = PathGuard.realPath(url.path), PathGuard.isInside(real, folder: folderPath) else { return nil }
            let id = url.deletingPathExtension().lastPathComponent
            guard !id.isEmpty else { return nil }
            return PodcastDownload(id: id, url: url, size: UInt64(values?.fileSize ?? 0), kind: kind)
        }
    }
}

// MARK: - Episode lengths

/// Reads each episode's length from its downloaded file (#110): the
/// Podcasts database doesn't keep one.
enum PodcastDurations {

    /// How many files are read at once.
    static let concurrency = 8

    /// The length in seconds of each file, by episode ID. A file that
    /// can't be read, or has no length, is left out.
    ///
    /// - Side effects: Opens each file for reading only. Uses AVFoundation's
    ///   quick estimate (no full scan of the file).
    static func read(_ files: [PodcastDownload]) async -> [String: Double] {
        await withTaskGroup(of: (String, Double?).self) { group in
            var result: [String: Double] = [:]
            var pending = files[...]
            func addNext() {
                guard let file = pending.popFirst() else { return }
                group.addTask { (file.id, await seconds(of: file.url)) }
            }
            for _ in 0..<concurrency { addNext() }
            for await (id, seconds) in group {
                if let seconds { result[id] = seconds }
                addNext()
            }
            return result
        }
    }

    /// One file's length in seconds; `nil` if unreadable or unknown.
    static func seconds(of url: URL) async -> Double? {
        guard let duration = try? await AVURLAsset(url: url).load(.duration) else { return nil }
        let seconds = duration.seconds
        return seconds.isFinite && seconds > 0 ? seconds : nil
    }
}

// MARK: - Artwork cache

/// The Podcasts app's image cache, read-only: finds a show's artwork by
/// its artwork template URL (#81). Not a supported interface, so anything
/// unexpected just means no cover.
enum PodcastArtworkCache {

    /// The cache, inside the Podcasts folder.
    static let path = "Library/Cache/Assets/Artwork"

    /// The cache's key for an artwork template URL: its MD5, in lowercase hex.
    static func key(forTemplateURL url: String) -> String {
        Insecure.MD5.hash(data: Data(url.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// For each key, the largest sharp (not blurred) image's file name.
    /// Names look like `Show-<key>-600x600-bb.heic` or `<key>-1080x1080-bb.heic`.
    static func bestFiles(among names: [String]) -> [String: String] {
        let pattern = /^(?:Show-)?([0-9a-f]{32})-([0-9]+)x([0-9]+)-bb\.(?:heic|jpg|jpeg|png)$/
            .ignoresCase()
        var best: [String: (name: String, pixels: Int)] = [:]
        for name in names {
            guard let match = name.wholeMatch(of: pattern),
                  let width = Int(match.2), let height = Int(match.3) else { continue }
            let key = String(match.1).lowercased()
            let pixels = width * height
            if let current = best[key], current.pixels > pixels
                || (current.pixels == pixels && current.name < name) { continue }
            best[key] = (name, pixels)
        }
        return best.mapValues(\.name)
    }

    /// The cache's best file per key. Links, folders and anything whose
    /// real path is outside `folder` are left out. A missing or unreadable
    /// cache gives no artwork.
    static func index(in cache: URL, folder: URL) -> [String: URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: cache, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [:] }
        let folderPath = PathGuard.realPath(folder.path) ?? folder.standardizedFileURL.path
        var byName: [String: URL] = [:]
        for url in items {
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isSymbolicLink != true, values?.isRegularFile == true,
                  let real = PathGuard.realPath(url.path), PathGuard.isInside(real, folder: folderPath) else { continue }
            byName[url.lastPathComponent] = url
        }
        return bestFiles(among: Array(byName.keys)).compactMapValues { byName[$0] }
    }
}

// MARK: - Database

/// What the database says about one episode.
struct PodcastEpisodeRow: Hashable, Sendable {
    var episodeID: String
    var title: String?
    /// `ZPUBDATE`: seconds since 2001-01-01.
    var published: Double?
    var playState: Int?
    var drmKeyURI: String?
    var showID: String?
    var showTitle: String?
    var showAuthor: String?
    /// `ZMTPODCAST.ZARTWORKTEMPLATEURL`: the show artwork's web address with
    /// `{w}x{h}bb.{f}` placeholders. The image cache is keyed by its MD5.
    var showArtworkTemplate: String?
}

/// Reads `MTLibrary.sqlite`, read-only.
enum PodcastDatabase {

    /// Episode columns read, if the database has them. `ZUUID` and
    /// `ZPODCAST` are required; any other that's missing reads as `NULL`,
    /// so a later Podcasts version that drops one still works.
    private static let episodeColumns = ["ZTITLE", "ZPUBDATE", "ZPLAYSTATE", "ZDRMKEYURI"]
    private static let showColumns = ["ZUUID", "ZTITLE", "ZAUTHOR", "ZARTWORKTEMPLATEURL"]

    /// The rows for these episode UUIDs (others are never read).
    ///
    /// - Throws: `PodcastError.noDatabase` if the file is missing,
    ///   `.databaseUnreadable` if it can't be opened or queried.
    /// - Side effects: None. Opens the database read-only.
    static func rows(at url: URL, episodeIDs: Set<String>) throws -> [PodcastEpisodeRow] {
        guard FileManager.default.fileExists(atPath: url.path) else { throw PodcastError.noDatabase }
        guard !episodeIDs.isEmpty else { return [] }

        // `file:` URI with mode=ro: read-only even if the file is writable.
        var components = URLComponents()
        components.scheme = "file"
        components.path = url.path
        components.queryItems = [URLQueryItem(name: "mode", value: "ro")]
        guard let uri = components.string else { throw PodcastError.databaseUnreadable(underlying: "bad path") }

        var handle: OpaquePointer?
        let opened = sqlite3_open_v2(uri, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
        defer { sqlite3_close(handle) }
        guard opened == SQLITE_OK, let db = handle else {
            throw PodcastError.databaseUnreadable(underlying: handle.map { message($0) } ?? "can't open")
        }
        sqlite3_busy_timeout(db, 2000)

        let episodeHas = try columns(of: "ZMTEPISODE", in: db)
        let showHas = try columns(of: "ZMTPODCAST", in: db)
        guard episodeHas.contains("ZUUID"), episodeHas.contains("ZPODCAST"), showHas.contains("Z_PK") else {
            throw PodcastError.databaseUnreadable(underlying: "unexpected layout")
        }
        let select = ["e.ZUUID"]
            + episodeColumns.map { episodeHas.contains($0) ? "e.\($0)" : "NULL" }
            + showColumns.map { showHas.contains($0) ? "p.\($0)" : "NULL" }
        let ids = episodeIDs.sorted()
        let sql = "SELECT \(select.joined(separator: ", ")) FROM ZMTEPISODE e "
            + "LEFT JOIN ZMTPODCAST p ON p.Z_PK = e.ZPODCAST "
            + "WHERE e.ZUUID IN (\(Array(repeating: "?", count: ids.count).joined(separator: ",")))"

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw PodcastError.databaseUnreadable(underlying: message(db))
        }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, id) in ids.enumerated() {
            sqlite3_bind_text(statement, Int32(index + 1), id, -1, transient)
        }

        var rows: [PodcastEpisodeRow] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { throw PodcastError.databaseUnreadable(underlying: message(db)) }
            guard let id = text(statement, 0) else { continue }
            rows.append(PodcastEpisodeRow(
                episodeID: id, title: text(statement, 1), published: double(statement, 2),
                playState: double(statement, 3).map { Int($0) }, drmKeyURI: text(statement, 4),
                showID: text(statement, 5), showTitle: text(statement, 6), showAuthor: text(statement, 7),
                showArtworkTemplate: text(statement, 8)))
        }
        return rows
    }

    private static func columns(of table: String, in db: OpaquePointer) throws -> Set<String> {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table))", -1, &statement, nil) == SQLITE_OK,
              let statement else { throw PodcastError.databaseUnreadable(underlying: message(db)) }
        defer { sqlite3_finalize(statement) }
        var names = Set<String>()
        while sqlite3_step(statement) == SQLITE_ROW {
            if let name = text(statement, 1) { names.insert(name) }
        }
        return names
    }

    private static func text(_ statement: OpaquePointer, _ column: Int32) -> String? {
        guard sqlite3_column_type(statement, column) != SQLITE_NULL,
              let pointer = sqlite3_column_text(statement, column) else { return nil }
        return String(cString: pointer)
    }

    private static func double(_ statement: OpaquePointer, _ column: Int32) -> Double? {
        sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : sqlite3_column_double(statement, column)
    }

    private static func message(_ db: OpaquePointer) -> String {
        String(cString: sqlite3_errmsg(db))
    }
}

// MARK: - Putting it together

/// Joins downloads with database rows. No file or database access, so
/// it's easy to test.
enum PodcastLibrary {

    /// The shows with downloaded episodes: titles sorted like Finder,
    /// episodes newest first. A download with no row is left out.
    ///
    /// - Parameter artwork: The image cache's files by key (see
    ///   `PodcastArtworkCache.index`); a show whose template URL has one gets
    ///   its `artworkURL`.
    /// - Parameter durations: Each episode's length in seconds, by ID (see
    ///   `PodcastDurations`); a missing one is 0.
    static func shows(files: [PodcastDownload], rows: [PodcastEpisodeRow],
                      artwork: [String: URL] = [:], durations: [String: Double] = [:]) -> [PodcastShow] {
        var rowByID: [String: PodcastEpisodeRow] = [:]
        for row in rows { rowByID[row.episodeID] = row }

        var episodesByShow: [String: [PodcastEpisode]] = [:]
        var showInfo: [String: (title: String, author: String?, image: String?)] = [:]
        for file in files {
            guard let row = rowByID[file.id] else { continue }
            let showTitle = cleaned(row.showTitle) ?? "Podcast"
            // Episodes without a show row are grouped under their title.
            let showID = cleaned(row.showID) ?? "untitled:\(showTitle)"
            showInfo[showID] = showInfo[showID] ?? (showTitle, cleaned(row.showAuthor), cleaned(row.showArtworkTemplate))
            episodesByShow[showID, default: []].append(PodcastEpisode(
                id: file.id, showID: showID, showTitle: showTitle,
                title: cleaned(row.title) ?? "Episode",
                published: row.published.map { Date(timeIntervalSinceReferenceDate: $0) },
                fileURL: file.url, fileSize: file.size, kind: file.kind,
                playState: PodcastPlayState(databaseValue: row.playState),
                isProtected: cleaned(row.drmKeyURI) != nil,
                durationSeconds: max(0, durations[file.id] ?? 0)))
        }
        return episodesByShow.map { id, episodes in
            PodcastShow(id: id, title: showInfo[id]?.title ?? "Podcast", author: showInfo[id]?.author,
                        episodes: episodes.sorted(by: newestFirst),
                        artworkURL: showInfo[id]?.image.flatMap { artwork[PodcastArtworkCache.key(forTemplateURL: $0)] })
        }
        .sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    /// Newest first; undated last; ties by title, then id.
    static func newestFirst(_ a: PodcastEpisode, _ b: PodcastEpisode) -> Bool {
        switch (a.published, b.published) {
        case let (x?, y?) where x != y: return x > y
        case (_?, nil): return true
        case (nil, _?): return false
        default:
            let order = a.title.localizedStandardCompare(b.title)
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
    }

    private static func cleaned(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

/// A fake Podcasts library for tests and previews.
struct FixturePodcastSource: PodcastSource {
    let shows: [PodcastShow]
    func loadPodcasts() async throws -> [PodcastShow] { shows }
}
