//
//  CapacityEstimate.swift
//  Q2-Sync › Core › SyncEngine
//
//  PURPOSE
//  Works out the numbers for the Finder-style capacity bar: how much of the
//  card is Q2 Sync's music, other files, music the current selection would
//  add, and free space, plus whether the selection fits.
//
//  HOW IT FITS
//  The device page recomputes this whenever the selection changes. It's a
//  quick estimate from the manifest and the library's file sizes (no card
//  scan), so it can update instantly as you tick boxes. The full sync
//  preview later does the exact check before anything is copied.
//
//  THE MATHS
//    used          = total − free
//    music         = sizes of songs Q2 Sync has on the card (manifest)
//    other         = used − music   (firmware files, card-only music, …)
//    toAdd         = selected songs not on the card yet (library sizes)
//    deselected    = Q2 Sync songs on the card that aren't selected; they
//                    stay unless you choose to remove them in the preview
//    toFree        = what redoing old full-resolution photo copies at
//                    screen size frees (#126); taken out of `photos`
//    free after    = free − toAdd + toFree            (without removals)
//                  = free − toAdd + toFree + deselected (with removals)
//  The app always keeps `SyncSafety.reservedFreeBytes` free.
//
//  WHEN THE NUMBERS CAN'T BE TRUSTED
//  • Card unreadable (no access): Q2 Sync can't see its own songs, so all
//    of `used` is shown as plain used space and nothing as "to add";
//    otherwise every song would count twice (once as other, once to add).
//  • Record not read yet, or damaged (#175): Q2 Sync's record (manifest)
//    is read in the background, so the bar is drawn before it arrives.
//    Until then it shows only used and free space, nothing to add and no
//    warning ("Calculating…"); otherwise every selected song would count
//    as to add and the bar would flash red. A record that couldn't be
//    read shows the same, with a note instead of "Calculating…".
//  • Music copied onto the card by hand sits in `other`, and the same songs
//    count in `toAdd`; the sync adopts library matches instead of copying
//    them. The bar flags this (`mayIncludeOwnMusic`); the sync preview
//    scans the card and checks exactly.
//

import Foundation

/// Capacity numbers for one card and selection.
struct CapacityEstimate: Sendable, Equatable {

    /// Whether the selection fits.
    enum Fit: Sendable, Equatable {
        /// Fits, keeping the reserve free.
        case fits
        /// Fits only if songs you deselected are removed in the preview.
        case fitsIfRemovingDeselected
        /// Doesn't fit even then; `shortBy` bytes too many.
        case doesNotFit(shortBy: Int64)
    }

    var totalBytes: Int64
    var freeBytes: Int64
    /// Q2 Sync's songs on the card that are still selected.
    var selectedMusicBytes: Int64
    /// Q2 Sync's songs on the card that are no longer selected.
    var deselectedMusicBytes: Int64
    /// Audiobooks Q2 Sync has on the card that are still chosen.
    var audiobookBytes: Int64 = 0
    /// Podcast episodes Q2 Sync has on the card that are still synced.
    var podcastBytes: Int64 = 0
    /// Photos Q2 Sync has on the card that are still synced.
    var photoBytes: Int64 = 0
    /// Everything else on the card.
    var otherBytes: Int64
    /// Selected songs not on the card yet.
    var toAddBytes: Int64
    /// Space the next sync frees by making files on the card smaller
    /// (old full-resolution photos redone at screen size, #126). Not in
    /// `photoBytes`, which is what they'll take afterwards.
    var toFreeBytes: Int64 = 0
    /// The verdict.
    var fit: Fit
    /// `false` if Q2 Sync can't read the card (no access): then only
    /// `otherBytes` (all used space) and free space mean anything.
    var isCardReadable: Bool = true

    /// Whether Q2 Sync's record of the card is known (#175).
    enum Record: Sendable, Equatable {
        /// Read (an empty record on a card Q2 Sync hasn't synced to).
        case known
        /// Still being read: the numbers aren't known yet.
        case reading
        /// Couldn't be read (damaged).
        case unreadable
    }
    /// The record's state. Unless `.known`, only `otherBytes` (all used
    /// space) and free space mean anything, and nothing counts as to add.
    var record: Record = .known

    /// "Other" this big may hold music copied onto the card by hand.
    static let ownMusicHintBytes: Int64 = 1_000_000_000

