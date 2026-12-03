//
//  LibraryCategoryView.swift
//  Q2-Sync › Views
//
//  PURPOSE
//  Browses one library category (Artists, Albums, Genres or Playlists):
//  a list of groups on the left, the selected group's tracks on the right.
//  It shows the library as it relates to the Q2: what can be copied at all
//  ("12 of 14 can sync") and, from the Mac-side record of the card, what's
//  on the Q2 and what the next sync adds, even while the Q2 is unplugged.
//  The toolbar's search field narrows both panes (see `LibrarySearch`).
//  Read-only; choosing what to sync happens in `DeviceMusicView`.
//
//  HOW IT FITS
//  Shown by `RootView` when a Library row is selected in the sidebar.
//
//  SAFETY
//  Only reads the library snapshot. `RootView` reads the Music library the
//  first time the window shows; the toolbar's Refresh Music Library re-reads it.
//

import SwiftUI

/// The sidebar's library categories.
///
/// `CaseIterable` gives `allCases` to build the sidebar, and
/// `Identifiable` lets SwiftUI tell rows apart.
enum BrowseCategory: String, CaseIterable, Identifiable, Hashable {
    case artists = "Artists"
    case albums = "Albums"
    case genres = "Genres"
    case playlists = "Playlists"

    var id: String { rawValue }

    /// SF Symbol for the sidebar row (the same icons Music uses).
    var symbolName: String {
        switch self {
        case .artists:   return "music.microphone"
        case .albums:    return "square.stack"
        case .genres:    return "guitars"
        case .playlists: return "music.note.list"
        }
    }

    /// Column header for the group list, e.g. "Artist".
    var singularTitle: String {
        switch self {
        case .artists:   return "Artist"
        case .albums:    return "Album"
        case .genres:    return "Genre"
        case .playlists: return "Playlist"
        }
    }

    /// The groups for this category from a snapshot.
    func groups(in snapshot: LibrarySnapshot) -> [TrackGroup] {
        switch self {
        case .artists:   return snapshot.artistGroups
        case .albums:    return snapshot.albumGroups
        case .genres:    return snapshot.genreGroups
        case .playlists: return snapshot.playlistGroups
        }
    }
}

extension FocusedValues {
    /// `true` when the frontmost window shows a view with a Song Info panel
    /// (read by `SongInfoCommands` to enable its menu item).
    @Entry var offersSongInfo: Bool?
}

/// A two-pane browser for one category.
struct LibraryCategoryView: View {

    let library: LibraryModel
    let devices: DeviceMonitor
    let category: BrowseCategory

    /// The selected group's ID.
    @State private var groupID: String?

    /// Song marks, rebuilt when the library, Q2 record or selection changes.
    @State private var marks: LibraryMarks?

    /// Group counts for this category, by group ID (built with `marks`).
    @State private var groupMarks: [String: GroupMarks] = [:]

    /// Width of the group list. `HSplitView` halves the space when it first
    /// appears and ignores the ideal width, so the split is drawn by hand:
    /// it opens at the narrow width, drags like a divider, and is remembered.
    @AppStorage("libraryListWidth") private var listWidth: Double = Self.listWidthRange.lowerBound
    @State private var dragStartWidth: Double?
    /// The group list's width on screen: less than `listWidth` when the
    /// window has no room for that.
    @State private var shownListWidth: Double = Self.listWidthRange.lowerBound

    /// Whether the song inspector is open (remembered across launches).
    @AppStorage("showSongInfo") private var showSongInfo = false

    /// The songs selected in the song table, for the inspector.
    @State private var selectedSongs: [Track] = []

    /// Text typed in the search field.
    @State private var searchText = ""

    /// Whether the cursor is in the search field.
    @FocusState private var isSearchFocused: Bool

    /// The last finished search, or `nil` while the field is empty.
    @State private var found: FoundSongs?

    /// Tells the menus which songs are selected.
    @Environment(AutoSyncController.self) private var autoSync
    private static let listWidthRange: ClosedRange<Double> = 360...560

    // How narrow the two lists get when space is short. With the widest
    // sidebar and inspector they still fit the main window's minimum width
    // (set in `Q2SyncApp`); if not, the whole window's content is clipped on
    // both sides. Change these widths together.
    private static let narrowestListWidth: Double = 240
    private static let narrowestSongsWidth: Double = 220

    /// What the marks depend on; a change rebuilds them. Compared on every
    /// redraw, so it holds the card record's identity (which card, when it
    /// was read, how many songs), not its ~10,000 song IDs: comparing those
    /// on the main thread each redraw made scrolling big lists stutter.
    private struct MarksKey: Equatable {
        var loadCount: Int
        var category: BrowseCategory
        var recordCard: String?
        var recordCheckedAt: Date?
        var recordSongCount: Int?
        var selection: SyncSelection?
    }

