//
//  SyncPlanner.swift
//  Q2-Sync › Core › SyncEngine
//
//  PURPOSE
//  Compares what SHOULD be on the card (the resolved selection) with what
//  IS on the card (manifest + actual files) and produces a `SyncPlan`: the
//  exact list of copies, renames and removals. Planning changes nothing;
//  it's pure computation, which makes it easy to test and to preview.
//
//  HOW IT FITS
//      ResolvedSelection + SyncManifest + card listing ──▶ SyncPlanner ──▶ SyncPlan
//      SyncPlan ──▶ preview sheet ──(user confirms)──▶ SyncExecutor
//
//  DECISIONS FOR EACH SELECTED, COPYABLE SONG
//  • In the manifest, at its expected path, file present with the recorded
//    size, Mac file unchanged          → unchanged (nothing to do)
//  • Same, but the Mac file changed    → update (re-copy over it)
//  • Same, but the card file is missing or a different size → update
//  • In the manifest but its tags now give a different path:
//      card file intact and Mac file unchanged → move (rename, no copy)
//      otherwise                               → update at the new path
//  • Not in the manifest:
//      an identical-size unmanaged file already sits at its path → adopt
//      (just record it; no copy)
//      otherwise → add (copy)
//
//  REMOVALS
//  Only songs Q2 Sync manages (in the manifest) whose track is no longer
//  selected at all. A selected song that just can't be copied right now
//  (cloud-only, missing file) is KEPT on the card. Files not in the
//  manifest are never removed here (they're "card-only" files; see CardOnlyFiles.swift).
//
//  NEVER OVERWRITE OTHERS' FILES
//  A path already used by an unmanaged file (or by another managed song)
//  is never chosen; the song gets a " (2)" name instead.
//
//  NAMES FREED BY THIS SYNC (issue #152)
//  The plan is made before the user picks what to delete, so a song whose
//  name belongs to a file this sync deletes (an Apple Lossless original
//  replaced by its AAC version, an extra copy) first gets " (2)". The
//  operation remembers its plain name (`preferred`); `reclaimedNames(freed:)`
//  hands it back once that file is gone. The executor passes only paths
//  it actually deleted and checks the card again before each copy, so a
//  file the user kept is never overwritten.
//

import Foundation

/// A copy from the Mac to the card.
struct CopyOperation: Sendable, Hashable, Identifiable {
    enum Kind: String, Sendable { case add, update }
    let kind: Kind
    let track: Track
    /// Where the song goes on the card.
    let destination: CardPath
    /// An older copy of the same song at a different path, removed after
    /// the new copy succeeds (only when the song's tags changed its path).
    let obsoletePath: CardPath?
    /// Why an update is needed, for the preview and log.
    let reason: String?
    /// The plain name, when `destination` is a " (n)" stand-in because a
    /// card file held it at planning time (see `SyncPlan.reclaimedNames`).
    var preferred: CardPath? = nil
    var id: String { track.id }
}

/// A rename on the card (song unchanged, but its tags moved it).
struct MoveOperation: Sendable, Hashable, Identifiable {
    let track: Track
    let from: CardPath
    let to: CardPath
    /// The plain name, when `to` is a " (n)" stand-in (see `CopyOperation.preferred`).
    var preferred: CardPath? = nil
    var id: String { track.id }
}

/// Removal of a managed song that's no longer selected.
struct RemoveOperation: Sendable, Hashable, Identifiable {
    let trackID: PersistentID
    let entry: SyncManifest.Entry
    var id: String { trackID }
}

/// An unmanaged card file that already matches a selected song: recorded
/// in the manifest without copying.
struct AdoptOperation: Sendable, Hashable, Identifiable {
    let track: Track
    let path: CardPath
    let size: UInt64
    var id: String { track.id }
}

