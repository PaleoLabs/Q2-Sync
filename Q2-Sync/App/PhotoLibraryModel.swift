//
//  PhotoLibraryModel.swift
//  Q2-Sync › App
//
//  PURPOSE
//  The Photos library's photos and albums, for the Photos tab, the
//  sidebar's Photos browser and the capacity bar (issue #68). Reads them
//  (read-only) once access to Photos has been allowed.
//
//  HOW IT FITS
//  Owned by `AutoSyncController` with `PhotosAccess`, like
//  `PodcastLibraryModel`. The tab calls `load()` when shown;
//  `SyncCoordinator` reads the library again at each sync through
//  `source`, so a sync never uses an old list.
//

import Foundation
import Observation

@MainActor
@Observable
final class PhotoLibraryModel {

    enum State: Equatable {
        case idle
        case loading
        case loaded(PhotoLibraryContents)
        case failed(String)
    }

    private(set) var state: State = .idle

    /// `true` while the library is being read, including re-reads.
    private(set) var isReading = false

    /// How far a first read has got (photos looked up of those to look
    /// up), while one runs; `nil` otherwise and on quick re-reads.
    private(set) var readProgress: PhotoReadProgress?

    /// The "looks healthy" check from the last read; `nil` until read.
    private(set) var health: LibraryHealth?

    /// How long the last read took, for the sidebar footer.
    private(set) var readDuration: Duration?

    /// Counts finished reads, so views can tell a re-read apart (comparing
    /// whole libraries would be slow).
    private(set) var loadCount = 0

    /// Access to the Photos library.
    let access: PhotosAccess

    init(access: PhotosAccess) {
        self.access = access
    }

    /// The library last read, or `nil`.
    var contents: PhotoLibraryContents? {
        if case .loaded(let contents) = state { return contents }
        return nil
    }

    /// A source reading the Photos library now, or `nil` without access.
    /// It also renders photos for the card (`PhotoRendering`). Call
    /// `access.refresh()` first if the answer may have changed.
    var source: PhotoKitSource? {
        access.isAllowed ? PhotoKitSource() : nil
    }

    /// Reads (or re-reads) the photos and albums.
    func load() async {
        access.refresh() // Access may have changed in System Settings.
        guard let source else {
            state = .idle
            return
        }
        if case .loaded = state {} else { state = .loading }
        isReading = true
        readProgress = nil
        defer {
            isReading = false
            readProgress = nil
        }
        let clock = ContinuousClock()
        let started = clock.now
        let thisRead = loadCount
        do {
            let contents = try await source.loadPhotos { progress in
                Task { @MainActor in self.show(progress, forRead: thisRead) }
            }
            health = source.health()
            readDuration = clock.now - started
            state = .loaded(contents)
        } catch {
            health = nil
            state = .failed(error.localizedDescription)
        }
        loadCount += 1
    }

    /// Shows `progress` if it's for the read still running and further on
    /// than what's shown (updates hop here from PhotoKit's thread and may
    /// arrive late or out of order).
    private func show(_ progress: PhotoReadProgress, forRead read: Int) {
        guard isReading, loadCount == read, progress.done >= (readProgress?.done ?? 0) else { return }
        readProgress = progress
    }

    /// Asks macOS for access to Photos (its privacy prompt, the first
    /// time), then reads the library.
    func allowAccess() async {
        await access.allow()
        await load()
    }
}
