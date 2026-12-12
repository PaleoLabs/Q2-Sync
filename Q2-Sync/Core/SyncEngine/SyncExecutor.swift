//
//  SyncExecutor.swift
//  Q2-Sync › Core › SyncEngine
//
//  PURPOSE
//  Applies a confirmed `SyncPlan` to the card: removes, moves, adopts and
//  copies, reporting progress, honouring Cancel, keeping the manifest up
//  to date, and logging every change.
//
//  HOW IT FITS
//      SyncCoordinator (App) ──run──▶ SyncExecutor ──▶ CardFileSystem ──▶ PathGuard
//                                          │
//                                          └──▶ SyncLog, SyncManifest
//
//  ORDER OF WORK
//  1. Clear leftover temp files from any interrupted sync.
//  2. Removals first (to free space), to the card's trash or deleted.
//  3. Adoptions (record identical files already on the card).
//  4. Moves (renames for retagged songs).
//  5. Copies (new and changed songs).
//  5b. Audiobooks (Q2 Pod): removals, adoptions, then copies.
//  5c. Podcasts (Q2 Pod): removals (emptied show folders go too), then copies.
//  5d. Photos (Q2 Pod): removals (emptied album folders go too), then each
//      photo is read from the Photos library, made into a JPEG
//      (`PhotoImage`) and written.
//  6. Album covers: Q2 Sync's covers are removed if covers were turned
//     off, or if their folder has no songs left (so the folder can go);
//     then new covers are written.
//  7. Playlists.
//  The manifest is saved every 25 operations and at the end, so stopping
//  at any point leaves an accurate record.
//
//  ERRORS
//  A problem with one song (e.g. an unreadable Mac file) is recorded and the
//  sync continues. Anything that suggests a wider problem (the path guard
//  refusing, the card filling up or disappearing) stops the sync at once.
//

import Foundation

/// Live progress for the UI.
struct SyncProgress: Sendable, Equatable {
    var completedOperations = 0
    var totalOperations = 0
    /// The operations the progress line counts as items: songs, books,
    /// episodes and photos removed, renamed, recorded or copied, and files
    /// only on the card. Leaves out covers (named on their own, "then 3
    /// covers") and playlists, which come last, so the count matches the
    /// preview's (#115).
    var itemsTotal = 0
    /// Items done so far: `completedOperations`, as items all come first.
    var itemsDone: Int { min(completedOperations, itemsTotal) }
    var bytesCopied: UInt64 = 0
    var totalBytes: UInt64 = 0
    /// `true` when `totalBytes` includes photos, whose size is only known
    /// once each is made, so it's an estimate ("of about 67.3 MB").
    var totalBytesIsEstimate = false
    /// What's happening now, e.g. "Copying “Hello”".
    var currentItem = ""
    /// Album covers to write, and written (or skipped) so far.
    var coversTotal = 0
    var coversDone = 0
    /// `true` during the album-cover step, which has its own progress bar
    /// and time estimate (covers aren't counted in bytes).
    var isAddingCovers = false
    /// Files to remove before copying (card-only deletes and songs no
    /// longer synced), and removed (or skipped) so far.
    var removalsTotal = 0
    var removalsDone = 0
    /// `true` during the removal step, which, like covers, has its own
    /// progress bar and time estimate: removals copy no bytes (#62).
    var isRemoving = false
    /// Covers to remove (turned off, or their folder has no synced song,
    /// book or episode left), and removed (or skipped) so far. Their own
    /// step, with its own bar and count, so the window doesn't sit at a
    /// full bar while many go (#178).
    var coverRemovalsTotal = 0
    var coverRemovalsDone = 0
    var isRemovingCovers = false

    /// 0…1, weighted by bytes when there's copying to do. During the
    /// removal, cover-removal or album-cover step, how far through that step.
    var fractionComplete: Double {
        if isRemoving && removalsTotal > 0 { return min(1, Double(removalsDone) / Double(removalsTotal)) }
        if isRemovingCovers && coverRemovalsTotal > 0 {
            return min(1, Double(coverRemovalsDone) / Double(coverRemovalsTotal))
        }
        if isAddingCovers && coversTotal > 0 { return min(1, Double(coversDone) / Double(coversTotal)) }
        if totalBytes > 0 { return min(1, Double(bytesCopied) / Double(totalBytes)) }
        return totalOperations == 0 ? 1 : Double(completedOperations) / Double(totalOperations)
    }
}