    private var marksKey: MarksKey {
        let reference = devices.referenceContents
        return MarksKey(loadCount: library.loadCount, category: category,
                        recordCard: reference?.record.volumeUUID, recordCheckedAt: reference?.record.checkedAt,
                        recordSongCount: reference?.record.trackIDs.count,
                        selection: reference?.device.effectiveSelection)
    }

    var body: some View {
        Group {
            if let snapshot = library.snapshot {
                // A stack that stays put, so the search field is registered
                // once however its contents change.
                ZStack {
                    let results = results(in: found)
                    if let results, results.groups.isEmpty {
                        ContentUnavailableView.search(text: searchText)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        lists(snapshot: snapshot, results: results)
                    }
                }
                // Edit › Find (⌘F) puts the cursor in the search field.
                .onAppear { autoSync.navigation.filterAppeared(.library) }
                .onDisappear { autoSync.navigation.filterDisappeared(.library) }
            } else {
                LibraryNotReadView(library: library)
            }
        }
        .navigationTitle(category.rawValue)
        .navigationSubtitle(comparisonSubtitle)
        .searchable(text: $searchText, placement: .toolbar, prompt: "Search \(category.rawValue) and Songs")
        .searchFocused($isSearchFocused)
        .onChange(of: autoSync.navigation.findRequests) {
            if autoSync.navigation.filterField == .library { isSearchFocused = true }
        }
        .task(id: searchKey) { await search(searchKey) }
        // Enables View › Show Song Info while this view is showing.
        .focusedSceneValue(\.offersSongInfo, true)
        .inspector(isPresented: $showSongInfo) {
            let song = selectedSongs.count == 1 ? selectedSongs.first : nil
            SongInspectorView(track: song, selectedCount: selectedSongs.count,
                              placement: song.flatMap { marks?.placement(of: $0.id) },
                              library: library, oldTagAdvice: devices.oldTagAdvice)
                .inspectorColumnWidth(min: 220, ideal: 260, max: 300)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Toggle(isOn: $showSongInfo) {
                    Label("Song Info", systemImage: "info.circle")
                }
                .labelStyle(.titleAndIcon)
                .help("Show or hide details of the selected song (⌘I)")
            }
        }
        .onChange(of: category) {
            groupID = nil
            searchText = ""
            found = nil
        }
        .onChange(of: groupID) { selectedSongs = [] }
        // For File › Show in Finder.
        .onChange(of: selectedSongs, initial: true) {
            autoSync.navigation.selectedSongFiles = selectedSongs.compactMap(\.fileURL)
        }
        .onDisappear { autoSync.navigation.selectedSongFiles = [] }
        .task(id: marksKey) {
            let reference = devices.referenceContents
            await rebuildMarks(category: category, record: reference?.record,
                               selection: reference?.device.effectiveSelection)
        }
    }

    /// The group list and the selected group's songs.
    ///
    /// - Parameter results: The search's results, or `nil` to show everything.
    private func lists(snapshot: LibrarySnapshot, results: LibrarySearch.Results?) -> some View {
        let groups = results?.groups ?? category.groups(in: snapshot)
        return HStack(spacing: 0) {
            // An AppKit table (see `GroupTableView`), so the marks and
            // counts sit in aligned columns and long lists scroll
            // without building a SwiftUI view per cell.
            let hasQ2 = marks?.hasQ2 ?? false
            // Kind icons only where rows differ in kind: Playlists.
            let rows = groups.map {
                GroupRow(group: $0, marks: groupMarks[$0.id], hasQ2: hasQ2,
                         symbol: category == .playlists ? snapshot.playlist(for: $0)?.symbolName : nil,
                         symbolHelp: category == .playlists ? snapshot.playlist(for: $0)?.kindName : nil)
            }
            GroupTableView(rows: rows, title: category.singularTitle, selection: $groupID,
                           files: { snapshot.tracks(for: $0.trackIDs).compactMap(\.fileURL) })
            // The chosen width, or less if the songs would be left
            // with too little. The priority gives the list its width
            // first.
            .frame(minWidth: Self.narrowestListWidth,
                   maxWidth: listWidth.clamped(to: Self.listWidthRange))
            .layoutPriority(1)
            .onGeometryChange(for: Double.self) { $0.size.width } action: { shownListWidth = $0 }

            splitDivider

            ZStack {
                if let group = groups.first(where: { $0.id == groupID }) {
                    let songIDs = results?.trackIDs(for: group) ?? group.trackIDs
                    TrackTableView(tracks: snapshot.tracks(for: songIDs), marks: marks,
                                   onSelect: { selectedSongs = $0 },
                                   onShowInfo: { showSongInfo = true },
                                   onDoubleClick: { showSongInfo.toggle() })
                } else {
                    ContentUnavailableView("Select an Item", systemImage: "music.note",
                                           description: Text("Choose one on the left to see its songs."))
                }
            }
            // Narrow enough that opening the inspector doesn't need a
            // wider window. The song table scrolls sideways.
            .frame(minWidth: Self.narrowestSongsWidth, maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Search

    /// What a search depends on; a change runs it again.
    private struct SearchKey: Equatable {
        var text: String
        var category: BrowseCategory
        var loadCount: Int
    }

    /// A finished search and the list it was made for.
    private struct FoundSongs {
        var category: BrowseCategory
        var results: LibrarySearch.Results
    }

    private var searchKey: SearchKey {
        SearchKey(text: searchText, category: category, loadCount: library.loadCount)
    }

    /// The results to show. While you type, the previous ones stay until
    /// the new ones are ready; another category's are never shown.
    private func results(in found: FoundSongs?) -> LibrarySearch.Results? {
        found?.category == category ? found?.results : nil
    }

    /// Searches off the main thread, then shows the results.
    private func search(_ key: SearchKey) async {
        guard let snapshot = library.snapshot, let query = LibrarySearch(key.text) else {
            show(nil)
            return
        }
        let category = key.category
        let results = await Task.detached(priority: .userInitiated) {
            query.results(in: category.groups(in: snapshot), of: snapshot,
                          includingSubtitles: category != .playlists)
        }.value
        guard !Task.isCancelled else { return }
        show(FoundSongs(category: category, results: results))
    }

    /// Shows a search's results (`nil`: everything). If that changes the
    /// songs listed on the right, the song table drops its selection without
    /// saying so, so the selection is cleared here too.
    private func show(_ new: FoundSongs?) {
        let changesSongs = shownSongIDs(in: found) != shownSongIDs(in: new)
        found = new
        if changesSongs { selectedSongs = [] }
    }

    /// The songs listed on the right for a set of results.
    private func shownSongIDs(in found: FoundSongs?) -> [PersistentID]? {
        guard let snapshot = library.snapshot, let groupID else { return nil }
        let results = results(in: found)
        let groups = results?.groups ?? category.groups(in: snapshot)
        guard let group = groups.first(where: { $0.id == groupID }) else { return nil }
        return results?.trackIDs(for: group) ?? group.trackIDs
    }

    /// A thin line with a wider grab area that resizes the group list.
    private var splitDivider: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1)
            .padding(.horizontal, 3)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                // Not 0: a click alone mustn't replace the chosen width with
                // the one that fits just now.
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let start = dragStartWidth ?? shownListWidth
                        dragStartWidth = start
                        listWidth = (start + drag.translation.width).clamped(to: Self.listWidthRange)
                    }
                    .onEnded { _ in dragStartWidth = nil }
            )
            .padding(.horizontal, -3)
    }

    /// "Compared with Shanling-Q2 · as of Nov 22, 10:14", or a hint.
    private var comparisonSubtitle: String {
        guard library.snapshot != nil else { return "" }
        guard let reference = devices.referenceContents else {
            return "Connect your Q2 to see what's on it"
        }
        let when = reference.record.checkedAt.formatted(date: .abbreviated, time: .shortened)
        return devices.connected?.device.volumeUUID == reference.device.volumeUUID
            ? "Compared with \(reference.device.name)"
            : "Compared with \(reference.device.name) · as of \(when)"
    }

    /// Rebuilds the marks off the main thread (resolving the selection
    /// walks the whole library), then publishes them.
    private func rebuildMarks(category: BrowseCategory, record: CardContentsRecord?,
                              selection: SyncSelection?) async {
        guard let snapshot = library.snapshot else {
            marks = nil
            groupMarks = [:]
            return
        }
        let built = await Task.detached(priority: .userInitiated) {
            let marks = LibraryMarks(snapshot: snapshot, record: record, selection: selection)
            var counts: [String: GroupMarks] = [:]
            for group in category.groups(in: snapshot) {
                counts[group.id] = marks.marks(for: group.trackIDs)
            }
            return (marks, counts)
        }.value
        guard !Task.isCancelled else { return }
        marks = built.0
        groupMarks = built.1
    }
}

// MARK: - Playlist groups

extension LibrarySnapshot {

    /// Playlists presented as `TrackGroup`s, so the browser can treat them
    /// like artists or albums. Folders are left out (they hold no tracks).
    var playlistGroups: [TrackGroup] {
        memoized("playlistGroups") {
            playlists
                .filter { $0.kind != .folder }
                // No "Smart Playlist" subtitle: the kind icon shows it.
                .map { TrackGroup(id: "playlist:\($0.id)", title: $0.name,
                                  subtitle: nil, trackIDs: $0.trackIDs) }
                .sorted { SortKey.compare($0.title, $1.title) }
        }
    }
}

extension LibrarySnapshot {
    /// The playlist behind a playlist group, for its kind icon (list,
    /// gear for smart) and that icon's help tag.
    func playlist(for group: TrackGroup) -> Playlist? {
        guard group.id.hasPrefix("playlist:") else { return nil }
        // Looked up by ID, built once per snapshot (rows redraw often).
        let byID: [String: Playlist] = memoized("playlistsByGroupID") {
            Dictionary(playlists.map { ("playlist:\($0.id)", $0) }, uniquingKeysWith: { first, _ in first })
        }
        return byID[group.id]
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
