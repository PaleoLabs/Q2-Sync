//
//  PhotoEdgeCaseTests.swift
//  Q2-Sync › Tests
//
//  PURPOSE
//  Edge cases for photos found while reviewing the planner after the
//  2026-11-28 end-to-end run: the "Automatically include photos from"
//  period at month ends, leap days and clock changes; photos on its
//  boundary; shrinking the period; the period with Only favorites and
//  hidden photos; switching full resolution on and off; album names
//  that clash on the card; the day in file names across time zones; and
//  edit dates surviving a save and load of the manifest.
//
//  SAFETY
//  Uses temporary folders only; never the real Photos library or a real
//  card.
//

import Foundation
import Testing
@testable import Q2SyncCore

// MARK: - Helpers

private func calendar(_ zone: String) -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: zone) ?? .gmt
    return c
}

private let utc = calendar("UTC")

private func date(_ text: String) throws -> Date {
    try Date(text, strategy: .iso8601)
}

private func asset(_ id: String, created: Date, modified: Date? = nil, favorite: Bool = false,
                   hidden: Bool = false) -> PhotoAsset {
    PhotoAsset(id: id, created: created, modified: modified, isFavorite: favorite, isHidden: hidden,
               pixelWidth: 4_000, pixelHeight: 3_000, originalFileName: "IMG_\(id).HEIC",
               uniformTypeIdentifier: "public.heic")
}

private func album(_ id: String, _ title: String, _ assets: [String]) -> PhotoAlbum {
    PhotoAlbum(id: id, title: title, kind: .user, folderPath: [], assetIDs: assets)
}