/// Everything a sync would do. Built by `SyncPlanner`, applied by `SyncExecutor`.
struct SyncPlan: Sendable {
    var copies: [CopyOperation] = []
    var moves: [MoveOperation] = []
    var removals: [RemoveOperation] = []
    var adoptions: [AdoptOperation] = []
    /// Manifest entries whose card file has vanished and whose song is no
    /// longer selected: simply forgotten.
    var forgottenEntries: [PersistentID] = []
    var unchangedCount = 0
    /// Selected songs that can't be copied (cloud-only, DRM, missing).
    var skipped: [Track] = []
    /// Playlist files to write and remove.
    var playlistPlan = PlaylistPlan()
    /// Library tracks by ID (selected and skipped), used when writing
    /// playlists for song lengths and names.
    var tracksByID: [PersistentID: Track] = [:]
    /// How many managed songs were on the card before this sync.
    var managedSongsOnCard = 0
    /// Managed songs whose track is no longer in the Mac library at all.
    /// Not removed automatically: they're offered as card-only items.
    var orphanedEntries: [RemoveOperation] = []
    /// Card-only music (unmanaged files and orphaned songs), filled in by
    /// the coordinator after planning, with tags read from the files.
    var cardOnly: [CardOnlyItem] = []
    /// Album covers to write (see `AlbumCovers`).
    var coverWrites: [CoverWrite] = []
    /// Q2 Sync's own covers to remove, because covers were turned off.
    var coverRemovals: [CardPath] = []
    /// Audiobooks to copy, keep or remove (Q2 Pod only; see AudiobookSync.swift).
    var audiobooks = AudiobookPlan()
    /// Podcast episodes to copy, keep or remove (Q2 Pod only; see PodcastSync.swift).
    var podcasts = PodcastPlan()
    /// Photos to write, keep or remove (Q2 Pod only; see PhotoSync.swift).
    var photos = PhotoPlan()

    /// Bytes that will be copied.
    var bytesToCopy: UInt64 { copies.reduce(0) { $0 + $1.track.fileSize } }

    /// Bytes copied for songs, audiobooks, podcasts and photos together
    /// (photos estimated: they're made as they're written).
    var allBytesToCopy: UInt64 {
        bytesToCopy + audiobooks.bytesToCopy + podcasts.bytesToCopy + photos.bytesToCopy
    }
    /// Bytes freed if removals are applied.
    var bytesFreedByRemovals: UInt64 { removals.reduce(0) { $0 + $1.entry.cardSize } }

    /// Bytes freed by replacing older copies (updates).
    var bytesFreedByUpdates: UInt64 = 0

    /// Fraction of the card's songs that would be removed (0…1), counting
    /// planned removals plus card-only files set to trash or delete.
    ///
    /// - Parameter cardOnlyActions: The user's card-only choices.
    func removalFraction(cardOnlyActions: [CardPath: CardOnlyAction] = [:], includeRemovals: Bool = true) -> Double {
        let cardOnlyRemoved = cardOnly.filter { cardOnlyActions[$0.path]?.removesFromCard == true }.count
        let unmanagedOnCard = cardOnly.filter { $0.origin == .unmanaged }.count
        let total = managedSongsOnCard + unmanagedOnCard
        let removed = (includeRemovals ? removals.count : 0) + cardOnlyRemoved
        return total == 0 ? 0 : Double(removed) / Double(total)
    }

    /// Fraction for planned removals only (kept for simple callers).
    var removalFraction: Double { removalFraction() }

    /// `true` if there's nothing at all to do.
    var isEmpty: Bool {
        copies.isEmpty && moves.isEmpty && removals.isEmpty && adoptions.isEmpty && forgottenEntries.isEmpty
            && playlistPlan.writes.isEmpty && playlistPlan.removals.isEmpty && playlistPlan.leavingImport.isEmpty
            && coverWrites.isEmpty
            && coverRemovals.isEmpty
            && audiobooks.isEmpty
            && podcasts.isEmpty
            && photos.isEmpty
    }
}

/// Builds sync plans. Pure functions only.
enum SyncPlanner {

