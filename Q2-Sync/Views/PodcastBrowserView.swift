//
//  PodcastBrowserView.swift
//  Q2-Sync › Views
//
//  PURPOSE
//  The sidebar's Podcasts › Episodes page: the shows on the left (All
//  Episodes first), the chosen show's downloaded episodes on the right
//  (title, date, played, size; the show too under All Episodes) and where
//  each stands with the Q2: on it, copied at the next sync, not chosen, or
//  why it can't sync. From the Mac-side record of the card, so it works
//  while the Q2 is unplugged. The toolbar's search field narrows both
//  lists; Episode Info (⌘I) shows the selected episode's details.
//  Read-only; choosing shows happens on the Q2's Podcasts tab.
//
//  HOW IT FITS
//  Shown by `RootView` when Episodes is selected. The sidebar section
//  shows while any Q2 syncs podcasts (#70). Built like the Music browser
//  (CODE_GUIDE, Views): `GroupTableView` on the left, `MediaTableView` on
//  the right, marks kept in `PodcastBrowserCache`.
//

import AppKit
import SwiftUI

extension FocusedValues {
    /// `true` when the frontmost window shows the Episodes browser (read by
    /// `SongInfoCommands` to offer Show Episode Info).
    @Entry var offersEpisodeInfo: Bool?
}

/// Browses the Podcasts app's downloaded episodes against the Q2.
struct PodcastBrowserView: View {

    let devices: DeviceMonitor

    @Environment(AutoSyncController.self) private var autoSync

    /// The show shown on the right (All Episodes to start with).
    @State private var groupID: String? = PodcastBrowserCache.allID

    /// The selected episodes.
    @State private var selection: Set<PodcastEpisode.ID> = []

    /// The marks and lookups, kept between clicks (see `PodcastBrowserCache`).
    @State private var cache = PodcastBrowserCache()

    /// Whether the episode inspector is open (remembered across launches).
    @AppStorage("showEpisodeInfo") private var showEpisodeInfo = false

    @State private var searchText = ""
    @FocusState private var isSearchFocused: Bool
    @State private var accessProblem: String?

    private var model: PodcastLibraryModel { autoSync.podcasts }

    /// The marks against the Q2 compared with, and the lookups the lists
    /// need, worked out once per read, Q2 record or settings change.
    private var data: PodcastBrowserCache.Values {
        let reference = devices.referenceContents
        let settings = reference?.device.effectivePodcasts
        let key = PodcastBrowserCache.Key(libraryLoad: model.loadCount, device: reference?.device.volumeUUID,
                                          checkedAt: reference?.record.checkedAt,
                                          onQ2Count: reference?.record.podcastEpisodeIDs?.count, settings: settings)
        return cache.data(for: key) {
            PodcastBrowserCache.Values(shows: model.shows, record: reference?.record, selection: settings)
        }
    }