/// What a finished (or stopped) sync did.
struct SyncReport: Sendable, Equatable {
    var added = 0
    var updated = 0
    var moved = 0
    var removed = 0
    var adopted = 0
    var copyBackDuplicates = 0
    var cardOnlyRemoved = 0
    var cardOnlyMovedToMac = 0
    var playlistsWritten = 0
    var playlistsUnchanged = 0
    var playlistsRemoved = 0
    /// Playlists in the import folder for the Q2 to import after this sync.
    var playlistsToImport = 0
    /// Unchanged playlists taken out of the import folder (already imported).
    var playlistsTakenOut = 0
    var coversWritten = 0
    var coversRemoved = 0
    /// Of those, music album covers written or removed: only these change
    /// Cover Flow, so only these need it refreshed on the Q2 (#114). Book
    /// and show covers don't.
    var albumCoversChanged = 0
    /// Audiobooks copied (added or updated) and removed, counted by book.
    var audiobooksCopied = 0
    var audiobooksRemoved = 0
    /// Chosen audiobooks that couldn't be copied (protected, not downloaded…).
    var skippedAudiobooks: [Audiobook] = []
    /// Podcast episodes copied (added or updated) and removed.
    var podcastEpisodesCopied = 0
    var podcastEpisodesRemoved = 0
    /// Episodes of chosen shows that couldn't be copied (video, protected).
    var skippedPodcastEpisodes: [PodcastEpisode] = []
    /// Photos written (added or updated) and removed.
    var photosCopied = 0
    var photosRemoved = 0
    /// Planned photos the Photos library couldn't supply (deleted since,
    /// not downloaded from iCloud…): left for the next sync, not errors.
    var photosNotRead = 0
    /// Songs left out of playlists because they aren't on the card.
    var playlistSongsMissing = 0
    var skipped: [Track] = []
    /// Per-song problems, e.g. "Music/A/B/01 X.mp3: file couldn't be read".
    var errors: [String] = []
    /// Set if the whole sync was stopped by a serious problem.
    var abortReason: String?
    var wasCancelled = false
    var bytesCopied: UInt64 = 0
    var duration: Duration = .zero
    var logURL: URL?

    /// `true` only if everything planned was done without any error.
    var succeeded: Bool { errors.isEmpty && ranToEnd }

    /// `true` if the sync went through the whole plan: not stopped by a
    /// serious problem and not cancelled. Per-file errors don't count, so a
    /// first sync with one bad file still counts as the card's first sync.
    var ranToEnd: Bool { abortReason == nil && !wasCancelled }
}

/// The user's choices from the preview sheet.
struct SyncOptions: Sendable, Equatable {
    /// Apply the planned removals at all.
    var applyRemovals = false
    /// The user confirmed a removal above the 20% threshold.
    var largeRemovalConfirmed = false
    /// The user says they ran Import on the Q2 after the previous sync, so
    /// unchanged playlists can be taken out of the import folder. Off,
    /// they stay (Q2 Sync can't see whether an import happened).
    var playlistsWereImported = false
    /// What to do with each card-only file (missing = leave). The preview
    /// derives it from `cardOnlyChoices` (`setCardOnlyChoices`).
    var cardOnlyActions: [CardPath: CardOnlyAction] = [:]
    /// The choices the preview shows: one per group, or per file.
    var cardOnlyChoices = CardOnlyChoices()

    /// Changes the card-only choices and recomputes `cardOnlyActions`.
    mutating func setCardOnlyChoices(_ choices: CardOnlyChoices, items: [CardOnlyItem]) {
        cardOnlyChoices = choices
        cardOnlyActions = choices.actions(for: items)
    }
}

/// Applies sync plans to the card.
struct SyncExecutor: Sendable {

    let fileSystem: CardFileSystem
    let deviceName: String
    /// Copies card-only files to the Mac. `nil` refuses copy-backs.
    var recoveryCopier: RecoveryCopier?
    /// Reads album artwork from the library. `nil` writes no covers.
    var artwork: (any AlbumArtworkProviding)?
    /// Reads photos from the Photos library. `nil` writes no photos (the
    /// planned ones count as not read).
    var photoRenderer: (any PhotoRendering)?
    /// Where logs go (tests pass a temp folder).
    var logsDirectory: URL = SyncLog.logsDirectory

    /// Save the manifest at most this often during a sync.
    static let manifestSaveInterval: Duration = .seconds(30)