    /// Plans a sync.
    ///
    /// - Parameters:
    ///   - selection: The resolved selection (tracks to sync, skipped, playlists).
    ///   - allSelectedIDs: IDs of every selected track, including skipped
    ///     ones, so skipped songs already on the card aren't removed.
    ///   - manifest: The card's manifest.
    ///   - cardFiles: Files currently in the card's Music folder, keyed by `caseKey`.
    ///   - playlistFolderFiles: Files in the playlist folder, keyed by `caseKey`.
    ///   - libraryIDs: Every track ID in the Mac library. Managed songs not
    ///     in it become `orphanedEntries` instead of removals. `nil` treats
    ///     every deselected song as a normal removal.
    ///   - layout: Card layout rules.
    ///   - albumCovers: `true` plans `cover.jpg` files for album folders;
    ///     `false` plans removing the covers Q2 Sync wrote earlier.
    /// - Returns: The plan.
    static func plan(selection: ResolvedSelection,
                     allSelectedIDs: Set<PersistentID>,
                     manifest: SyncManifest,
                     cardFiles: [String: CardFile],
                     playlistFolderFiles: [String: CardFile] = [:],
                     libraryIDs: Set<PersistentID>? = nil,
                     layout: CardLayout,
                     albumCovers: Bool = false) -> SyncPlan {
        var plan = SyncPlan()
        plan.skipped = selection.skippedTracks
        plan.playlistPlan = PlaylistWriter.plan(playlists: selection.playlists, manifest: manifest,
                                                folderFiles: playlistFolderFiles, profile: layout.profile)
        for track in selection.tracksToSync + selection.skippedTracks { plan.tracksByID[track.id] = track }

        // Which manifest entries still have their file on the card?
        plan.managedSongsOnCard = manifest.entries.values.filter {
            cardFiles[CardLayout.caseKey($0.path)] != nil
        }.count

        // Paths already spoken for (case-insensitive keys). Starts with
        // EVERY file on the card, so nothing unmanaged is ever overwritten.
        // Paths owned by selected songs are released below as needed.
        var taken = Set(cardFiles.keys)
        // Manifest paths whose file is gone are also reserved for their song.
        for entry in manifest.entries.values { taken.insert(CardLayout.caseKey(entry.path)) }

        // Who owns which path, so a song may keep its own.
        var ownerOfPath: [String: PersistentID] = [:]
        for (id, entry) in manifest.entries { ownerOfPath[CardLayout.caseKey(entry.path)] = id }

        // PASS 1: songs that keep their current path (unchanged/update).
        var pending: [Track] = []
        for track in selection.tracksToSync {
            let preferred = layout.preferredPath(for: track)
            guard let entry = manifest.entries[track.id],
                  CardLayout.isSameOrVariant(entry.path, of: preferred) else {
                pending.append(track)
                continue
            }
            let onCard = cardFiles[CardLayout.caseKey(entry.path)]
            if let reason = updateReason(track: track, entry: entry, onCard: onCard) {
                plan.copies.append(CopyOperation(kind: .update, track: track, destination: entry.path,
                                                 obsoletePath: nil, reason: reason))
                plan.bytesFreedByUpdates += onCard?.size ?? 0
            } else {
                plan.unchangedCount += 1
            }
        }

        // PASS 2: new songs, and songs whose path changed.
        var adoptedKeys = Set<String>() // Each unmanaged file is adopted at most once.
        for track in pending {
            let preferred = layout.preferredPath(for: track)
            let existing = manifest.entries[track.id]

            // Adopt an identical unmanaged file at the preferred path.
            let preferredKey = CardLayout.caseKey(preferred)
            if existing == nil, ownerOfPath[preferredKey] == nil, !adoptedKeys.contains(preferredKey),
               let file = cardFiles[preferredKey], file.size == track.fileSize {
                plan.adoptions.append(AdoptOperation(track: track, path: file.path, size: file.size))
                adoptedKeys.insert(preferredKey)
                continue
            }

            let destination = firstFreePath(for: preferred, taken: taken)
            taken.insert(CardLayout.caseKey(destination))
            // Remembered so the name can be handed back if this sync deletes its file.
            let standIn: CardPath? = destination == preferred ? nil : preferred

            if let entry = existing {
                let onCard = cardFiles[CardLayout.caseKey(entry.path)]
                let intact = onCard?.size == entry.cardSize
                if intact && !sourceChanged(track: track, entry: entry) {
                    plan.moves.append(MoveOperation(track: track, from: entry.path, to: destination,
                                                    preferred: standIn))
                } else {
                    plan.copies.append(CopyOperation(kind: .update, track: track, destination: destination,
                                                     obsoletePath: onCard == nil ? nil : entry.path,
                                                     reason: "Tags changed", preferred: standIn))
                    plan.bytesFreedByUpdates += onCard?.size ?? 0
                }
            } else {
                plan.copies.append(CopyOperation(kind: .add, track: track, destination: destination,
                                                 obsoletePath: nil, reason: nil, preferred: standIn))
            }
        }

        // REMOVALS: managed songs that are no longer selected at all.
        for (id, entry) in manifest.entries where !allSelectedIDs.contains(id) {
            if cardFiles[CardLayout.caseKey(entry.path)] != nil {
                let operation = RemoveOperation(trackID: id, entry: entry)
                if let libraryIDs, !libraryIDs.contains(id) {
                    plan.orphanedEntries.append(operation) // Gone from the Mac: ask, don't remove.
                } else {
                    plan.removals.append(operation)
                }
            } else {
                plan.forgottenEntries.append(id)
            }
        }
        plan.removals.sort { SortKey.compare($0.entry.path, $1.entry.path) }
        plan.orphanedEntries.sort { SortKey.compare($0.entry.path, $1.entry.path) }

        // ALBUM COVERS, for where each selected song will be after the sync.
        if albumCovers {
            var finalPaths: [PersistentID: CardPath] = [:]
            for track in selection.tracksToSync {
                if let path = manifest.entries[track.id]?.path { finalPaths[track.id] = path }
            }
            for copy in plan.copies { finalPaths[copy.track.id] = copy.destination }
            for move in plan.moves { finalPaths[move.track.id] = move.to }
            for adoption in plan.adoptions { finalPaths[adoption.track.id] = adoption.path }
            plan.coverWrites = AlbumCovers.plan(tracks: selection.tracksToSync, finalPaths: finalPaths,
                                                manifest: manifest, cardFiles: cardFiles)
        } else {
            // Turned off: take away every cover Q2 Sync wrote (only those
            // recorded in the manifest; your own cover files are never touched).
            plan.coverRemovals = (manifest.albumCovers ?? [:]).keys.sorted { SortKey.compare($0, $1) }
        }
        return plan
    }

