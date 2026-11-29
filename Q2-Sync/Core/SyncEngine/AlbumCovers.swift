//
//  AlbumCovers.swift
//  Q2-Sync › Core › SyncEngine
//
//  PURPOSE
//  Puts a `cover.jpg` in each album folder on the card, made from the
//  album's artwork in Apple Music, so the Q2 shows covers even for songs
//  whose files have no artwork embedded. (Apple Music often keeps artwork
//  in its own database rather than inside the song file.)
//
//  WHAT THE Q2 LOOKS FOR (Q2 Pod docs/internals.md, checked 2026-11-21)
//  The album grid uses `cover.jpg`, then `folder.jpg`, then embedded art;
//  Cover Flow tries embedded art, then `cover`/`folder` `.jpg`/`.png`.
//  Stock's decoder handles a BASELINE JPEG cheaply at any size, but a
//  large progressive JPEG or PNG can run the player out of memory. So
//  covers are written as baseline RGB JPEGs, at most 1000 px
//  (`CoverImage.makeJPEG`).
//
//  RULES
//  • Only folders holding songs Q2 Sync manages get a cover.
//  • A folder that already has your own cover.jpg / folder.jpg / .png is
//    left alone: Q2 Sync never replaces artwork it didn't write.
//  • Q2 Sync's covers are recorded in the manifest (`albumCovers`). A cover
//    is written again if its file went missing or the album's artwork
//    source changed, and removed when its folder no longer holds any
//    managed song (so the empty folder can go too).
//
//  SAFETY
//  The artwork is READ from Apple Music (`LibraryArtworkReader`, read-only
//  ITLibrary) and converted in memory. Nothing is written to the library.
//

import Foundation

/// Where a cover's picture comes from.
enum CoverSource: Sendable, Hashable {
    /// A song's artwork in Apple Music (album covers).
    case track(PersistentID)
    /// The picture inside an audio file (an audiobook's part).
    case embedded(URL)
    /// An image file (a show's artwork in the Podcasts app's cache).
    case imageFile(URL)
}

/// A cover to write on the card.
struct CoverWrite: Sendable, Hashable, Identifiable {
    /// e.g. `Music/Adele/25/cover.jpg`.
    let path: CardPath
    /// Where the picture comes from.
    let source: CoverSource
    /// Identifies the artwork source, to notice changes later.
    let sourceKey: String
    /// For the preview, e.g. "Adele — 25", a book's or a show's title.
    let albumName: String
    /// `true` if it replaces a cover Q2 Sync wrote earlier whose picture
    /// changed (an Update in the preview's counts), `false` for a new one.
    var isUpdate = false
    var id: CardPath { path }

    /// The song whose artwork is used, for album covers.
    var trackID: PersistentID? {
        if case .track(let id) = source { return id }
        return nil
    }
}

/// Reads an album's artwork from the library: raw image bytes (JPEG, PNG…).
protocol AlbumArtworkProviding: Sendable {
    /// The artwork image data for a track, or `nil` if there's none.
    func artworkData(for trackID: PersistentID) -> Data?
}

/// Planning covers.
enum AlbumCovers {

    /// The file name Q2 Sync writes.
    static let fileName = "cover.jpg"

    /// Names the Q2 reads as folder artwork. If one of these exists and
    /// isn't Q2 Sync's, the folder is left alone.
    static let artworkNames: Set<String> = [
        "cover.jpg", "cover.jpeg", "cover.png", "cover.webp",
        "folder.jpg", "folder.jpeg", "folder.png", "folder.webp",
    ]