    var body: some View {
        Group {
            switch model.access.status {
            case .notAllowed:
                allowView(message: "Q2 Sync syncs the episodes the Podcasts app has downloaded. To list them, allow Q2 Sync to read the Podcasts app's folder. It only reads it, and never changes your podcasts.")
            case .unavailable(let message):
                allowView(message: message)
            case .allowed:
                content
            }
        }
        .navigationTitle("Episodes")
        .navigationSubtitle(comparisonSubtitle)
        .searchable(text: $searchText, placement: .toolbar, prompt: "Search Podcasts")
        .searchFocused($isSearchFocused)
        // Edit › Find (⌘F) puts the cursor in the search field.
        .onAppear { autoSync.navigation.filterAppeared(.library) }
        .onDisappear { autoSync.navigation.filterDisappeared(.library) }
        .onChange(of: autoSync.navigation.findRequests) {
            if autoSync.navigation.filterField == .library { isSearchFocused = true }
        }
        .task { await model.load() }
        .onChange(of: groupID) { selection = [] }
        // Enables View › Show Episode Info while this view is showing.
        .focusedSceneValue(\.offersEpisodeInfo, true)
        .inspector(isPresented: $showEpisodeInfo) {
            let data = data
            let episode = selection.count == 1 ? selection.first.flatMap { data.episodesByID[$0] } : nil
            EpisodeInspectorView(episode: episode, selectedCount: selection.count,
                                 placement: episode.flatMap { data.marks.placement(of: $0) },
                                 showArtworkURL: episode.flatMap { episode in
                                     model.shows.first { $0.id == episode.showID }?.artworkURL
                                 })
                .inspectorColumnWidth(min: 220, ideal: 260, max: 300)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Toggle(isOn: $showEpisodeInfo) {
                    Label("Episode Info", systemImage: "info.circle")
                }
                .labelStyle(.titleAndIcon)
                .help("Show or hide details of the selected episode (⌘I)")
            }
        }
        .alert("Couldn't Allow Access", isPresented: Binding(get: { accessProblem != nil },
                                                             set: { if !$0 { accessProblem = nil } })) {
            Button("OK") { accessProblem = nil }
        } message: {
            Text(accessProblem ?? "")
        }
    }

    // MARK: - Access

    private func allowView(message: String) -> some View {
        ContentUnavailableView {
            Label("Podcasts from the Podcasts App", systemImage: "mic")
        } description: {
            Text(message)
        } actions: {
            Button("Allow Access to Podcasts…") {
                Task { accessProblem = await model.allowAccess() }
            }
            .buttonStyle(.borderedProminent)
        }
    }

    // MARK: - Episodes

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .idle, .loading:
            ProgressView("Reading the Podcasts app…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView {
                Label("The Podcasts App Couldn't Be Read", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { Task { await model.load() } }
            }
        case .loaded(let shows) where shows.isEmpty:
            ContentUnavailableView {
                Label("No Downloaded Episodes", systemImage: "mic")
            } description: {
                Text("Download episodes in the Podcasts app, then come back here. Episodes that aren't downloaded to this Mac don't appear.")
            } actions: {
                Button("Check Again") { Task { await model.load() } }
            }
        case .loaded(let shows):
            let data = data
            let found = PodcastSearch.filter(shows, matching: searchText)
            if found.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else {
                // Under a search, only the shows with episodes found, and
                // their counts of those episodes, so the list matches the table.
                let isSearching = !searchText.trimmingCharacters(in: .whitespaces).isEmpty
                let groups = isSearching ? PodcastBrowserCache.groups(for: found) : data.groups
                let counts = isSearching ? data.groupMarks(for: groups) : data.groupMarks
                HSplitView {
                    showList(groups, counts: counts, data: data)
                        .frame(minWidth: 180, idealWidth: 230, maxWidth: 360, maxHeight: .infinity)
                    // Both panes fill the height, as in the Albums browser.
                    episodeTable(groups, data: data)
                        .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    /// All Episodes, then each show, with its On Q2 icon and episode count.
    private func showList(_ groups: [TrackGroup], counts: [String: GroupMarks],
                          data: PodcastBrowserCache.Values) -> some View {
        let rows = groups.map { GroupRow(group: $0, marks: counts[$0.id], hasQ2: data.marks.hasQ2) }
        return GroupTableView(rows: rows, title: "Show", selection: $groupID,
                              files: { $0.trackIDs.compactMap { data.episodesByID[$0]?.fileURL } },
                              countTitle: "Episodes")
    }

    /// The chosen show's episodes (the table sorts them, newest first).
    @ViewBuilder
    private func episodeTable(_ groups: [TrackGroup], data: PodcastBrowserCache.Values) -> some View {
        if let group = groups.first(where: { $0.id == groupID }) {
            MediaTableView(items: group.trackIDs.compactMap { data.episodesByID[$0] },
                           columns: Self.columns,
                           hiddenColumns: group.id == PodcastBrowserCache.allID ? [] : ["show"],
                           initialSort: ("date", false), autosaveName: "EpisodeTable",
                           placement: { data.marks.placement(of: $0) },
                           files: { [$0.fileURL] },
                           onSelect: { selection = $0 },
                           onShowInfo: { showEpisodeInfo = true },
                           // Double-click, like the song, book and photo tables.
                           onDoubleClick: { showEpisodeInfo.toggle() })
        } else {
            ContentUnavailableView("Select a Show", systemImage: "mic",
                                   description: Text("Choose one on the left to see its episodes."))
        }
    }

    /// The episode table's columns. Show only appears under All Episodes.
    private static let columns: [MediaColumn<PodcastEpisode>] = [
        MediaColumn(id: "show", title: "Show", width: 140, minWidth: 90,
                    compare: { SortKey.order($0.showTitle, $1.showTitle) },
                    cell: { tableView, item, _ in TableCells.text(tableView, id: "show", item.showTitle, secondary: true, toolTip: item.showTitle) }),
        MediaColumn(id: "title", title: "Title", width: 240, minWidth: 140,
                    compare: { SortKey.order($0.title, $1.title) },
                    cell: { tableView, item, _ in TableCells.text(tableView, id: "title", item.title, toolTip: item.title) }),
        MediaColumn(id: "date", title: "Date", width: 105, minWidth: 95, maxWidth: 125,
                    compare: { valueOrder($0.publishedSortKey, $1.publishedSortKey) },
                    cell: { tableView, item, _ in TableCells.text(tableView, id: "date", item.published?.formatted(date: .abbreviated, time: .omitted) ?? "",
                                            secondary: true, monospacedDigits: true) }),
        MediaColumn(id: "played", title: "Played", width: 72, minWidth: 60, maxWidth: 100,
                    compare: { valueOrder($0.playStateSortKey, $1.playStateSortKey) },
                    cell: { tableView, item, _ in TableCells.text(tableView, id: "played", item.playState.label, secondary: true) }),
        // Like the Books browser's (#110).
        MediaColumn(id: "length", title: "Length", width: 70, minWidth: 60, maxWidth: 90, alignRight: true,
                    compare: { valueOrder($0.durationSeconds, $1.durationSeconds) },
                    cell: { tableView, item, _ in TableCells.text(tableView, id: "length", item.lengthText, secondary: true,
                                            monospacedDigits: true, alignment: .right) }),
        MediaColumn(id: "size", title: "Size", width: 75, minWidth: 60, maxWidth: 90, alignRight: true,
                    compare: { valueOrder($0.fileSize, $1.fileSize) },
                    cell: { tableView, item, _ in TableCells.text(tableView, id: "size", Int64(item.fileSize).formatted(.byteCount(style: .file)),
                                            secondary: true, monospacedDigits: true, alignment: .right) }),
        MediaColumn(id: "q2", title: "On Q2", width: 48, minWidth: 48, maxWidth: 60, sortsByPlacement: true,
                    cell: { tableView, episode, placement in
                        TableCells.icons(tableView, id: "q2", [TableIcon.episode(episode, placement: placement)],
                                         placeholder: placement == .notChosen,
                                         placeholderHelp: episode.playState == .played
                                             ? "Not chosen for your Q2: the Automatically copy rule doesn't cover it and it isn't ticked. Tick it on the Q2's Podcasts tab."
                                             : "Not chosen for your Q2. Choose it on the Q2's Podcasts tab.")
                    }),
    ]

    /// "Compared with Shanling-Q2 · as of Nov 22, 10:14", or a hint.
    private var comparisonSubtitle: String {
        guard case .loaded = model.state else { return "" }
        guard let reference = devices.referenceContents, reference.record.podcastEpisodeIDs != nil else {
            return "Connect your Q2 to see which episodes are on it"
        }
        let when = reference.record.checkedAt.formatted(date: .abbreviated, time: .shortened)
        return devices.connected?.device.volumeUUID == reference.device.volumeUUID
            ? "Compared with \(reference.device.name)"
            : "Compared with \(reference.device.name) · as of \(when)"
    }
}

extension TableIcon {
    /// An episode's On Q2 icon; protected and video episodes get an orange
    /// lock or film with the reason.
    static func episode(_ episode: PodcastEpisode, placement: TrackPlacement?) -> TableIcon? {
        let cantSync = TableIcon(symbol: episode.isProtected ? "lock.fill" : "film", color: .systemOrange,
                                 help: (episode.unsyncableReason ?? "Can't be synced.") + " Select it and open Episode Info for more.")
        return item(placement, cantSync: cantSync)
    }
}

extension PodcastEpisode {
    /// "1h 5m" or "42m", like a book's length; "" under a minute or unknown.
    var lengthText: String {
        guard durationSeconds >= 60 else { return "" }
        return Duration.seconds(durationSeconds)
            .formatted(.units(allowed: [.hours, .minutes], width: .narrow, maximumUnitCount: 2))
    }

    /// The date for sorting; undated episodes sort as oldest.
    var publishedSortKey: Date { published ?? .distantPast }

    /// Unplayed, in progress, played: for sorting the Played column.
    var playStateSortKey: Int {
        switch playState {
        case .unplayed:   return 0
        case .inProgress: return 1
        case .played:     return 2
        }
    }
}

extension PodcastPlayState {
    /// "Played", "In progress", or "" when unplayed (the usual case).
    var label: String {
        switch self {
        case .played:     return "Played"
        case .inProgress: return "In progress"
        case .unplayed:   return ""
        }
    }
}

/// The Episodes browser's show list and lookups, kept until the Podcasts
/// app is re-read or the Q2's record or settings change, like
/// `PhotoBrowserCache`. A class held in `@State`: updating it doesn't
/// redraw the view.
final class PodcastBrowserCache {

    /// The All Episodes row's ID.
    static let allID = "all"

    /// Everything the data depends on.
    struct Key: Equatable {
        /// `PodcastLibraryModel.loadCount`, not the shows (big to compare).
        var libraryLoad: Int
        /// The Q2 compared with, when its record was taken and how many
        /// episodes it records.
        var device: String?
        var checkedAt: Date?
        var onQ2Count: Int?
        /// Its applied podcast settings (what "next sync" means).
        var settings: PodcastSelection?
    }

    /// What the lists and Episode Info read.
    struct Values {
        let marks: PodcastMarks
        let episodesByID: [String: PodcastEpisode]
        /// All Episodes, then the shows.
        let groups: [TrackGroup]
        /// Each row's counts, by group ID.
        let groupMarks: [String: GroupMarks]

        init(shows: [PodcastShow], record: CardContentsRecord?, selection: PodcastSelection?) {
            let marks = PodcastMarks(record: record, selection: selection, shows: shows)
            let episodes = shows.flatMap(\.episodes)
            self.marks = marks
            episodesByID = Dictionary(episodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            groups = PodcastBrowserCache.groups(for: shows)
            var counts: [String: GroupMarks] = [:]
            counts[PodcastBrowserCache.allID] = Self.marks(of: episodes, marks)
            for show in shows { counts["show:" + show.id] = Self.marks(of: show.episodes, marks) }
            groupMarks = counts
        }

        /// The rows' counts, of the episodes each row lists: under a
        /// search, only the episodes found, so the list matches the table.
        func groupMarks(for groups: [TrackGroup]) -> [String: GroupMarks] {
            var counts: [String: GroupMarks] = [:]
            for group in groups {
                counts[group.id] = Self.marks(of: group.trackIDs.compactMap { episodesByID[$0] }, marks)
            }
            return counts
        }

        private static func marks(of episodes: [PodcastEpisode], _ marks: PodcastMarks) -> GroupMarks {
            var counts = GroupMarks()
            for episode in episodes {
                counts.total += 1
                if episode.canSync { counts.syncable += 1 }
                switch marks.placement(of: episode) {
                case .onQ2: counts.onQ2 += 1
                case .nextSync: counts.nextSync += 1
                default: break
                }
            }
            return counts
        }
    }

    /// All Episodes, then each show by title, as list rows. The rows' IDs
    /// are the episode IDs.
    static func groups(for shows: [PodcastShow]) -> [TrackGroup] {
        let all = TrackGroup(id: allID, title: "All Episodes", subtitle: nil,
                             trackIDs: shows.flatMap(\.episodes).map(\.id))
        let byShow = shows.sorted { SortKey.compare($0.title, $1.title) }
            .map { TrackGroup(id: "show:" + $0.id, title: $0.title, subtitle: nil, trackIDs: $0.episodes.map(\.id)) }
        return [all] + byShow
    }

    private var key: Key?
    private var stored: Values?

    /// The kept data if `key` matches, else `make()`'s (then kept).
    func data(for key: Key, _ make: () -> Values) -> Values {
        if key == self.key, let stored { return stored }
        let made = make()
        self.key = key
        stored = made
        return made
    }
}
