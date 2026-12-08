//
//  LeftoverContentTests.swift
//  Q2-Sync › Tests
//
//  PURPOSE
//  Tests finding audiobooks, podcasts and photos Q2 Pod left on a card
//  that now runs stock firmware (#149), and the sentences that say so.
//

import Foundation
import Testing
@testable import Q2SyncCore

private func manifest() -> SyncManifest {
    var manifest = SyncManifest()
    manifest.audiobooks = [
        "b1": AudiobookRecord(folder: "Audiobooks/One", title: "One", files: [
            AudiobookFileRecord(path: "Audiobooks/One/1.m4b", sourceSize: 1_000, cardSize: 1_000, syncedAt: .now),
            AudiobookFileRecord(path: "Audiobooks/One/2.m4b", sourceSize: 500, cardSize: 500, syncedAt: .now),
        ]),
    ]
    manifest.podcasts = [
        "e1": PodcastEpisodeRecord(path: "Podcasts/Show/e1.mp3", showID: "s", showTitle: "Show", title: "E1",
                                   sourceSize: 300, cardSize: 300, syncedAt: .now),
    ]
    manifest.photos = [
        "p|a": PhotoRecord(path: "Photos/Trip/p.jpg", assetID: "p", albumID: "a", albumTitle: "Trip",
                           modified: nil, fullResolution: false, cardSize: 20, syncedAt: .now),
    ]
    return manifest
}

/// Every recorded file present, in folders that exist.
private func everything(_ folder: CardPath) -> Set<String>? {
    let all = ["audiobooks/one/1.m4b", "audiobooks/one/2.m4b", "podcasts/show/e1.mp3", "photos/trip/p.jpg"]
    let mine = all.filter { $0.hasPrefix(folder.lowercased() + "/") }
    return mine.isEmpty ? nil : Set(mine)
}

@Suite("Content left by another firmware")
struct LeftoverContentTests {

    @Test("On stock, Q2 Pod's audiobooks, podcasts and photos are found with their sizes")
    func stockFindsAll() {
        let found = LeftoverContentFinder.find(profile: .stock, manifest: manifest(), listFolder: everything)
        #expect(found == [
            LeftoverContent(kind: .audiobooks, firmware: .q2Pod, folder: "Audiobooks", bytes: 1_500),
            LeftoverContent(kind: .podcasts, firmware: .q2Pod, folder: "Podcasts", bytes: 300),
            LeftoverContent(kind: .photos, firmware: .q2Pod, folder: "Photos", bytes: 20),
        ])
    }

    @Test("On Q2 Pod, nothing is left over, and no folder is listed")
    func q2PodFindsNothing() {
        var listed: [CardPath] = []
        let found = LeftoverContentFinder.find(profile: .q2Pod, manifest: manifest()) { folder in
            listed.append(folder)
            return everything(folder)
        }
        #expect(found.isEmpty)
        #expect(listed.isEmpty)
    }

    @Test("Files deleted from the card no longer count")
    func deletedFilesDontCount() {
        let found = LeftoverContentFinder.find(profile: .stock, manifest: manifest()) { folder in
            folder == "Audiobooks" ? ["audiobooks/one/2.m4b"] : (folder == "Podcasts" ? [] : nil)
        }
        // One part left; the empty Podcasts folder and missing Photos say nothing.
        #expect(found == [LeftoverContent(kind: .audiobooks, firmware: .q2Pod, folder: "Audiobooks", bytes: 500)])
    }

    @Test("Files Q2 Sync didn't copy are never counted")
    func unrecordedFilesDontCount() {
        let found = LeftoverContentFinder.find(profile: .stock, manifest: SyncManifest()) { _ in
            ["audiobooks/mine.m4b", "podcasts/mine.mp3", "photos/mine.jpg"]
        }
        #expect(found.isEmpty)
    }

    @Test("Folder names match the way the card does: case doesn't matter")
    func caseInsensitive() {
        let found = LeftoverContentFinder.find(profile: .stock, manifest: manifest()) { folder in
            folder == "Podcasts" ? ["PODCASTS/SHOW/E1.MP3".lowercased()] : nil
        }
        #expect(found.map(\.kind) == [.podcasts])
    }

    @Test("The tab says how much, from where, and that the user decides")
    func tabMessage() {
        let leftover = LeftoverContent(kind: .audiobooks, firmware: .q2Pod, folder: "Audiobooks", bytes: 11_100_000_000)
        #expect(LeftoverContentFinder.tabMessage(leftover, current: .stock)
                == "The card still has 11.1 GB of audiobooks from Q2 Pod in the Audiobooks folder. Stock firmware can't use them. You can delete them in Finder, or keep them for switching back.")
    }

    @Test("Ready to Sync lists every kind in one sentence")
    func summary() {
        let found = LeftoverContentFinder.find(profile: .stock, manifest: manifest(), listFolder: everything)
        let text = LeftoverContentFinder.summary(found, current: .stock)
        let sizes = found.map(\.sizeText)
        #expect(text == "The card still has \(sizes[0]) of audiobooks, \(sizes[1]) of podcasts and \(sizes[2]) of photos from Q2 Pod. Stock firmware can't use them. You can delete them in Finder, or keep them for switching back.")
        #expect(LeftoverContentFinder.summary([], current: .stock) == nil)
    }

    @Test("Listing a real folder finds its files, not hidden ones, and nil for a missing folder")
    func listsRealFolder() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "leftover-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let book = root.appending(path: "Audiobooks/One")
        try FileManager.default.createDirectory(at: book, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: book.appending(path: "1.m4b"))
        try Data("x".utf8).write(to: book.appending(path: "._1.m4b"))
        #expect(LeftoverContentFinder.listFiles(in: "Audiobooks", cardRoot: root) == ["audiobooks/one/1.m4b"])
        #expect(LeftoverContentFinder.listFiles(in: "Podcasts", cardRoot: root) == nil)
    }
}
