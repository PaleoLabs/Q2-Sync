//
//  Audiobook.swift
//  Q2-Sync › Core › Models
//
//  PURPOSE
//  An `Audiobook` is our own, read-only description of one audiobook in
//  Apple Books: its title and author, and the audio files ("parts") that
//  make it up, in playing order.
//
//  HOW IT FITS
//  `AppleBooksSource` reads Apple Books' `Books.plist` and turns each
//  audiobook entry into an `Audiobook`. The Audiobooks tab, the sync
//  planner and the capacity bar work only with these values. Like `Track`,
//  it's a plain `Sendable` value: nothing here can change Apple Books.
//
//  Availability reuses `TrackAvailability`, so protected and not-downloaded
//  books are shown and explained the same way as songs.
//

import Foundation

/// One audio file of an audiobook. Most books have one; some have several.
struct AudiobookPart: Codable, Hashable, Sendable {

    /// Where the file lives on this Mac (inside Apple Books' folder).
    /// We only ever *read* from it.
    let fileURL: URL

    /// Track number from Apple Books. `0` means "unknown" (common for
    /// single-file books).
    let trackNumber: Int

    /// Disc number from Apple Books. `0` means "unknown".
    let discNumber: Int

    /// Length in seconds, `0` if Apple Books didn't record one.
    let durationSeconds: Double

    /// File size in bytes (the file's own size when it's on disk, otherwise
    /// what Apple Books recorded).
    let fileSize: UInt64

    /// The file's name, e.g. `Track 1.m4b`. Kept as-is on the card.
    var fileName: String { fileURL.lastPathComponent }
}

/// One audiobook from Apple Books, copied into a plain value.
struct Audiobook: Codable, Hashable, Identifiable, Sendable {

    /// Apple Books' identifier: `BKGeneratedItemId` (`sha1-…`) for books
    /// you added, the store's item ID for purchases. Stable across reads,
    /// so it's what a Q2's saved selection remembers.
    let id: String

    /// The book's title. Never empty: falls back to its folder name.
    let title: String

    /// Author, if Apple Books has one.
    let author: String?

    /// The whole book's length in seconds.
    let durationSeconds: Double

    /// The audio files, in playing order (disc, then track, then file name).
    let parts: [AudiobookPart]

    /// Whether the book can be copied, and if not, why not.
    let availability: TrackAvailability

    /// The first part with a picture embedded in it, if any. Used for the
    /// book folder's `cover.jpg` and Book Info.
    var artworkFileURL: URL? = nil

    /// Total size of all parts in bytes.
    var totalSize: UInt64 { parts.reduce(0) { $0 + $1.fileSize } }

    /// The author as a ticked author is remembered: trimmed and lowercased,
    /// so authors that differ only in case are one. Empty for a book with
    /// no author (listed as Unknown Author).
    var authorKey: String {
        (author ?? "").trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// The author as lists show it: trimmed, or "Unknown Author".
    var displayAuthor: String {
        let name = (author ?? "").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? AudiobookAuthors.unknownName : name
    }

    /// Compares two books by author for an Author column, as the Authors
    /// list orders them: by name (`SortKey`), Unknown Author last.
    static func authorOrder(_ a: Audiobook, _ b: Audiobook) -> ComparisonResult {
        switch (a.authorKey.isEmpty, b.authorKey.isEmpty) {
        case (true, true): .orderedSame
        case (true, false): .orderedDescending
        case (false, true): .orderedAscending
        case (false, false): SortKey.order(a.displayAuthor, b.displayAuthor)
        }
    }

    /// `true` if a part is too big for Q2 Pod to play at all. Lists and
    /// Book Info show this before `hasLongPart`.
    var hasTooBigPart: Bool {
        parts.contains { $0.fileSize >= Self.tooBigPartBytes }
    }

    /// `true` if a part is long enough that Q2 Pod may refuse to play it.
    var hasLongPart: Bool {
        parts.contains { $0.durationSeconds > Self.longPartWarningSeconds }
    }

    /// Q2 Pod never plays an `.m4b` of 2 GB (2³¹ bytes) or more, as its
    /// source and user guide say. The book still syncs; it's only flagged.
    static let tooBigPartBytes: UInt64 = 1 << 31

    /// Q2 Pod's user guide says a file longer than about 24 hours (at 44.1
    /// or 48 kHz) may not play. It depends on the file, so this is only a
    /// warning: a 16-hour book has played fine.
    static let longPartWarningSeconds: Double = 24 * 3600
}

/// Audiobooks grouped by author, for the sidebar's Books browser and the
/// Q2 page's Audiobooks tab.
enum AudiobookAuthors {

    /// The start of an author row's ID; the rest is `Audiobook.authorKey`.
    static let idPrefix = "author:"

    /// The name shown for books with no author.
    static let unknownName = "Unknown Author"

    /// Each author by name, then Unknown Author (books with none), like
    /// Music's Unknown Genre. A row's ID is `"author:"` + the author key;
    /// its track IDs are the book IDs, in the order given.
    static func groups(for books: [Audiobook]) -> [TrackGroup] {
        var names: [String: String] = [:]
        var ids: [String: [String]] = [:]
        var unknown: [String] = []
        for book in books {
            let key = book.authorKey
            guard !key.isEmpty else {
                unknown.append(book.id)
                continue
            }
            if names[key] == nil { names[key] = book.author?.trimmingCharacters(in: .whitespaces) }
            ids[key, default: []].append(book.id)
        }
        let authors = names.sorted { SortKey.compare($0.value, $1.value) }
            .map { TrackGroup(id: idPrefix + $0.key, title: $0.value, subtitle: nil, trackIDs: ids[$0.key] ?? []) }
        let none = unknown.isEmpty ? [] : [TrackGroup(id: idPrefix, title: unknownName, subtitle: nil, trackIDs: unknown)]
        return authors + none
    }

    /// The author key in a row ID made by `groups(for:)`.
    static func key(fromID id: String) -> String {
        String(id.dropFirst(idPrefix.count))
    }
}

/// The Audiobooks tab's search field.
enum AudiobookSearch {

    /// The books whose title or author contains the text (ignoring case
    /// and accents), in the order given. Blank text matches every book.
    ///
    /// - Parameters:
    ///   - books: The books to search.
    ///   - text: What was typed.
    /// - Returns: The matching books.
    static func filter(_ books: [Audiobook], matching text: String) -> [Audiobook] {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return books }
        return books.filter {
            $0.title.localizedStandardContains(query) || ($0.author?.localizedStandardContains(query) ?? false)
        }
    }
}