    /// Why an existing managed song needs re-copying, or `nil` if it doesn't.
    private static func updateReason(track: Track, entry: SyncManifest.Entry, onCard: CardFile?) -> String? {
        guard let onCard else { return "Missing from the card" }
        if onCard.size != entry.cardSize { return "Changed on the card" }
        if sourceChanged(track: track, entry: entry) { return "Changed in your library" }
        return nil
    }

    /// `true` if the Mac file differs from when it was copied.
    private static func sourceChanged(track: Track, entry: SyncManifest.Entry) -> Bool {
        if track.fileSize != entry.sourceSize { return true }
        guard let now = track.modifiedDate, let then = entry.sourceModified else { return false }
        // Dates go through JSON, so allow sub-second rounding.
        return abs(now.timeIntervalSince(then)) > 1
    }

    /// The preferred path if free, otherwise its first free " (n)" variant.
    private static func firstFreePath(for preferred: CardPath, taken: Set<String>) -> CardPath {
        if !taken.contains(CardLayout.caseKey(preferred)) { return preferred }
        var number = 2
        while true {
            let candidate = CardLayout.variant(of: preferred, number: number)
            if !taken.contains(CardLayout.caseKey(candidate)) { return candidate }
            number += 1
        }
    }
}

// MARK: - Names freed by this sync

extension SyncPlan {

    /// `true` if removals may run: within the 20% limit, or confirmed.
    func removalsAllowed(options: SyncOptions) -> Bool {
        removalFraction(cardOnlyActions: options.cardOnlyActions, includeRemovals: options.applyRemovals)
            <= SyncSafety.largeRemovalThreshold || options.largeRemovalConfirmed
    }

    /// The card paths (`caseKey`) the user's choices would delete: removals
    /// of songs no longer synced, and card-only files set to delete or move
    /// to the Mac. Nothing while removals are held back by the 20% limit.
    /// For the preview; the executor passes what it actually deleted.
    func pathsFreed(by options: SyncOptions) -> Set<String> {
        guard removalsAllowed(options: options) else { return [] }
        var keys = Set<String>()
        if options.applyRemovals {
            for removal in removals { keys.insert(CardLayout.caseKey(removal.entry.path)) }
        }
        for item in cardOnly where options.cardOnlyActions[item.path]?.removesFromCard == true {
            keys.insert(CardLayout.caseKey(item.path))
        }
        return keys
    }

    /// Songs that got a " (n)" name only because a file this sync deletes
    /// held their plain name: their plain name, by track ID. When two songs
    /// want the same name, the first (renames, then copies) gets it.
    ///
    /// - Parameter freed: `caseKey`s of the paths deleted (or to be deleted).
    func reclaimedNames(freed: Set<String>) -> [PersistentID: CardPath] {
        guard !freed.isEmpty else { return [:] }
        var names: [PersistentID: CardPath] = [:]
        var claimed = Set<String>()
        let wanted = moves.map { ($0.track.id, $0.preferred) } + copies.map { ($0.track.id, $0.preferred) }
        for case let (id, preferred?) in wanted {
            let key = CardLayout.caseKey(preferred)
            guard freed.contains(key), claimed.insert(key).inserted else { continue }
            names[id] = preferred
        }
        return names
    }
}