    /// Applies a plan.
    ///
    /// `@concurrent` runs this on a background thread; the long copy loop
    /// never blocks the UI. Cancel by cancelling the calling `Task`.
    ///
    /// - Parameters:
    ///   - plan: The plan the user confirmed.
    ///   - manifest: The card's current manifest.
    ///   - options: The user's choices about removals.
    ///   - onProgress: Called (from a background thread) with progress,
    ///     at most ~10 times a second.
    /// - Returns: A report of what happened.
    /// - Side effects: Changes files on the card (through the PathGuard),
    ///   saves the manifest on the card, writes a log on the Mac.
    @concurrent
    func run(plan: SyncPlan, manifest: SyncManifest, options: SyncOptions,
             onProgress: @escaping @Sendable (SyncProgress) -> Void) async -> SyncReport {
        let clock = ContinuousClock()
        let started = clock.now
        let log = SyncLog(title: "Sync", deviceName: deviceName, directory: logsDirectory)
        var manifest = manifest
        var report = SyncReport(skippedAudiobooks: plan.audiobooks.skipped, skipped: plan.skipped,
                                logURL: log.fileURL)

        // Defence in depth: removals above the threshold need confirmation,
        // whatever the UI did. This covers planned removals AND card-only
        // files set to move to the Mac or delete.
        let removalsAllowed = plan.removalsAllowed(options: options)
        let removals = (options.applyRemovals && removalsAllowed) ? plan.removals : []
        // Audiobook files: replaced parts of wanted books always go; books
        // no longer wanted only with the same choice and limit as songs.
        let audiobookRemovals = plan.audiobooks.replacedFiles
            + ((options.applyRemovals && removalsAllowed) ? plan.audiobooks.bookRemovals : [])
        // Podcast episodes: only with the same choice and limit as songs.
        let podcastRemovals = (options.applyRemovals && removalsAllowed) ? plan.podcasts.removals : []
        // Photos: the same.
        let photoRemovals = (options.applyRemovals && removalsAllowed) ? plan.photos.removals : []
        report.skippedPodcastEpisodes = plan.podcasts.skipped
        let cardOnlyCopies = plan.cardOnly.filter { options.cardOnlyActions[$0.path] == .moveToMac }
        let cardOnlyRemovals = removalsAllowed
            ? plan.cardOnly.filter { options.cardOnlyActions[$0.path]?.removesFromCard == true } : []
        if !removalsAllowed {
            log.write("NOTE  Removals skipped: they exceed 20% and weren't confirmed.")
        }

        let playlistPlan = plan.playlistPlan
        let items = cardOnlyCopies.count + cardOnlyRemovals.count + removals.count + plan.adoptions.count
            + plan.moves.count + plan.copies.count
            + audiobookRemovals.count + plan.audiobooks.copies.count
            + podcastRemovals.count + plan.podcasts.copies.count
            + photoRemovals.count + plan.photos.copies.count
        var progress = SyncProgress(
            totalOperations: items
                + playlistPlan.writes.count + playlistPlan.leavingImport.count + playlistPlan.removals.count
                + plan.coverWrites.count
                + plan.coverRemovals.count,
            itemsTotal: items,
            totalBytes: plan.allBytesToCopy,
            totalBytesIsEstimate: !plan.photos.copies.isEmpty,
            coversTotal: plan.coverWrites.count,
            removalsTotal: cardOnlyRemovals.count + removals.count)
        var lastReport = clock.now
        /// Sends progress, throttled so the UI isn't flooded.
        func publish(force: Bool = false) {
            if force || clock.now - lastReport > .milliseconds(100) {
                lastReport = clock.now
                onProgress(progress)
            }
        }
        /// Marks one operation done and saves the manifest every 30 seconds.
        /// (Every 25 songs rewrote a multi-megabyte manifest hundreds of
        /// times on a big sync.) It's always saved at the end too, however
        /// the sync ends; after a crash or unplugging, the next sync adopts
        /// songs copied since the last save instead of copying them again.
        var lastManifestSave = clock.now
        func finishOperation() throws {
            progress.completedOperations += 1
            publish(force: true)
            if clock.now - lastManifestSave >= Self.manifestSaveInterval {
                try manifest.save(to: fileSystem)
                lastManifestSave = clock.now
            }
        }

        fileSystem.cleanTempFolder()
        // Files set to "Move to Mac" whose copy worked (or was already
        // there); only these are deleted from the card.
        var movedToMac = Set<CardPath>()
        // Paths (`caseKey`) this sync deleted, so songs given a " (2)" name
        // because of them get their plain name back (issue #152).
        var freedKeys = Set<String>()
        // Songs synced earlier that left the library and that the user chose
        // to leave stay recorded in the manifest, so they're offered again.

        do {
            // 1a. Copy card-only files to the Mac first, before anything
            //     could remove them.
            for item in cardOnlyCopies {
                try Task.checkCancellation()
                progress.currentItem = "Copying “\(item.displayName)” to your Mac"
                publish(force: true)
                if item.isInLibrary {
                    log.write("COPY BACK SKIPPED  \(item.path): already in your library")
                } else if let copier = recoveryCopier {
                    do {
                        switch try copier.copyBack(source: fileSystem.urlForReading(item.path), cardPath: item.path) {
                        case .copied(let url):
                            movedToMac.insert(item.path)
                            log.write("COPY BACK  \(item.path)  →  \(url.path)")
                        case .duplicate(let url):
                            report.copyBackDuplicates += 1
                            movedToMac.insert(item.path)
                            log.write("COPY BACK SKIPPED  \(item.path): identical file already at \(url.path)")
                        }
                    } catch let error where Self.isPerSongError(error) {
                        record(error, path: item.path, in: &report, log: log)
                    }
                } else {
                    record(RecoveryError.destinationRefused("(no recovery folder)"), path: item.path, in: &report, log: log)
                }
                try finishOperation()
            }

            // 1b. Card-only files the user chose to delete, or to move to the
            //     Mac (deleted only once their copy is safely on the Mac).
            //     With step 2, this is the removal step (own bar and estimate).
            progress.isRemoving = progress.removalsTotal > 0
            for item in cardOnlyRemovals {
                try Task.checkCancellation()
                progress.currentItem = "Removing “\(item.displayName)”"
                publish()
                let isMove = options.cardOnlyActions[item.path] == .moveToMac
                if isMove && !movedToMac.contains(item.path) {
                    log.write("MOVE SKIPPED  \(item.path): not copied to the Mac, so left on the card")
                    progress.removalsDone += 1
                    try finishOperation()
                    continue
                }
                do {
                    try fileSystem.removeFile(item.path, confirmedByUser: true)
                    if isMove {
                        report.cardOnlyMovedToMac += 1
                        log.write("MOVE TO MAC (card-only)  \(item.path)")
                    } else {
                        report.cardOnlyRemoved += 1
                        log.write("DELETE (card-only)  \(item.path)")
                    }
                    if case .removedFromLibrary(let trackID) = item.origin { manifest.entries[trackID] = nil }
                    freedKeys.insert(CardLayout.caseKey(item.path))
                    fileSystem.removeEmptyFolders(above: item.path)
                } catch let error where Self.isPerSongError(error) {
                    record(error, path: item.path, in: &report, log: log)
                }
                progress.removalsDone += 1
                try finishOperation()
            }

            // 2. Removals.
            for removal in removals {
                try Task.checkCancellation()
                progress.currentItem = "Removing “\(removal.entry.title)”"
                publish()
                do {
                    try fileSystem.removeFile(removal.entry.path)
                    report.removed += 1
                    log.write("REMOVE  \(removal.entry.path)")
                    manifest.entries[removal.trackID] = nil
                    freedKeys.insert(CardLayout.caseKey(removal.entry.path))
                    fileSystem.removeEmptyFolders(above: removal.entry.path)
                } catch let error where Self.isPerSongError(error) {
                    record(error, path: removal.entry.path, in: &report, log: log)
                }
                progress.removalsDone += 1
                try finishOperation()
            }
            if progress.isRemoving {
                progress.isRemoving = false
                publish(force: true)
            }
            for id in plan.forgottenEntries { manifest.entries[id] = nil }

            // Plain names freed above. Checked on the card again right
            // before use: a copy replaces whatever is at its destination,
            // so a file still there (a delete that found nothing under that
            // spelling) keeps the song's " (2)" name.
            let reclaimed = plan.reclaimedNames(freed: freedKeys)
            func finalPath(_ id: PersistentID, planned: CardPath) -> CardPath {
                guard let plain = reclaimed[id] else { return planned }
                guard !fileSystem.fileExists(at: plain) else {
                    log.write("NAME KEPT  \(planned): a file is still at \(plain)")
                    return planned
                }
                return plain
            }

            // 3. Adoptions.
            for adoption in plan.adoptions {
                manifest.entries[adoption.track.id] = Self.entry(for: adoption.track, path: adoption.path,
                                                                 cardSize: adoption.size)
                report.adopted += 1
                log.write("ADOPT  \(adoption.path)")
                try finishOperation()
            }

            // 4. Moves.
            for move in plan.moves {
                try Task.checkCancellation()
                progress.currentItem = "Renaming “\(move.track.title)”"
                publish()
                let to = finalPath(move.track.id, planned: move.to)
                do {
                    try fileSystem.move(move.from, to: to)
                    manifest.entries[move.track.id]?.path = to
                    fileSystem.removeEmptyFolders(above: move.from)
                    report.moved += 1
                    log.write("MOVE  \(move.from)  →  \(to)")
                } catch let error where Self.isPerSongError(error) {
                    record(error, path: move.from, in: &report, log: log)
                }
                try finishOperation()
            }

            // 5. Copies.
            for copy in plan.copies {
                try Task.checkCancellation()
                progress.currentItem = "Copying “\(copy.track.title)”"
                publish(force: true)
                guard let source = copy.track.fileURL else { continue }
                let destination = finalPath(copy.track.id, planned: copy.destination)
                do {
                    let size = try fileSystem.copyFromMac(source: source, to: destination) { bytes in
                        progress.bytesCopied += UInt64(bytes)
                        report.bytesCopied += UInt64(bytes)
                        publish()
                    }
                    manifest.entries[copy.track.id] = Self.entry(for: copy.track, path: destination, cardSize: size)
                    if let obsolete = copy.obsoletePath,
                       CardLayout.caseKey(obsolete) != CardLayout.caseKey(destination) {
                        try? fileSystem.removeFile(obsolete)
                        fileSystem.removeEmptyFolders(above: obsolete)
                    }
                    if copy.kind == .add { report.added += 1 } else { report.updated += 1 }
                    log.write("\(copy.kind == .add ? "ADD" : "UPDATE")  \(destination)  (\(SyncLog.size(size)))")
                } catch let error where Self.isPerSongError(error) {
                    record(error, path: destination, in: &report, log: log)
                }
                try finishOperation()
            }
            // 5b. Audiobooks: removals, adoptions, then copies.
            var books = manifest.audiobooks ?? [:]
            var removedBooks = Set<String>()
            for removal in audiobookRemovals {
                try Task.checkCancellation()
                progress.currentItem = "Removing “\(removal.bookTitle)”"
                publish()
                do {
                    try fileSystem.removeFile(removal.path)
                    log.write("REMOVE AUDIOBOOK FILE  \(removal.path)")
                    let key = CardLayout.caseKey(removal.path)
                    books[removal.bookID]?.files.removeAll { CardLayout.caseKey($0.path) == key }
                    if books[removal.bookID]?.files.isEmpty == true {
                        books[removal.bookID] = nil
                        if !removal.isReplaced { removedBooks.insert(removal.bookID) }
                    }
                    fileSystem.removeEmptyFolders(above: removal.path)
                } catch let error where Self.isPerSongError(error) {
                    record(error, path: removal.path, in: &report, log: log)
                }
                manifest.audiobooks = books
                try finishOperation()
            }
            report.audiobooksRemoved = removedBooks.count
            for id in plan.audiobooks.forgotten { books[id] = nil }
            for (id, adopted) in plan.audiobooks.adoptions {
                books[id] = adopted
                log.write("ADOPT AUDIOBOOK  \(adopted.folder)")
            }
            manifest.audiobooks = books
            var copiedBooks = Set<String>()
            for copy in plan.audiobooks.copies {
                try Task.checkCancellation()
                progress.currentItem = "Copying “\(copy.bookTitle)”"
                publish(force: true)
                do {
                    let size = try fileSystem.copyFromMac(source: copy.source, to: copy.destination) { bytes in
                        progress.bytesCopied += UInt64(bytes)
                        report.bytesCopied += UInt64(bytes)
                        publish()
                    }
                    var book = books[copy.bookID]
                        ?? AudiobookRecord(folder: copy.folder, title: copy.bookTitle, files: [])
                    book.title = copy.bookTitle
                    let key = CardLayout.caseKey(copy.destination)
                    book.files.removeAll { CardLayout.caseKey($0.path) == key }
                    book.files.append(AudiobookFileRecord(path: copy.destination, sourceSize: copy.sourceSize,
                                                          cardSize: size, syncedAt: .now))
                    books[copy.bookID] = book
                    manifest.audiobooks = books
                    copiedBooks.insert(copy.bookID)
                    log.write("\(copy.kind == .add ? "ADD" : "UPDATE") AUDIOBOOK  \(copy.destination)  (\(SyncLog.size(size)))")
                } catch let error where Self.isPerSongError(error) {
                    record(error, path: copy.destination, in: &report, log: log)
                }
                try finishOperation()
            }
            report.audiobooksCopied = copiedBooks.count

            // 5c. Podcasts: removals, forgotten records, then copies. Only
            //     files recorded in the manifest are ever touched.
            var episodes = manifest.podcasts ?? [:]
            for removal in podcastRemovals {
                try Task.checkCancellation()
                progress.currentItem = "Removing “\(removal.title)”"
                publish()
                do {
                    try fileSystem.removeFile(removal.path)
                    log.write("REMOVE PODCAST EPISODE  \(removal.path)")
                    episodes[removal.episodeID] = nil
                    report.podcastEpisodesRemoved += 1
                    fileSystem.removeEmptyFolders(above: removal.path)
                } catch let error where Self.isPerSongError(error) {
                    record(error, path: removal.path, in: &report, log: log)
                }
                manifest.podcasts = episodes
                try finishOperation()
            }
            for id in plan.podcasts.forgotten { episodes[id] = nil }
            manifest.podcasts = episodes
            for copy in plan.podcasts.copies {
                try Task.checkCancellation()
                progress.currentItem = "Copying “\(copy.title)”"
                publish(force: true)
                do {
                    let size = try fileSystem.copyFromMac(source: copy.source, to: copy.destination) { bytes in
                        progress.bytesCopied += UInt64(bytes)
                        report.bytesCopied += UInt64(bytes)
                        publish()
                    }
                    episodes[copy.episodeID] = PodcastEpisodeRecord(
                        path: copy.destination, showID: copy.showID, showTitle: copy.showTitle, title: copy.title,
                        sourceSize: copy.sourceSize, cardSize: size, syncedAt: .now)
                    manifest.podcasts = episodes
                    report.podcastEpisodesCopied += 1
                    log.write("\(copy.kind == .add ? "ADD" : "UPDATE") PODCAST EPISODE  \(copy.destination)  (\(SyncLog.size(size)))")
                } catch let error where Self.isPerSongError(error) {
                    record(error, path: copy.destination, in: &report, log: log)
                }
                try finishOperation()
            }

            // 5d. Photos: removals, forgotten records, then copies. Only
            //     files recorded in the manifest are ever replaced or
            //     removed; new photos were given free names when planned.
            var photos = manifest.photos ?? [:]
            for removal in photoRemovals {
                try Task.checkCancellation()
                progress.currentItem = "Removing photos"
                publish()
                do {
                    try fileSystem.removeFile(removal.path)
                    fileSystem.removeAppleDoubleCompanion(of: removal.path)
                    log.write("REMOVE PHOTO  \(removal.path)")
                    photos[removal.key] = nil
                    report.photosRemoved += 1
                    fileSystem.removeEmptyFolders(above: removal.path)
                } catch let error where Self.isPerSongError(error) {
                    record(error, path: removal.path, in: &report, log: log)
                }
                manifest.photos = photos
                try finishOperation()
            }
            for key in plan.photos.forgotten { photos[key] = nil }
            manifest.photos = photos
            for copy in plan.photos.copies {
                try Task.checkCancellation()
                progress.currentItem = "Copying photos"
                publish()
                // A pool per photo: the original, the decoded image and
                // the JPEG are freed as we go (thousands of photos).
                try autoreleasepool {
                    defer {
                        // The bar moves by the estimate the total was made of.
                        progress.bytesCopied += copy.estimatedSize
                    }
                    guard let content = photoRenderer?.content(for: copy.assetID),
                          let jpeg = PhotoImage.makeJPEG(from: content) else {
                        report.photosNotRead += 1
                        log.write("NOTE  Photo not read from the Photos library, left for the next sync: \(copy.destination)")
                        try finishOperation()
                        return
                    }
                    do {
                        try fileSystem.writeAtomically(jpeg, to: copy.destination)
                        fileSystem.removeAppleDoubleCompanion(of: copy.destination)
                        let size = UInt64(jpeg.count)
                        photos[copy.key] = PhotoRecord(path: copy.destination, assetID: copy.assetID,
                                                       albumID: copy.albumID, albumTitle: copy.albumTitle,
                                                       modified: copy.modified, fullResolution: false,
                                                       cardSize: size, syncedAt: .now)
                        manifest.photos = photos
                        report.photosCopied += 1
                        report.bytesCopied += size
                        log.write("\(copy.kind == .add ? "ADD" : "UPDATE") PHOTO  \(copy.destination)  (\(SyncLog.size(size)))")
                    } catch let error where Self.isPerSongError(error) {
                        record(error, path: copy.destination, in: &report, log: log)
                    }
                    try finishOperation()
                }
            }

            // 6. Covers (albums, books, shows). First remove Q2 Sync's
            //    covers from folders with no managed song, book or episode
            //    left (so the empty folder can go), then write the planned
            //    covers into folders that still hold one.
            let songFolders = Set(manifest.entries.values.map { Self.folderKey($0.path) })
                .union((manifest.audiobooks ?? [:]).values.map { CardLayout.caseKey($0.folder) })
                .union((manifest.podcasts ?? [:]).values.map { Self.folderKey($0.path) })
            let turnedOff = Set(plan.coverRemovals)
            let coversToRemove = (manifest.albumCovers ?? [:]).keys
                .filter { turnedOff.contains($0) || !songFolders.contains(Self.folderKey($0)) }
                .sorted { SortKey.compare($0, $1) }
            progress.coverRemovalsTotal = coversToRemove.count
            progress.isRemovingCovers = !coversToRemove.isEmpty
            if progress.isRemovingCovers {
                progress.currentItem = "Removing covers…"
                publish(force: true)
            }
            for path in coversToRemove {
                try Task.checkCancellation()
                defer {
                    progress.coverRemovalsDone += 1
                    // Only planned removals are in the operation total.
                    if turnedOff.contains(path) { try? finishOperation() } else { publish() }
                }
                do {
                    try fileSystem.removeFile(path)
                    fileSystem.removeAppleDoubleCompanion(of: path)
                    manifest.albumCovers?[path] = nil
                    fileSystem.removeEmptyFolders(above: path)
                    report.coversRemoved += 1
                    if isAlbumCover(path) { report.albumCoversChanged += 1 }
                    log.write("REMOVE COVER  \(path)")
                } catch let error where Self.isPerSongError(error) {
                    record(error, path: path, in: &report, log: log)
                }
            }
            progress.isRemovingCovers = false
            progress.isAddingCovers = !plan.coverWrites.isEmpty
            for cover in plan.coverWrites {
                try Task.checkCancellation()
                // A pool per cover: the artwork data, the decoded image
                // and the JPEG are freed as we go, not at the end of the
                // whole loop (thousands of albums would otherwise pile
                // up, as copying did before it got its own pools).
                // A book's picture is read from its file first (async).
                let inManagedFolder = songFolders.contains(Self.folderKey(cover.path))
                var embedded: Data?
                if inManagedFolder, case .embedded(let url) = cover.source {
                    embedded = await EmbeddedArtwork.data(in: url)
                }
                try autoreleasepool {
                if inManagedFolder, let image = Self.coverPicture(cover.source, embedded: embedded, artwork: artwork) {
                    progress.currentItem = "Adding cover for “\(cover.albumName)”"
                    publish()
                    if let jpeg = CoverImage.makeJPEG(from: image) {
                        do {
                            try fileSystem.writeAtomically(jpeg, to: cover.path)
                            fileSystem.removeAppleDoubleCompanion(of: cover.path)
                            if manifest.albumCovers == nil { manifest.albumCovers = [:] }
                            manifest.albumCovers?[cover.path] = SyncManifest.CoverEntry(sourceKey: cover.sourceKey,
                                                                                         writtenAt: .now)
                            report.coversWritten += 1
                            if isAlbumCover(cover.path) { report.albumCoversChanged += 1 }
                            log.write("COVER  \(cover.path)  (\(SyncLog.size(UInt64(jpeg.count))))")
                        } catch let error where Self.isPerSongError(error) {
                            record(error, path: cover.path, in: &report, log: log)
                        }
                    } else {
                        log.write("NOTE  No usable artwork for \(cover.albumName)")
                    }
                } else if inManagedFolder {
                    log.write("NOTE  No artwork found for \(cover.albumName)")
                }
                progress.coversDone += 1
                try finishOperation()
                }
            }
            progress.isAddingCovers = false

            // 7. Playlists, last, so they list exactly the songs now on the card.
            for removal in playlistPlan.removals {
                try Task.checkCancellation()
                do {
                    try fileSystem.removeFile(removal.path)
                    manifest.playlistFiles[removal.playlistID] = nil
                    report.playlistsRemoved += 1
                    log.write("REMOVE PLAYLIST  \(removal.path)")
                } catch let error where Self.isPerSongError(error) {
                    record(error, path: removal.path, in: &report, log: log)
                }
                try finishOperation()
            }
            for planned in playlistPlan.writes + playlistPlan.leavingImport {
                try Task.checkCancellation()
                progress.currentItem = "Writing playlist “\(planned.playlist.name)”"
                publish(force: true)
                let rendered = PlaylistWriter.render(planned.playlist, entries: manifest.entries,
                                                     tracks: plan.tracksByID, profile: fileSystem.pathGuard.profile)
                report.playlistSongsMissing += rendered.missingCount
                do {
                    let existing = try? Data(contentsOf: fileSystem.urlForReading(planned.path))
                    let id = planned.playlist.id
                    let upForImport = !playlistPlan.onlyChangedForImport
                        || PlaylistImportRule.needsImport(rendered.data, previousDigest: manifest.playlistDigests?[id],
                                                          fileOnCard: existing, reimportAll: playlistPlan.reimportAll)
                    if manifest.playlistDigests == nil { manifest.playlistDigests = [:] }
                    if !upForImport {
                        // Unchanged, and the user says they imported it after
                        // an earlier sync: take it out so the Q2's Import
                        // doesn't read it again. Without their word, leave it.
                        if options.playlistsWereImported, existing != nil, manifest.playlistFiles[id] == planned.path {
                            try fileSystem.removeFile(planned.path)
                            report.playlistsTakenOut += 1
                            log.write("TAKE OUT OF IMPORT  \(planned.path)  (unchanged, already imported)")
                        } else {
                            report.playlistsUnchanged += 1
                        }
                        manifest.playlistDigests?[id] = PlaylistImportRule.digest(rendered.data)
                    } else if existing == rendered.data {
                        // Skip the write: the file already has exactly these bytes.
                        report.playlistsUnchanged += 1
                        if playlistPlan.onlyChangedForImport { report.playlistsToImport += 1 }
                        manifest.playlistDigests?[id] = PlaylistImportRule.digest(rendered.data)
                    } else {
                        try fileSystem.writeAtomically(rendered.data, to: planned.path)
                        fileSystem.removeAppleDoubleCompanion(of: planned.path)
                        report.playlistsWritten += 1
                        report.playlistsToImport += 1
                        manifest.playlistDigests?[id] = PlaylistImportRule.digest(rendered.data)
                        log.write("PLAYLIST  \(planned.path)  (\(rendered.songCount) songs"
                            + (rendered.missingCount > 0 ? ", \(rendered.missingCount) not on card)" : ")"))
                    }
                    manifest.playlistFiles[planned.playlist.id] = planned.path
                } catch let error where Self.isPerSongError(error) {
                    record(error, path: planned.path, in: &report, log: log)
                }
                try finishOperation()
            }
        } catch is CancellationError {
            report.wasCancelled = true
            log.write("CANCELLED by the user.")
        } catch {
            report.abortReason = error.localizedDescription
            log.write("STOPPED  \(error.localizedDescription)")
        }

        // Tidy up `._` files in Music/ and the playlist folder: next to our
        // songs, next to music copied in Finder, and ones whose song is gone.
        // Each must prove it's macOS metadata (see `checkStrayAppleDouble`).
        let sweep = fileSystem.removeStrayAppleDoubleFiles()
        if sweep.removed > 0 {
            log.write("TIDY  Removed \(sweep.removed) macOS “._” files")
        }
        // Log the first few failures with their reason (not a sync error:
        // the songs themselves are fine).
        let failures = sweep.failures
        for reason in failures.prefix(3) { log.write("NOTE  Couldn't remove a “._” file: \(reason)") }
        if failures.count > 3 { log.write("NOTE  …and \(failures.count - 3) more “._” files") }

        // Always save the manifest, whatever happened above.
        do {
            try manifest.save(to: fileSystem)
        } catch {
            report.errors.append("Couldn't save Q2 Sync's record of the card: \(error.localizedDescription)")
            log.write("ERROR  Manifest not saved: \(error.localizedDescription)")
        }
        fileSystem.cleanTempFolder()

        report.duration = clock.now - started
        log.write(String(repeating: "-", count: 72))
        log.write("Added \(report.added), updated \(report.updated), moved \(report.moved), "
            + "removed \(report.removed), adopted \(report.adopted), "
            + "card-only moved to Mac \(report.cardOnlyMovedToMac) / deleted \(report.cardOnlyRemoved), "
            + "playlists written \(report.playlistsWritten) / unchanged \(report.playlistsUnchanged) / removed \(report.playlistsRemoved), "
            + "covers written \(report.coversWritten) / removed \(report.coversRemoved), "
            + (plan.photos.isEmpty ? "" : "photos written \(report.photosCopied) / removed \(report.photosRemoved)"
               + " / not read \(report.photosNotRead), ")
            + "skipped \(report.skipped.count), errors \(report.errors.count). "
            + "Copied \(SyncLog.size(report.bytesCopied)) in \(report.duration.formatted(.units(allowed: [.minutes, .seconds])))")
        onProgress(progress)
        return report
    }

