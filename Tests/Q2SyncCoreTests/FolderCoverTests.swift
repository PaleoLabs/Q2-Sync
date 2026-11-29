//
//  FolderCoverTests.swift
//  Q2-Sync › Tests
//
//  PURPOSE
//  Tests for covers in audiobook and podcast folders (#81, #82): finding a
//  show's artwork in the Podcasts app's image cache, planning a cover per
//  book and show folder, and writing and removing them on a test card. No
//  real Apple Books or Podcasts app.
//

import Foundation
import Testing
@testable import Q2SyncCore

@Suite("Folder covers")
struct FolderCoverTests {

    func files(_ paths: [CardPath]) -> [String: CardFile] {
        Dictionary(paths.map { (CardLayout.caseKey($0), CardFile(path: $0, size: 10)) }, uniquingKeysWith: { a, _ in a })
    }

    func book(_ id: String, title: String, art: Bool) -> Audiobook {
        let file = URL(filePath: "/tmp/books/\(id)/\(title).m4b")
        var book = Audiobook(id: id, title: title, author: nil, durationSeconds: 60,
                             parts: [AudiobookPart(fileURL: file, trackNumber: 1, discNumber: 1,
                                                   durationSeconds: 60, fileSize: 500)],
                             availability: .available)
        if art { book.artworkFileURL = file }
        return book
    }

    func bookCopy(_ id: String, folder: CardPath) -> AudiobookCopy {
        AudiobookCopy(kind: .add, bookID: id, bookTitle: id, folder: folder,
                      source: URL(filePath: "/tmp/\(id).m4b"), sourceSize: 500, destination: "\(folder)/\(id).m4b")
    }

    func show(_ id: String, art: URL?) -> PodcastShow {
        PodcastShow(id: id, title: "Show \(id)", author: nil, episodes: [], artworkURL: art)
    }

    func episodeCopy(_ id: String, show: String, folder: CardPath) -> PodcastCopy {
        PodcastCopy(kind: .add, episodeID: id, showID: show, showTitle: show, title: id,
                    source: URL(filePath: "/tmp/\(id).mp3"), sourceSize: 100, destination: "\(folder)/\(id).mp3")
    }

    @Test("The image cache's key is the artwork template URL's MD5, and its best file the largest sharp one")
    func cacheNames() {
        // Up First's template URL and its cached file's key, seen on macOS 27.2.
        let upFirst = "https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/0e/35/25/"
            + "0e352569-e694-81d9-ea55-5f935981c15a/mza_1788275989855583986.png/{w}x{h}bb.{f}"
        #expect(PodcastArtworkCache.key(forTemplateURL: upFirst) == "bbcacc2e7a93ff3a8e446aecde353553")
        let k = "0123456789abcdef0123456789abcdef", k2 = "fedcba9876543210fedcba9876543210"
        let best = PodcastArtworkCache.bestFiles(among: [
            "Show-\(k)-300x300-bb-blurred.heic", "Show-\(k)-600x600-bb-blurred.heic",
            "Show-\(k)-400x400-bb.heic", "Show-\(k)-600x600-bb.heic", "Show-\(k)-236x236-bb.heic",
            "\(k2)-1080x1080-bb.heic", "Episode-\(k2)-2000x2000-bb.heic", "notes.txt",
        ])
        #expect(best == [k: "Show-\(k)-600x600-bb.heic", k2: "\(k2)-1080x1080-bb.heic"])
    }

    @Test("A show gets the cached artwork for its artwork template URL")
    func showsGetArtwork() {
        let url = "https://example.com/show.png/{w}x{h}bb.{f}"
        let cached = URL(filePath: "/tmp/Artwork/Show-x-600x600-bb.heic")
        let files = [PodcastDownload(id: "E1", url: URL(filePath: "/tmp/E1.mp3"), size: 1, kind: .audio),
                     PodcastDownload(id: "E2", url: URL(filePath: "/tmp/E2.mp3"), size: 1, kind: .audio)]
        let rows = [PodcastEpisodeRow(episodeID: "E1", showID: "S1", showTitle: "One", showArtworkTemplate: url),
                    PodcastEpisodeRow(episodeID: "E2", showID: "S2", showTitle: "Two", showArtworkTemplate: "https://other")]
        let shows = PodcastLibrary.shows(files: files, rows: rows,
                                         artwork: [PodcastArtworkCache.key(forTemplateURL: url): cached])
        #expect(shows.map(\.artworkURL) == [cached, nil])
    }