private func write(_ card: TestCard, _ path: String, bytes: Int = 1) throws {
    let url = card.root.appending(path: path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(repeating: 1, count: bytes).write(to: url)
}

private func plan(_ library: PhotoLibraryContents, _ selection: PhotoSelection, card: TestCard,
                  manifest: SyncManifest = SyncManifest(), now: Date) -> PhotoPlan {
    PhotoPlanner.plan(library: library, selection: selection, manifest: manifest,
                      card: CardFolderListing.scan(folderName: "Photos", on: card.fileSystem, includeLooseFiles: true),
                      folderName: "Photos", now: now, calendar: utc)
}

private func manifest(_ records: [PhotoRecord]) -> SyncManifest {
    var m = SyncManifest()
    m.photos = Dictionary(records.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
    return m
}

/// "Selected albums" with nothing ticked and a recent period.
private func recent(_ window: PhotoRecentWindow, favorites: Bool = false, full: Bool = false) -> PhotoSelection {
    PhotoSelection(isEnabled: true, includesAll: false, onlyFavorites: favorites, recentWindow: window,
                   fullResolution: full)
}

// MARK: - The recent period

@Suite("Photos edge cases: the recent period")
struct PhotoRecentWindowEdgeTests {

    @Test("Counting back from a month end lands on the shorter month's last day")
    func monthEnds() throws {
        let now = try date("2026-03-31T12:00:00Z")
        #expect(PhotoRecentWindow.lastMonth.startDate(before: now, calendar: utc) == (try date("2026-02-28T12:00:00Z")))
        #expect(PhotoRecentWindow.last6Months.startDate(before: now, calendar: utc) == (try date("2025-09-30T12:00:00Z")))
        let may31 = try date("2026-05-31T12:00:00Z")
        #expect(PhotoRecentWindow.last3Months.startDate(before: may31, calendar: utc) == (try date("2026-02-28T12:00:00Z")))
    }

    @Test("A year back from a leap day is 28 February")
    func leapDay() throws {
        let now = try date("2028-02-29T08:00:00Z")
        #expect(PhotoRecentWindow.lastYear.startDate(before: now, calendar: utc) == (try date("2027-02-28T08:00:00Z")))
        #expect(PhotoRecentWindow.lastMonth.startDate(before: try date("2028-03-29T08:00:00Z"), calendar: utc)
                == (try date("2028-02-29T08:00:00Z")))
    }

    @Test("A week back across a clock change keeps the time of day")
    func clockChange() throws {
        // US clocks went forward on 8 March 2026: noon EDT back to noon EST
        // is 7 days less an hour.
        let newYork = calendar("America/New_York")
        let now = try date("2026-03-10T16:00:00Z") // 12:00 EDT
        let start = PhotoRecentWindow.lastWeek.startDate(before: now, calendar: newYork)
        #expect(start == (try date("2026-03-03T17:00:00Z"))) // 12:00 EST
        #expect(newYork.component(.hour, from: start) == 12)
    }

    @Test("A photo taken exactly at the start counts; a second earlier doesn't")
    func boundary() throws {
        let card = try TestCard(); defer { card.cleanUp() }
        let now = try date("2026-11-28T12:00:00Z")
        let start = PhotoRecentWindow.lastWeek.startDate(before: now, calendar: utc)
        let lib = PhotoLibraryContents(assets: [asset("on", created: start),
                                                asset("before", created: start.addingTimeInterval(-1)),
                                                asset("today", created: now)])
        let p = plan(lib, recent(.lastWeek), card: card, now: now)
        #expect(Set(p.copies.map(\.assetID)) == ["on", "today"])
        #expect(p.copies.allSatisfy { $0.albumID == nil && !$0.destination.dropFirst("Photos/".count).contains("/") })
    }

    @Test("A photo taken after now (a camera clock set ahead) still counts as recent")
    func future() throws {
        let card = try TestCard(); defer { card.cleanUp() }
        let now = try date("2026-11-28T12:00:00Z")
        let lib = PhotoLibraryContents(assets: [asset("ahead", created: now.addingTimeInterval(86_400 * 30))])
        #expect(plan(lib, recent(.lastWeek), card: card, now: now).copies.map(\.assetID) == ["ahead"])
    }

    @Test("Shrinking the period removes the photos now outside it, with the not-recent reason")
    func shrinking() throws {
        let card = try TestCard(); defer { card.cleanUp() }
        let now = try date("2026-11-28T12:00:00Z")
        let lib = PhotoLibraryContents(assets: [asset("old", created: now.addingTimeInterval(-20 * 86_400)),
                                                asset("new", created: now.addingTimeInterval(-2 * 86_400))])
        let month = plan(lib, recent(.lastMonth), card: card, now: now)
        #expect(Set(month.copies.map(\.assetID)) == ["old", "new"])

        // As if that sync ran: both files on the card and in the manifest.
        var records: [PhotoRecord] = []
        for copy in month.copies {
            try write(card, copy.destination, bytes: 3)
            records.append(PhotoRecord(path: copy.destination, assetID: copy.assetID, albumID: nil, albumTitle: nil,
                                       modified: nil, fullResolution: false, cardSize: 3, syncedAt: now))
        }
        let week = plan(lib, recent(.lastWeek), card: card, manifest: manifest(records), now: now)
        #expect(week.copies.isEmpty && week.unchangedPhotos == 1)
        #expect(week.removals.map(\.reason) == [.notRecent])
        #expect(week.removals.first?.path.contains("IMG_old") == true)

        // The same photo ages out as time passes, with no setting changed.
        let later = plan(lib, recent(.lastMonth), card: card, manifest: manifest(records),
                         now: now.addingTimeInterval(15 * 86_400))
        #expect(later.removals.map(\.reason) == [.notRecent])

        // Back to "No photos" with nothing ticked: Q2 Sync chooses nothing,
        // and every recent photo goes.
        let none = PhotoSelection(isEnabled: true, includesAll: false)
        #expect(none.choosesNothing)
        #expect(plan(lib, none, card: card, manifest: manifest(records), now: now).removals.count == 2)
    }

    @Test("Only favorites and hidden photos apply to recent photos too")
    func favoritesAndHidden() throws {
        let card = try TestCard(); defer { card.cleanUp() }
        let now = try date("2026-11-28T12:00:00Z")
        let day = now.addingTimeInterval(-86_400)
        let lib = PhotoLibraryContents(assets: [asset("plain", created: day), asset("fav", created: day, favorite: true),
                                                asset("hid", created: day, hidden: true),
                                                asset("hidfav", created: day, favorite: true, hidden: true)])
        #expect(Set(plan(lib, recent(.lastWeek), card: card, now: now).copies.map(\.assetID)) == ["plain", "fav"])
        #expect(plan(lib, recent(.lastWeek, favorites: true), card: card, now: now).copies.map(\.assetID) == ["fav"])
    }

    @Test("Under All photos the period is ignored, so old photos still come")
    func ignoredUnderAll() throws {
        let card = try TestCard(); defer { card.cleanUp() }
        let now = try date("2026-11-28T12:00:00Z")
        let lib = PhotoLibraryContents(assets: [asset("old", created: try date("2001-01-01T00:00:00Z"))])
        let all = PhotoSelection(isEnabled: true, includesAll: true, recentWindow: .lastWeek)
        #expect(plan(lib, all, card: card, now: now).copies.map(\.assetID) == ["old"])
    }

    @Test("A recent photo in a ticked album is copied once, into the album, not loose as well")
    func recentInTickedAlbum() throws {
        let card = try TestCard(); defer { card.cleanUp() }
        let now = try date("2026-11-28T12:00:00Z")
        let lib = PhotoLibraryContents(assets: [asset("1", created: now)], albums: [album("a", "Trip", ["1"])])
        var s = recent(.lastWeek)
        s.albumIDs = ["a"]
        let p = plan(lib, s, card: card, now: now)
        #expect(p.copies.map(\.destination) == ["Photos/Trip/2026-11-28 IMG_1.jpg"])
    }
}

// MARK: - Full resolution

@Suite("Photos edge cases: full resolution")
struct PhotoFullResolutionEdgeTests {

    private let now = Date(timeIntervalSince1970: 1_795_000_000)

    private func onCard(_ card: TestCard, fullResolution: Bool) throws -> SyncManifest {
        try write(card, "Photos/Trip/a.jpg", bytes: 7)
        return manifest([PhotoRecord(path: "Photos/Trip/a.jpg", assetID: "a", albumID: "t", albumTitle: "Trip",
                                     modified: nil, fullResolution: fullResolution, cardSize: 7, syncedAt: now)])
    }

    private var library: PhotoLibraryContents {
        PhotoLibraryContents(assets: [asset("a", created: now)], albums: [album("t", "Trip", ["a"])])
    }

    @Test("Turning full resolution on replaces each photo in place, sized as the original")
    func turnOn() throws {
        let card = try TestCard(); defer { card.cleanUp() }
        let m = try onCard(card, fullResolution: false)
        let p = plan(library, PhotoSelection(isEnabled: true, fullResolution: true), card: card, manifest: m, now: now)
        #expect(p.copies.map(\.kind) == [.update] && p.copies.map(\.destination) == ["Photos/Trip/a.jpg"])
        #expect(p.copies.allSatisfy { $0.fullResolution && $0.replacedSize == 7 })
        #expect(p.copies.first?.estimatedSize == PhotoPlanner.estimatedCardSize(for: asset("a", created: now),
                                                                                fullResolution: true))
        #expect(p.removals.isEmpty)
    }

    @Test("Turning it off again goes back to screen-size copies, also in place")
    func turnOff() throws {
        let card = try TestCard(); defer { card.cleanUp() }
        let m = try onCard(card, fullResolution: true)
        let p = plan(library, PhotoSelection(isEnabled: true, fullResolution: false), card: card, manifest: m, now: now)
        #expect(p.copies.map(\.kind) == [.update] && p.copies.allSatisfy { !$0.fullResolution })
        #expect(p.copies.first?.estimatedSize == PhotoPlanner.screenCopySize)
    }

    @Test("Leaving it as it was changes nothing")
    func unchanged() throws {
        let card = try TestCard(); defer { card.cleanUp() }
        for full in [false, true] {
            let m = try onCard(card, fullResolution: full)
            let p = plan(library, PhotoSelection(isEnabled: true, fullResolution: full), card: card, manifest: m, now: now)
            #expect(p.copies.isEmpty && p.unchangedPhotos == 1)
        }
    }

    @Test("Full resolution with the recent period: loose recent photos are full size too")
    func withRecent() throws {
        let card = try TestCard(); defer { card.cleanUp() }
        let p = plan(PhotoLibraryContents(assets: [asset("r", created: now)]), recent(.lastWeek, full: true),
                     card: card, now: now)
        #expect(p.copies.count == 1 && p.copies.allSatisfy(\.fullResolution))
    }
}

