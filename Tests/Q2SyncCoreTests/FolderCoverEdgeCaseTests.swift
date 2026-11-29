//
//  FolderCoverEdgeCaseTests.swift
//  Q2-Sync › Tests
//
//  PURPOSE
//  Guards "Covers: podcast show cover.jpg is written again on every sync"
//  (#101): a whole-card scan skips reserved root folders, and `Audiobooks/`
//  and `Podcasts/` are reserved roots on Q2 Pod, so it never sees an
//  up-to-date `cover.jpg` there. The sync checks the folders' own listings
//  (`CardFolderListing`, as the book and episode planners use) instead.
//
//  SAFETY
//  Uses temporary folders only; never a real card.
//

import Foundation
import Testing
@testable import Q2SyncCore

@Suite("Folder covers: finding cover.jpg on the card")
struct FolderCoverCardFilesTests {

    private func write(_ card: TestCard, _ path: String) throws {
        let url = card.root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: url)
    }

    /// Q2 Sync's own, up-to-date cover in `folder`, as the manifest records it.
    private func ours(_ folder: String, key: String) -> [String: SyncManifest.CoverEntry] {
        [CardLayout.caseKey("\(folder)/cover.jpg"): SyncManifest.CoverEntry(sourceKey: key, writtenAt: .now)]
    }

    @Test("Listing the folder itself finds an up-to-date cover, so none is written",
          arguments: ["Podcasts/Up First", "Audiobooks/Wool"])
    func folderListing(folder: String) throws {
        let card = try TestCard(); defer { card.cleanUp() }
        try write(card, "\(folder)/cover.jpg")
        let top = String(folder.split(separator: "/")[0])
        let files = CardFolderListing.scan(folderName: top, on: card.fileSystem).files
        let write = AlbumCovers.write(in: folder, source: .imageFile(URL(filePath: "/x.heic")), sourceKey: "k",
                                      name: "Show", ours: ours(folder, key: "k"), cardFiles: files)
        #expect(write == nil)
    }

    @Test("The files the sync checks for covers include an up-to-date cover, so none is written",
          arguments: ["Podcasts/Up First", "Audiobooks/Wool"])
    func syncCardFiles(folder: String) throws {
        let card = try TestCard(); defer { card.cleanUp() }
        try write(card, "\(folder)/cover.jpg")
        // As SyncCoordinator builds `spokenFiles`.
        let profile = card.fileSystem.pathGuard.profile
        let files = FolderCovers.cardFiles(
            audiobooks: CardFolderListing.scan(folderName: profile.audiobooksFolderName, on: card.fileSystem),
            podcasts: CardFolderListing.scan(folderName: profile.podcastsFolderName, on: card.fileSystem))
        let write = AlbumCovers.write(in: folder, source: .imageFile(URL(filePath: "/x.heic")), sourceKey: "k",
                                      name: "Show", ours: ours(folder, key: "k"), cardFiles: files)
        #expect(write == nil)
    }

    @Test("A changed cover counts as an update, a new one as an add (#113)")
    func updateOrAdd() throws {
        let card = try TestCard(); defer { card.cleanUp() }
        let folder = "Podcasts/Up First"
        try write(card, "\(folder)/cover.jpg")
        let files = CardFolderListing.scan(folderName: "Podcasts", on: card.fileSystem).files
        let changed = AlbumCovers.write(in: folder, source: .imageFile(URL(filePath: "/x.heic")), sourceKey: "new",
                                        name: "Show", ours: ours(folder, key: "old"), cardFiles: files)
        #expect(changed?.isUpdate == true)
        let fresh = AlbumCovers.write(in: "Podcasts/Other", source: .imageFile(URL(filePath: "/x.heic")),
                                      sourceKey: "k", name: "Show", ours: [:], cardFiles: files)
        #expect(fresh?.isUpdate == false)
    }
}