    // MARK: - Helpers

    /// `true` for a music album's cover, `false` for a book's or a show's
    /// (in the profile's audiobooks or podcasts folder).
    private func isAlbumCover(_ path: CardPath) -> Bool {
        let profile = fileSystem.pathGuard.profile
        let top = CardLayout.caseKey(String(path.split(separator: "/").first ?? ""))
        return ![profile.audiobooksFolderName, profile.podcastsFolderName]
            .compactMap { $0 }.contains { CardLayout.caseKey($0) == top }
    }

    /// The album folder of a card path, as a case-insensitive key.
    static func folderKey(_ path: CardPath) -> String {
        CardLayout.caseKey((path as NSString).deletingLastPathComponent)
    }

    /// A cover's picture: a song's artwork from Apple Music, a book's
    /// picture already read from its file, or a show's cached image file.
    /// Reading only.
    static func coverPicture(_ source: CoverSource, embedded: Data?,
                             artwork: (any AlbumArtworkProviding)?) -> Data? {
        switch source {
        case .track(let id): return artwork?.artworkData(for: id)
        case .embedded: return embedded
        case .imageFile(let url): return try? Data(contentsOf: url)
        }
    }

    /// A new manifest entry for a copied or adopted track.
    static func entry(for track: Track, path: CardPath, cardSize: UInt64) -> SyncManifest.Entry {
        SyncManifest.Entry(path: path, sourceSize: track.fileSize, sourceModified: track.modifiedDate,
                           cardSize: cardSize, syncedAt: .now, title: track.title,
                           artist: track.artist, album: track.album)
    }