    /// Plans the covers for the songs that will be on the card.
    ///
    /// - Parameters:
    ///   - tracks: Songs that will be on the card after the sync.
    ///   - finalPaths: Each of those songs' card path after the sync.
    ///   - manifest: The card's manifest (for Q2 Sync's own covers).
    ///   - cardFiles: Files now in the Music folder, keyed by `caseKey`.
    /// - Returns: Covers to write (new, missing or changed).
    static func plan(tracks: [Track], finalPaths: [PersistentID: CardPath],
                     manifest: SyncManifest, cardFiles: [String: CardFile]) -> [CoverWrite] {
        // Group songs by album folder (case-insensitive, as FAT is).
        var folders: [String: (folder: CardPath, tracks: [Track])] = [:]
        for track in tracks {
            guard let path = finalPaths[track.id] else { continue }
            let folder = (path as NSString).deletingLastPathComponent
            guard !folder.isEmpty else { continue }
            folders[CardLayout.caseKey(folder), default: (folder, [])].tracks.append(track)
        }

        let ours = ourCovers(in: manifest)
        var writes: [CoverWrite] = []
        for (_, group) in folders {
            // The first song (by disc and track) that has artwork.
            let ordered = group.tracks.sorted {
                ($0.discNumber, $0.trackNumber, $0.title) < ($1.discNumber, $1.trackNumber, $1.title)
            }
            guard let source = ordered.first(where: { $0.hasArtwork == true }) else { continue }
            if let write = write(in: group.folder, source: .track(source.id), sourceKey: sourceKey(for: source),
                                 name: "\(source.effectiveAlbumArtist) — \(source.displayAlbum)",
                                 ours: ours, cardFiles: cardFiles) {
                writes.append(write)
            }
        }
        return writes.sorted { SortKey.compare($0.path, $1.path) }
    }

    /// Q2 Sync's covers from the manifest, keyed by `caseKey`.
    static func ourCovers(in manifest: SyncManifest) -> [String: SyncManifest.CoverEntry] {
        Dictionary((manifest.albumCovers ?? [:]).map { (CardLayout.caseKey($0.key), $0.value) },
                   uniquingKeysWith: { first, _ in first })
    }

    /// The cover to write in one folder, or `nil` if the folder has your
    /// own artwork or Q2 Sync's cover there is up to date.
    ///
    /// - Parameters:
    ///   - folder: The folder on the card.
    ///   - source, sourceKey, name: The picture, its change key, and the
    ///     name the preview shows.
    ///   - ours: `ourCovers(in:)`.
    ///   - cardFiles: Files on the card around `folder`, keyed by `caseKey`.
    static func write(in folder: CardPath, source: CoverSource, sourceKey: String, name: String,
                      ours: [String: SyncManifest.CoverEntry], cardFiles: [String: CardFile]) -> CoverWrite? {
        let coverPath = "\(folder)/\(fileName)"
        let coverKey = CardLayout.caseKey(coverPath)
        let existing = ours[coverKey]

        // Someone else's artwork in this folder? Leave the folder alone.
        if existing == nil {
            let hasOwnArt = artworkNames.contains { cardFiles[CardLayout.caseKey("\(folder)/\($0)")] != nil }
            if hasOwnArt { return nil }
        }
        if let existing, existing.sourceKey == sourceKey, cardFiles[coverKey] != nil { return nil }
        return CoverWrite(path: coverPath, source: source, sourceKey: sourceKey, albumName: name,
                          isUpdate: existing != nil && cardFiles[coverKey] != nil)
    }

    /// The track and its modification date: changes when the album's first
    /// song changes or is edited in Music (which is when artwork changes).
    static func sourceKey(for track: Track) -> String {
        "\(track.id)@\(Int(track.modifiedDate?.timeIntervalSince1970 ?? 0))"
    }
}

/// Covers for audiobook and podcast folders (#81, #82): a `cover.jpg` in
/// each book's folder and each show's folder, by the same rules as album
/// covers. Q2 Pod shows these folders with its folder browser, which uses
/// a folder's `cover.jpg`; Now Playing uses a file's own picture first,
/// then the folder's (Q2 Pod docs/internals.md).
///
/// SOURCES (read-only)
/// • A book: the picture inside its first part that has one
///   (`Audiobook.artworkFileURL`). Apple Books keeps no other cover for
///   audiobooks that Q2 Sync can read, so a book without one gets none.
/// • A show: its artwork in the Podcasts app's image cache
///   (`PodcastShow.artworkURL`). Nothing is downloaded; a show whose
///   artwork isn't cached gets none until it is.
enum FolderCovers {