// MARK: - Names on the card

@Suite("Photos edge cases: names on the card")
struct PhotoNamingEdgeTests {

    private let now = Date(timeIntervalSince1970: 1_795_000_000)

    @Test("Albums whose names differ only in case or accent form get separate folders")
    func albumClashes() throws {
        let card = try TestCard(); defer { card.cleanUp() }
        let lib = PhotoLibraryContents(
            assets: [asset("1", created: now)],
            albums: [album("a", "Trip", ["1"]), album("b", "trip", ["1"]),
                     album("c", "Caf\u{E9}", ["1"]), album("d", "Cafe\u{301}", ["1"])])
        let folders = plan(lib, PhotoSelection(isEnabled: true), card: card, now: now).copies
            .map { String($0.destination.split(separator: "/")[1]) }
        #expect(folders.count == 4)
        #expect(Set(folders.map { CardLayout.caseKey($0) }).count == 4)
    }

    @Test("Album names the card can't hold are made safe")
    func unsafeAlbumNames() throws {
        let card = try TestCard(); defer { card.cleanUp() }
        let lib = PhotoLibraryContents(
            assets: [asset("1", created: now)],
            albums: [album("a", "AC/DC: Live?", ["1"]), album("b", "...", ["1"]), album("c", "CON", ["1"]),
                     album("d", ".hidden", ["1"]), album("e", String(repeating: "x", count: 300), ["1"])])
        let folders = plan(lib, PhotoSelection(isEnabled: true), card: card, now: now).copies
            .map { String($0.destination.split(separator: "/")[1]) }
        #expect(folders.count == 5)
        for folder in folders {
            #expect(!folder.isEmpty && !folder.hasPrefix(".") && !folder.contains(":") && !folder.contains("?"))
            #expect(folder.utf8.count <= FilenameSanitizer.maximumComponentBytes)
            #expect(folder.lowercased() != "con")
        }
    }