    /// `true` for errors that affect one song only; `false` for errors
    /// that must stop the whole sync.
    static func isPerSongError(_ error: Error) -> Bool {
        if error is CancellationError || error is PathGuard.Violation { return false }
        if let posix = error as? POSIXError, [.ENOSPC, .ENXIO, .ENODEV, .EROFS, .EIO].contains(posix.code) {
            return false
        }
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileWriteOutOfSpaceError { return false }
        if nsError.domain == NSPOSIXErrorDomain,
           [Int(ENOSPC), Int(ENXIO), Int(ENODEV), Int(EROFS), Int(EIO)].contains(nsError.code) {
            return false
        }
        return true
    }

    /// Records a per-song error in the report and log.
    private func record(_ error: Error, path: CardPath, in report: inout SyncReport, log: SyncLog) {
        let message = "\(path): \(error.localizedDescription)"
        report.errors.append(message)
        log.write("ERROR  \(message) [\(Self.errorChain(error))]")
    }

    /// The error's domain and code, then each `NSUnderlyingError`'s, e.g.
    /// "NSCocoaErrorDomain 4 ← NSPOSIXErrorDomain 2". Goes in the sync log,
    /// since `localizedDescription` alone can hide the real reason.
    static func errorChain(_ error: Error) -> String {
        var parts: [String] = []
        var current: NSError? = error as NSError
        while let nsError = current, parts.count < 5 {
            parts.append("\(nsError.domain) \(nsError.code)")
            current = nsError.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return parts.joined(separator: " ← ")
    }
}
