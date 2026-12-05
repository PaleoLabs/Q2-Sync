//
//  LibraryMarks.swift
//  Q2-Sync › Core › Models
//
//  PURPOSE
//  Works out the marks the library browser shows: for each song, whether
//  it can be copied and where it stands on a Q2 (on it, coming at the next
//  sync, or not chosen); for each artist, album, genre or playlist, the
//  counts behind lines like "12 of 14 can sync" or "8 of 12 on Q2".
//
//  HOW IT FITS
//  Built once per library read / Q2 record / selection (it resolves the
//  selection, which walks the whole library), then asked about many rows.
//  The Q2 part comes from `CardContentsRecord`, the Mac-side note of the
//  card, so it's "as of" that record's date. Pure computation.
//

import Foundation

/// Where a song stands relative to a Q2.
enum TrackPlacement: Sendable, Equatable {
    /// Q2 Sync put it on the card (as of the record).
    case onQ2
    /// Chosen for this Q2 and copyable, but not on the card yet.
    case nextSync
    /// Copyable, but not chosen for this Q2.
    case notChosen
    /// Can't be copied at all (see the track's availability).
    case cantSync
}

extension TrackPlacement {

    /// The browsers' On Q2 column order: on the Q2, then coming at the
    /// next sync, not chosen, and can't be synced.
    private var sortRank: Int {
        switch self {
        case .onQ2: 0
        case .nextSync: 1
        case .notChosen: 2
        case .cantSync: 3
        }
    }

    /// Compares two places for sorting by the On Q2 column; no place (no
    /// Q2 record yet) sorts last.
    static func order(_ a: TrackPlacement?, _ b: TrackPlacement?) -> ComparisonResult {
        let x = a?.sortRank ?? 4, y = b?.sortRank ?? 4
        return x < y ? .orderedAscending : x > y ? .orderedDescending : .orderedSame
    }
}

/// Counts for one group (artist, album, genre, playlist).
struct GroupMarks: Sendable, Equatable {
    /// Songs in the group.
    var total = 0
    /// Songs that can be copied.
    var syncable = 0
    /// Songs on the Q2 (as of the record).
    var onQ2 = 0
    /// Chosen, copyable songs not on the Q2 yet.
    var nextSync = 0
}

extension GroupMarks {

    /// The left-hand lists' On Q2 column order, following the mark each
    /// row shows: all on the Q2, partly on it, coming at the next sync,
    /// not chosen (a dash), then nothing that can be copied.
    var sortRank: Int {
        if syncable == 0 && onQ2 == 0 { return 4 }
        if onQ2 >= syncable { return 0 }
        if onQ2 > 0 { return 1 }
        if nextSync > 0 { return 2 }
        return 3
    }

    /// Compares two groups for sorting by the On Q2 column, in the same
    /// order as `TrackPlacement.order`; no marks (no Q2 record yet) sorts
    /// last.
    static func order(_ a: GroupMarks?, _ b: GroupMarks?) -> ComparisonResult {
        let x = a?.sortRank ?? 5, y = b?.sortRank ?? 5
        return x < y ? .orderedAscending : x > y ? .orderedDescending : .orderedSame
    }
}

/// Sorts a browser's left-hand list by a column header.
enum GroupListSort {

    /// Sorts one section of a list (the Photos album list sorts its
    /// "Media Types" and "My Albums" sections each on its own).
    ///
    /// - Parameters:
    ///   - items: The section in name order, as the browser builds it.
    ///   - ascending: The header's sort direction.
    ///   - compare: The column's order, or `nil` for the name column,
    ///     which keeps the list's own name order (reversed descending).
    /// - Returns: The sorted section. Ties keep name order either way.
    static func sorted<Item>(_ items: [Item], ascending: Bool,
                             by compare: ((Item, Item) -> ComparisonResult)?) -> [Item] {
        guard let compare else { return ascending ? items : items.reversed() }
        return items.enumerated().sorted { a, b in
            let result = compare(a.element, b.element)
            if result == .orderedSame { return a.offset < b.offset }
            return (result == .orderedAscending) == ascending
        }.map(\.element)
    }
}

/// Song and group marks for the library browser.
struct LibraryMarks: Sendable {

    /// Songs that can be copied.
    private let syncableIDs: Set<PersistentID>

    /// Songs on the Q2, or `nil` when there's no Q2 record.
    private let onQ2IDs: Set<PersistentID>?

    /// Copyable songs the Q2's selection includes, or `nil` without a Q2.
    private let chosenIDs: Set<PersistentID>?

    /// `true` when there's a Q2 record to compare with.
    var hasQ2: Bool { onQ2IDs != nil }

    /// Builds the marks.
    ///
    /// - Parameters:
    ///   - snapshot: The library.
    ///   - record: The Q2's last known contents, if any.
    ///   - selection: What's chosen for that Q2, if any.
    init(snapshot: LibrarySnapshot, record: CardContentsRecord?, selection: SyncSelection?) {
        syncableIDs = Set(snapshot.tracks.lazy.filter(\.isCopyable).map(\.id))
        onQ2IDs = record?.trackIDs
        if record != nil, let selection {
            chosenIDs = Set(SelectionResolver.resolve(selection, in: snapshot).tracksToSync.map(\.id))
        } else {
            chosenIDs = nil
        }
    }

    /// Where one song stands, or `nil` when there's no Q2 to compare with
    /// and the song can be copied.
    func placement(of id: PersistentID) -> TrackPlacement? {
        guard syncableIDs.contains(id) else {
            // A song can be on the card yet no longer copyable (its file
            // went missing after the sync, say); the card still has it.
            return onQ2IDs?.contains(id) == true ? .onQ2 : .cantSync
        }
        guard let onQ2IDs else { return nil }
        if onQ2IDs.contains(id) { return .onQ2 }
        return chosenIDs?.contains(id) == true ? .nextSync : .notChosen
    }

    /// Counts for a group's songs.
    func marks(for trackIDs: [PersistentID]) -> GroupMarks {
        var marks = GroupMarks()
        // A playlist can list the same song twice; count each song once.
        for id in Set(trackIDs) {
            marks.total += 1
            let syncable = syncableIDs.contains(id)
            if syncable { marks.syncable += 1 }
            if onQ2IDs?.contains(id) == true {
                marks.onQ2 += 1
            } else if syncable, chosenIDs?.contains(id) == true {
                marks.nextSync += 1
            }
        }
        return marks
    }
}