    @Test("The day in a file name is the day where the Mac is")
    func dayInTimeZone() throws {
        let late = try date("2024-07-01T23:30:00Z")
        let a = asset("1", created: late)
        #expect(PhotoPlanner.fileName(for: a, calendar: calendar("America/New_York")).hasPrefix("2024-07-01 "))
        #expect(PhotoPlanner.fileName(for: a, calendar: calendar("Asia/Tokyo")).hasPrefix("2024-07-02 "))
    }
}

// MARK: - Edit dates in the manifest

@Suite("Photos edge cases: edit dates in the manifest")
struct PhotoManifestDateTests {

    /// Saves the manifest to the card and reads it back, as the next sync does.
    private func roundTrip(_ m: SyncManifest, on card: TestCard) throws -> SyncManifest {
        var copy = m
        try copy.save(to: card.fileSystem)
        return try SyncManifest.load(from: card.fileSystem)
    }

    @Test("A photo edited at a whole second isn't copied again after the manifest is saved")
    func wholeSeconds() throws {
        let card = try TestCard(); defer { card.cleanUp() }
        let edited = Date(timeIntervalSince1970: 1_795_000_000)
        try write(card, "Photos/a.jpg", bytes: 4)
        let saved = try roundTrip(manifest([PhotoRecord(path: "Photos/a.jpg", assetID: "a", albumID: nil,
                                                        albumTitle: nil, modified: edited, fullResolution: false,
                                                        cardSize: 4, syncedAt: edited)]), on: card)
        let lib = PhotoLibraryContents(assets: [asset("a", created: edited, modified: edited)])
        let p = plan(lib, recent(.lastWeek), card: card, manifest: saved, now: edited)
        #expect(p.copies.isEmpty && p.unchangedPhotos == 1)
    }

    @Test("A photo edited part-way through a second isn't copied again after the manifest is saved")
    func fractionalSeconds() throws {
        // "Photos: every photo is copied again on every sync" (#100): the
        // manifest saves dates as ISO 8601 without fractions, so the saved
        // edit date is earlier than Photos' own and the photo looks edited.
        let card = try TestCard(); defer { card.cleanUp() }
        let edited = Date(timeIntervalSince1970: 1_795_000_000.437)
        try write(card, "Photos/a.jpg", bytes: 4)
        let saved = try roundTrip(manifest([PhotoRecord(path: "Photos/a.jpg", assetID: "a", albumID: nil,
                                                        albumTitle: nil, modified: edited, fullResolution: false,
                                                        cardSize: 4, syncedAt: edited)]), on: card)
        let lib = PhotoLibraryContents(assets: [asset("a", created: edited, modified: edited)])
        let p = plan(lib, recent(.lastWeek), card: card, manifest: saved, now: edited)
        withKnownIssue("Photos: every photo is copied again on every sync (#100)") {
            #expect(p.copies.isEmpty && p.unchangedPhotos == 1)
        }
    }
}