    /// The files `plan` checks for an existing `cover.jpg`: the Audiobooks
    /// and Podcasts folders' own listings. Not the whole-card scan, which
    /// skips reserved root folders, so it never sees these covers (#101).
    static func cardFiles(audiobooks: CardFolderListing, podcasts: CardFolderListing) -> [String: CardFile] {
        audiobooks.files.merging(podcasts.files) { first, _ in first }
    }

    /// The covers to write for books and shows that will be on the card
    /// after the sync.
    ///
    /// - Parameters:
    ///   - books: All of Apple Books' audiobooks, or `nil` if not read.
    ///   - audiobooks: This sync's audiobook plan.
    ///   - shows: The Podcasts app's shows, or `nil` if not read.
    ///   - podcasts: This sync's podcast plan.
    ///   - manifest: The card's manifest.
    ///   - cardFiles: Files in the Audiobooks and Podcasts folders, keyed
    ///     by `caseKey`.
    static func plan(books: [Audiobook]?, audiobooks: AudiobookPlan,
                     shows: [PodcastShow]?, podcasts: PodcastPlan,
                     manifest: SyncManifest, cardFiles: [String: CardFile]) -> [CoverWrite] {
        let ours = AlbumCovers.ourCovers(in: manifest)
        var writes: [CoverWrite] = []

        if let books {
            let byID = Dictionary(books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for (id, folder) in bookFolders(audiobooks: audiobooks, manifest: manifest) {
                guard let book = byID[id], let art = book.artworkFileURL else { continue }
                let size = book.parts.first { $0.fileURL == art }?.fileSize ?? 0
                if let write = AlbumCovers.write(in: folder, source: .embedded(art),
                                                 sourceKey: "book:\(id)@\(art.lastPathComponent)#\(size)",
                                                 name: book.title, ours: ours, cardFiles: cardFiles) {
                    writes.append(write)
                }
            }
        }

        if let shows {
            let byID = Dictionary(shows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for (folder, id) in showFolders(podcasts: podcasts, manifest: manifest) {
                guard let show = byID[id], let art = show.artworkURL else { continue }
                if let write = AlbumCovers.write(in: folder, source: .imageFile(art),
                                                 sourceKey: "show:\(id)@\(art.lastPathComponent)",
                                                 name: show.title, ours: ours, cardFiles: cardFiles) {
                    writes.append(write)
                }
            }
        }
        return writes.sorted { SortKey.compare($0.path, $1.path) }
    }

    /// Each book's folder after the sync, by book ID. Books being removed
    /// are left out.
    static func bookFolders(audiobooks: AudiobookPlan, manifest: SyncManifest) -> [String: CardPath] {
        var folders = (manifest.audiobooks ?? [:]).mapValues(\.folder)
        for (id, record) in audiobooks.adoptions { folders[id] = record.folder }
        for copy in audiobooks.copies { folders[copy.bookID] = copy.folder }
        for id in audiobooks.forgotten { folders[id] = nil }
        for removal in audiobooks.bookRemovals { folders[removal.bookID] = nil }
        return folders
    }

    /// Each show folder after the sync, with its show's ID. Episodes being
    /// removed are left out; a folder holding two shows' episodes (it
    /// shouldn't) takes the first by path.
    static func showFolders(podcasts: PodcastPlan, manifest: SyncManifest) -> [CardPath: String] {
        var paths: [String: (path: CardPath, showID: String)] = [:]
        for (id, record) in manifest.podcasts ?? [:] { paths[id] = (record.path, record.showID) }
        for id in podcasts.forgotten { paths[id] = nil }
        for removal in podcasts.removals { paths[removal.episodeID] = nil }
        for copy in podcasts.copies { paths[copy.episodeID] = (copy.destination, copy.showID) }
        var folders: [CardPath: String] = [:]
        for (path, showID) in paths.values.sorted(by: { SortKey.compare($0.path, $1.path) }) {
            guard let slash = path.lastIndex(of: "/") else { continue }
            let folder = String(path[..<slash])
            if folders[folder] == nil { folders[folder] = showID }
        }
        return folders
    }
}