    /// `true` if the card holds a lot that Q2 Sync didn't add while the
    /// selection adds songs: some may already be there (copied by hand),
    /// matched at the sync, so less may be copied than `toAddBytes`.
    var mayIncludeOwnMusic: Bool {
        isCardReadable && otherBytes >= Self.ownMusicHintBytes && toAddBytes > 0
    }

    /// Free space after the sync if deselected songs are kept.
    var freeAfterBytes: Int64 { freeBytes - toAddBytes + toFreeBytes }

    /// Computes the estimate.
    ///
    /// - Parameters:
    ///   - totalBytes: Card size.
    ///   - freeBytes: Free space now.
    ///   - manifest: Songs Q2 Sync has on the card (`nil` if unknown).
    ///   - record: Whether the record is known, still being read or
    ///     couldn't be read. Ignored when `manifest` isn't `nil`.
    ///   - selection: The resolved selection, or `nil` if the library
    ///     hasn't been read yet (then nothing is "to add").
    ///   - reserve: Space always left free.
    ///   - cardReadable: `false` if Q2 Sync can't read the card (no
    ///     access): all used space is shown as such, nothing to add.
    ///   - audiobooks: Apple Books' audiobooks and the Q2's Audiobooks
    ///     settings, or `nil` if not read (then audiobooks on the card
    ///     count as chosen, and nothing as to add). Audiobooks no longer
    ///     chosen count with deselected songs; new ones with songs to add.
    ///   - podcasts: The downloaded podcasts and the Q2's Podcasts
    ///     settings, or `nil` if not read; counted the same way as
    ///     audiobooks. An episode a q2-podcasts copy already covers still
    ///     counts as to add (a slight overestimate).
    ///   - photos: The Photos library and the Q2's Photos settings, or
    ///     `nil` if not read; counted per photo per folder from the
    ///     manifest. Photos to add count at their estimated card size
    ///     (`PhotoPlanner.screenCopySize`): they're made as they're written.
    /// - Returns: The estimate.
    static func compute(totalBytes: Int64, freeBytes: Int64, manifest: SyncManifest?,
                        record: Record = .known,
                        selection: ResolvedSelection?,
                        reserve: Int64 = SyncSafety.reservedFreeBytes,
                        cardReadable: Bool = true,
                        audiobooks: (books: [Audiobook], selection: AudiobookSelection)? = nil,
                        podcasts: (shows: [PodcastShow], selection: PodcastSelection)? = nil,
                        photos: (library: PhotoLibraryContents, selection: PhotoSelection)? = nil) -> CapacityEstimate {
        guard cardReadable else {
            return CapacityEstimate(totalBytes: totalBytes, freeBytes: freeBytes,
                                    selectedMusicBytes: 0, deselectedMusicBytes: 0,
                                    otherBytes: max(0, totalBytes - freeBytes), toAddBytes: 0,
                                    fit: .fits, isCardReadable: false)
        }
        // No record yet (or a damaged one): show only what's known.
        if manifest == nil && record != .known {
            return CapacityEstimate(totalBytes: totalBytes, freeBytes: freeBytes,
                                    selectedMusicBytes: 0, deselectedMusicBytes: 0,
                                    otherBytes: max(0, totalBytes - freeBytes), toAddBytes: 0,
                                    fit: .fits, record: record)
        }
        let entries = manifest?.entries ?? [:]
        let selectedIDs = Set(selection.map { ($0.tracksToSync + $0.skippedTracks).map(\.id) } ?? [])

        var selectedMusic: Int64 = 0
        var deselectedMusic: Int64 = 0
        for (id, entry) in entries {
            // Without a selection, treat everything on the card as selected.
            if selection == nil || selectedIDs.contains(id) {
                selectedMusic += Int64(entry.cardSize)
            } else {
                deselectedMusic += Int64(entry.cardSize)
            }
        }

        var toAdd: Int64 = 0
        for track in selection?.tracksToSync ?? [] {
            if let entry = entries[track.id] {
                // Re-copied if changed: count only any growth.
                if track.fileSize != entry.sourceSize {
                    toAdd += max(0, Int64(track.fileSize) - Int64(entry.cardSize))
                }
            } else {
                toAdd += Int64(track.fileSize)
            }
        }

        // Audiobooks (see AudiobookSync.swift): by book, from the manifest.
        var audiobookOnCard: Int64 = 0
        let records = manifest?.audiobooks ?? [:]
        let keptBooks: Set<String>? = audiobooks.map { books, settings in
            Set(books.filter(settings.isChosen).map(\.id))
        }
        for (id, record) in records {
            let bytes = record.files.reduce(Int64(0)) { $0 + Int64($1.cardSize) }
            if keptBooks?.contains(id) ?? true { audiobookOnCard += bytes } else { deselectedMusic += bytes }
        }
        if let (books, settings) = audiobooks {
            for book in settings.books(from: books) where records[book.id] == nil {
                toAdd += Int64(book.totalSize)
            }
        }

        // Podcasts (see PodcastSync.swift): by episode, from the manifest.
        // Kept: still synced, or in a chosen show but not copyable now.
        var podcastOnCard: Int64 = 0
        let episodeRecords = manifest?.podcasts ?? [:]
        let keptEpisodes: Set<String>? = podcasts.map { shows, settings in
            settings.chosenIDs(in: shows).union(settings.skipped(from: shows).map(\.id))
        }
        for (id, record) in episodeRecords {
            if keptEpisodes?.contains(id) ?? true { podcastOnCard += Int64(record.cardSize) }
            else { deselectedMusic += Int64(record.cardSize) }
        }
        if let (shows, settings) = podcasts {
            for episode in settings.episodes(from: shows) where episodeRecords[episode.id] == nil {
                toAdd += Int64(episode.fileSize)
            }
        }

        // Photos (see PhotoSync.swift): by photo and folder, from the manifest.
        // A photo whose size setting changed counts its growth as to add.
        var photoOnCard: Int64 = 0
        let photoRecords = manifest?.photos ?? [:]
        let wantedPhotos = photos.flatMap { PhotoPlanner.wantedKeys(library: $0.library, selection: $0.selection) }
        for (key, record) in photoRecords {
            if wantedPhotos.map({ $0[key] != nil }) ?? true { photoOnCard += Int64(record.cardSize) }
            else { deselectedMusic += Int64(record.cardSize) }
        }
        var toFree: Int64 = 0
        if let wantedPhotos {
            // An old full-resolution copy is redone smaller, so it adds
            // nothing, and what it shrinks by is shown as to free.
            toAdd += Int64(wantedPhotos.keys.filter { photoRecords[$0] == nil }.count)
                * Int64(PhotoPlanner.screenCopySize)
            toFree = Int64(PhotoPlanner.bytesFreedByResizing(wantedPhotos.keys, records: photoRecords))
            photoOnCard -= toFree
        }

        let used = max(0, totalBytes - freeBytes)
        let other = max(0, used - selectedMusic - deselectedMusic - audiobookOnCard - podcastOnCard - photoOnCard - toFree)

        let fit: Fit
        let freeAfter = freeBytes - toAdd + toFree
        if freeAfter >= reserve {
            fit = .fits
        } else if freeAfter + deselectedMusic >= reserve {
            fit = .fitsIfRemovingDeselected
        } else {
            fit = .doesNotFit(shortBy: reserve - (freeAfter + deselectedMusic))
        }

        return CapacityEstimate(totalBytes: totalBytes, freeBytes: freeBytes,
                                selectedMusicBytes: selectedMusic, deselectedMusicBytes: deselectedMusic,
                                audiobookBytes: audiobookOnCard, podcastBytes: podcastOnCard,
                                photoBytes: photoOnCard,
                                otherBytes: other, toAddBytes: toAdd, toFreeBytes: toFree, fit: fit)
    }
}

/// How `CapacityBarView` sizes the parts of its bar. Here, not in the view,
/// so it can be tested.
enum CapacityBarLayout {

    /// Each part's width in proportion to its bytes, so the parts and the
    /// gaps between them fill `width` exactly. Tiny parts stay visible as a
    /// 2-point sliver; what that adds comes off the widest part (it used to
    /// push the last part, Free, out past the bar's right end).
    static func widths(of bytes: [Int64], in width: Double, spacing: Double) -> [Double] {
        guard !bytes.isEmpty else { return [] }
        let available = max(0, width - spacing * Double(bytes.count - 1))
        let total = Double(max(1, bytes.reduce(0, +)))
        var widths = bytes.map { max(2, available * Double($0) / total) }
        let excess = widths.reduce(0, +) - available
        if excess > 0, let widest = widths.indices.max(by: { widths[$0] < widths[$1] }) {
            widths[widest] = max(2, widths[widest] - excess)
        }
        return widths
    }
}
