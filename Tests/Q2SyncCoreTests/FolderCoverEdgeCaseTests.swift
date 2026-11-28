//
//  FolderCoverEdgeCaseTests.swift
//  Q2-Sync › Tests
//
//  PURPOSE
//  Pins down why "Covers: podcast show cover.jpg is written again on every
//  sync" (#101): the sync finds the card's files for book and show covers
//  in a whole-card scan, which skips reserved root folders, and
//  `Audiobooks/` and `Podcasts/` are reserved roots on Q2 Pod. So an
//  up-to-date `cover.jpg` there is never seen, and is written again. The
//  same happens to audiobook covers. A listing of the folder itself
//  (`CardFolderListing`, as the book and episode planners use) does see it.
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

    @Test("The whole-card scan the sync uses finds the same cover, so none is written",
          arguments: ["Podcasts/Up First", "Audiobooks/Wool"])
    func wholeCardScan(folder: String) throws {
        let card = try TestCard(); defer { card.cleanUp() }
        try write(card, "\(folder)/cover.jpg")
        let top = String(folder.split(separator: "/")[0])
        // As SyncCoordinator builds `spokenFiles`.
        let files = CardScanner.files(in: top, from: CardScanner.scan(folder: "", on: card.fileSystem))
        let write = AlbumCovers.write(in: folder, source: .imageFile(URL(filePath: "/x.heic")), sourceKey: "k",
                                      name: "Show", ours: ours(folder, key: "k"), cardFiles: files)
        withKnownIssue("Covers: podcast show cover.jpg is written again on every sync (#101)") {
            #expect(write == nil)
        }
    }
}