    @Test("A cover per book and show folder with art; your own art and books being removed are left alone")
    func planning() {
        var manifest = SyncManifest()
        manifest.audiobooks = [
            "kept": AudiobookRecord(folder: "Audiobooks/Kept", title: "Kept", files: []),
            "mine": AudiobookRecord(folder: "Audiobooks/Mine", title: "Mine", files: []),
        ]
        var audiobooks = AudiobookPlan()
        audiobooks.copies = [bookCopy("new", folder: "Audiobooks/New"), bookCopy("plain", folder: "Audiobooks/Plain")]
        var podcasts = PodcastPlan()
        podcasts.copies = [episodeCopy("E1", show: "S1", folder: "Podcasts/One"),
                           episodeCopy("E2", show: "S1", folder: "Podcasts/One"),
                           episodeCopy("E3", show: "S2", folder: "Podcasts/Two")]
        let books = [book("kept", title: "Kept", art: true), book("mine", title: "Mine", art: true),
                     book("new", title: "New", art: true), book("plain", title: "Plain", art: false)]
        let art = URL(filePath: "/tmp/Artwork/Show-a-600x600-bb.heic")
        let writes = FolderCovers.plan(books: books, audiobooks: audiobooks,
                                       shows: [show("S1", art: art), show("S2", art: nil)], podcasts: podcasts,
                                       manifest: manifest, cardFiles: files(["Audiobooks/Mine/Folder.JPG"]))
        #expect(writes.map(\.path) == ["Audiobooks/Kept/cover.jpg", "Audiobooks/New/cover.jpg",
                                       "Podcasts/One/cover.jpg"])
        #expect(writes.last?.source == .imageFile(art))
        #expect(writes.first?.source == .embedded(URL(filePath: "/tmp/books/kept/Kept.m4b")))

        // Up to date: nothing to write. Not read (nil): nothing planned.
        manifest.albumCovers = Dictionary(uniqueKeysWithValues: writes.map {
            ($0.path, SyncManifest.CoverEntry(sourceKey: $0.sourceKey, writtenAt: .now))
        })
        let again = FolderCovers.plan(books: books, audiobooks: audiobooks,
                                      shows: [show("S1", art: art)], podcasts: podcasts, manifest: manifest,
                                      cardFiles: files(writes.map(\.path) + ["Audiobooks/Mine/Folder.JPG"]))
        #expect(again.isEmpty)
        #expect(FolderCovers.plan(books: nil, audiobooks: audiobooks, shows: nil, podcasts: podcasts,
                                  manifest: SyncManifest(), cardFiles: [:]).isEmpty)
    }

    @Test("Syncing writes a show's cover from its image, and removes it once the show's episodes are gone")
    func executorWritesAndRemoves() async throws {
        let card = try TestCard(); defer { card.cleanUp() }
        let mac = try makeTempFolder(); defer { try? FileManager.default.removeItem(at: mac) }
        let logs = try makeTempFolder(); defer { try? FileManager.default.removeItem(at: logs) }
        let image = mac.appending(path: "Show-a-600x600-bb.png")
        try makeImage(width: 600, height: 600).write(to: image)
        let showFolder = card.root.appending(path: "Podcasts/One")
        try FileManager.default.createDirectory(at: showFolder, withIntermediateDirectories: true)
        try Data(repeating: 3, count: 100).write(to: showFolder.appending(path: "E1.mp3"))

        var manifest = SyncManifest()
        manifest.podcasts = ["E1": PodcastEpisodeRecord(path: "Podcasts/One/E1.mp3", showID: "S1", showTitle: "One",
                                                        title: "E1", sourceSize: 100, cardSize: 100, syncedAt: .now)]
        var plan = SyncPlan()
        plan.coverWrites = FolderCovers.plan(books: nil, audiobooks: AudiobookPlan(),
                                             shows: [show("S1", art: image)], podcasts: PodcastPlan(),
                                             manifest: manifest, cardFiles: [:])
        #expect(plan.coverWrites.map(\.path) == ["Podcasts/One/cover.jpg"])
        let executor = SyncExecutor(fileSystem: card.fileSystem, deviceName: "Test", logsDirectory: logs)
        var report = await executor.run(plan: plan, manifest: manifest, options: SyncOptions()) { _ in }
        #expect(report.succeeded && report.coversWritten == 1 && report.albumCoversChanged == 0, "\(report)")
        let cover = showFolder.appending(path: "cover.jpg")
        #expect(try Data(contentsOf: cover).starts(with: [0xFF, 0xD8]))
        manifest = try SyncManifest.load(from: card.fileSystem)
        #expect(manifest.albumCovers?["Podcasts/One/cover.jpg"] != nil)

        // The episode leaves the card: the cover goes with its folder.
        try FileManager.default.removeItem(at: showFolder.appending(path: "E1.mp3"))
        manifest.podcasts = [:]
        report = await executor.run(plan: SyncPlan(), manifest: manifest, options: SyncOptions()) { _ in }
        #expect(report.succeeded && report.coversRemoved == 1)
        #expect(!FileManager.default.fileExists(atPath: showFolder.path))
    }
}