// MARK: - Summary

extension SyncPlan {

    /// One or two plain sentences for the top of the preview, e.g. "This
    /// sync will add 12 songs (1.2 GB) and update 3 playlists. Everything
    /// else you chose is already on the card."
    ///
    /// - Parameter applyRemovals: Whether the user chose to remove songs
    ///   they no longer sync (they're only mentioned then).
    func summary(applyRemovals: Bool) -> String {
        let adds = copies.lazy.filter { $0.kind == .add }.count
        let updates = copies.count - adds
        var changes: [String] = []
        if adds > 0 { changes.append("add \(Self.count(adds, "song"))") }
        if updates > 0 { changes.append("update \(Self.count(updates, "song"))") }
        if !changes.isEmpty, bytesToCopy > 0 {
            changes[changes.count - 1] += " (\(Int64(bytesToCopy).formatted(ByteCountFormatStyle(style: .file))))"
        }
        if !moves.isEmpty { changes.append("rename \(Self.count(moves.count, "song"))") }
        if applyRemovals && !removals.isEmpty { changes.append("remove \(Self.count(removals.count, "song"))") }
        if !playlistPlan.writes.isEmpty { changes.append("update \(Self.count(playlistPlan.writes.count, "playlist"))") }
        if !playlistPlan.removals.isEmpty { changes.append("remove \(Self.count(playlistPlan.removals.count, "playlist"))") }
        if !coverWrites.isEmpty { changes.append("add \(Self.count(coverWrites.count, "cover"))") }
        if !coverRemovals.isEmpty { changes.append("remove \(Self.count(coverRemovals.count, "cover"))") }
        if audiobooks.booksToCopy > 0 {
            changes.append("copy \(Self.count(audiobooks.booksToCopy, "audiobook")) (\(Int64(audiobooks.bytesToCopy).formatted(ByteCountFormatStyle(style: .file))))")
        }
        if applyRemovals && audiobooks.booksToRemove > 0 {
            changes.append("remove \(Self.count(audiobooks.booksToRemove, "audiobook"))")
        }
        if !audiobooks.adoptions.isEmpty {
            changes.append("record \(Self.count(audiobooks.adoptions.count, "audiobook")) already on the card")
        }
        if !podcasts.copies.isEmpty {
            changes.append("copy \(Self.count(podcasts.copies.count, "podcast episode")) (\(Int64(podcasts.bytesToCopy).formatted(ByteCountFormatStyle(style: .file))))")
        }
        if applyRemovals && !podcasts.removals.isEmpty {
            changes.append("remove \(Self.count(podcasts.removals.count, "podcast episode"))")
        }
        if !photos.copies.isEmpty {
            changes.append("copy \(Self.count(photos.copies.count, "photo")) (about \(Int64(photos.bytesToCopy).formatted(ByteCountFormatStyle(style: .file))))")
        }
        if applyRemovals && !photos.removals.isEmpty {
            changes.append("remove \(Self.count(photos.removals.count, "photo"))")
        }
        // Housekeeping that copies nothing, named so the sentence never
        // says "nothing to do" while Sync has work.
        if !adoptions.isEmpty {
            changes.append("record \(Self.count(adoptions.count, "song")) already on the card")
        }
        if !forgottenEntries.isEmpty {
            changes.append("forget \(Self.count(forgottenEntries.count, "song")) no longer on the card")
        }
        // Playlists waiting in the import folder aren't mentioned: the
        // choices box asks about them, and changing this sentence when the
        // box is ticked would move the box under the pointer.

        guard !changes.isEmpty else { return "Everything you chose is already on the card." }
        let list = changes.count == 1 ? changes[0]
            : changes.dropLast().joined(separator: ", ") + " and " + changes[changes.count - 1]
        var text = "This sync will \(list)."
        if unchangedCount + adoptions.count + audiobooks.unchangedBooks
            + podcasts.unchangedEpisodes + podcasts.alreadyOnCard + photos.unchangedPhotos > 0 {
            text += " Everything else you chose is already on the card."
        }
        return text
    }

    /// e.g. "1 song", "12 songs".
    private static func count(_ n: Int, _ noun: String) -> String {
        pluralized(n, noun)
    }
}
