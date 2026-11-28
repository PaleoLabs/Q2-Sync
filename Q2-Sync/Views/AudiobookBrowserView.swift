//
//  AudiobookBrowserView.swift
//  Q2-Sync › Views
//
//  PURPOSE
//  The sidebar's Audiobooks › Books page: authors on the left (All Books
//  first, Unknown Author last), the chosen author's books on the right
//  (title, length, size; the author too under All Books) and where each
//  stands with the Q2: on it, copied at the next sync, not chosen, or why
//  it can't sync. From the Mac-side record of the card, so it works while
//  the Q2 is unplugged. The toolbar's search field narrows both lists;
//  Book Info (⌘I) shows the selected book's details. Read-only; choosing
//  books happens on the Q2's Audiobooks tab.
//
//  HOW IT FITS
//  Shown by `RootView` when Books is selected. The sidebar section shows
//  while any Q2 syncs audiobooks (#70). Built like the Music browser
//  (CODE_GUIDE, Views): `GroupTableView` on the left, `MediaTableView` on
//  the right, marks kept in `AudiobookBrowserCache`.
//

import AppKit
import SwiftUI

extension FocusedValues {
    /// `true` when the frontmost window shows the Books browser (read by
    /// `SongInfoCommands` to offer Show Book Info).
    @Entry var offersBookInfo: Bool?
}

/// Browses the audiobooks in Apple Books against the Q2.
struct AudiobookBrowserView: View {

    let devices: DeviceMonitor

    @Environment(AutoSyncController.self) private var autoSync

    /// The author shown on the right (All Books to start with).
    @State private var groupID: String? = AudiobookBrowserCache.allID

    /// The selected books.
    @State private var selection: Set<Audiobook.ID> = []

    /// The marks and lookups, kept between clicks (see `AudiobookBrowserCache`).
    @State private var cache = AudiobookBrowserCache()

    /// Whether the book inspector is open (remembered across launches).
    @AppStorage("showBookInfo") private var showBookInfo = false

    @State private var searchText = ""
    @FocusState private var isSearchFocused: Bool
    @State private var accessProblem: String?

    private var model: AudiobookLibraryModel { autoSync.audiobooks }

    /// The marks against the Q2 compared with, and the lookups the lists
    /// need, worked out once per read, Q2 record or settings change.
    private var data: AudiobookBrowserCache.Values {
        let reference = devices.referenceContents
        let settings = reference?.device.effectiveAudiobooks
        let key = AudiobookBrowserCache.Key(libraryLoad: model.loadCount, device: reference?.device.volumeUUID,
                                            checkedAt: reference?.record.checkedAt,
                                            onQ2Count: reference?.record.audiobookIDs?.count, settings: settings)
        return cache.data(for: key) {
            AudiobookBrowserCache.Values(books: model.books, record: reference?.record, selection: settings)
        }
    }

    var body: some View {
        Group {
            switch model.access.status {
            case .notAllowed:
                allowView(message: "Q2 Sync syncs audiobooks from Apple Books. To list them, allow Q2 Sync to read Apple Books' folder. It only reads it, and never changes your books.")
            case .unavailable(let message):
                allowView(message: message)
            case .allowed:
                content
            }
        }
        .navigationTitle("Books")
        .navigationSubtitle(comparisonSubtitle)
        .searchable(text: $searchText, placement: .toolbar, prompt: "Search Books")
        .searchFocused($isSearchFocused)
        // Edit › Find (⌘F) puts the cursor in the search field.
        .onAppear { autoSync.navigation.filterAppeared(.library) }
        .onDisappear { autoSync.navigation.filterDisappeared(.library) }
        .onChange(of: autoSync.navigation.findRequests) {
            if autoSync.navigation.filterField == .library { isSearchFocused = true }
        }
        .task { await model.load() }
        .onChange(of: groupID) { selection = [] }
        // Enables View › Show Book Info while this view is showing.
        .focusedSceneValue(\.offersBookInfo, true)
        .inspector(isPresented: $showBookInfo) {
            let data = data
            let book = selection.count == 1 ? selection.first.flatMap { data.booksByID[$0] } : nil
            BookInspectorView(book: book, selectedCount: selection.count,
                              placement: book.flatMap { data.marks.placement(of: $0) })
                .inspectorColumnWidth(min: 220, ideal: 260, max: 300)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Toggle(isOn: $showBookInfo) {
                    Label("Book Info", systemImage: "info.circle")
                }
                .labelStyle(.titleAndIcon)
                .help("Show or hide details of the selected book (⌘I)")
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
            Label("Audiobooks from Apple Books", systemImage: "book.closed")
        } description: {
            Text(message)
        } actions: {
            Button("Allow Access to Books…") {
                Task { accessProblem = await model.allowAccess() }
            }
            .buttonStyle(.borderedProminent)
        }
    }

    // MARK: - Books

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .idle, .loading:
            ProgressView("Reading Apple Books…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView {
                Label("Apple Books Couldn't Be Read", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { Task { await model.load() } }
            }
        case .loaded(let books) where books.isEmpty:
            ContentUnavailableView {
                Label("No Audiobooks in Apple Books", systemImage: "book.closed")
            } description: {
                Text("Add DRM-free audiobooks (such as .m4b files) to Apple Books with File › Add to Library. Books that aren't downloaded to this Mac don't appear.")
            } actions: {
                Button("Check Again") { Task { await model.load() } }
            }
        case .loaded(let books):
            let data = data
            let found = AudiobookSearch.filter(books, matching: searchText)
            if found.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else {
                let groups = searchText.trimmingCharacters(in: .whitespaces).isEmpty
                    ? data.groups : AudiobookBrowserCache.groups(for: found)
                HSplitView {
                    authorList(groups, data: data)
                        .frame(minWidth: 180, idealWidth: 230, maxWidth: 360, maxHeight: .infinity)
                    // Both panes fill the height, as in the Albums browser.
                    bookTable(groups, data: data)
                        .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    /// All Books, then each author, with the On Q2 icon and book count.
    private func authorList(_ groups: [TrackGroup], data: AudiobookBrowserCache.Values) -> some View {
        let rows = groups.map { GroupRow(group: $0, marks: data.groupMarks[$0.id], hasQ2: data.marks.hasQ2) }
        return GroupTableView(rows: rows, title: "Author", selection: $groupID,
                              files: { $0.trackIDs.compactMap { data.booksByID[$0]?.parts.first?.fileURL } },
                              countTitle: "Books")
    }

    /// The chosen author's books (the table sorts them, by title).
    @ViewBuilder
    private func bookTable(_ groups: [TrackGroup], data: AudiobookBrowserCache.Values) -> some View {
        if let group = groups.first(where: { $0.id == groupID }) {
            MediaTableView(items: group.trackIDs.compactMap { data.booksByID[$0] },
                           columns: Self.columns,
                           hiddenColumns: group.id == AudiobookBrowserCache.allID ? [] : ["author"],
                           initialSort: ("title", true), autosaveName: "BookTable",
                           placement: { data.marks.placement(of: $0) },
                           // Each book's first part.
                           files: { $0.parts.first.map { [$0.fileURL] } ?? [] },
                           onSelect: { selection = $0 },
                           onShowInfo: { showBookInfo = true },
                           // Double-click, like the song, episode and photo tables.
                           onDoubleClick: { showBookInfo.toggle() })
        } else {
            ContentUnavailableView("Select an Author", systemImage: "book.closed",
                                   description: Text("Choose one on the left to see their books."))
        }
    }

    /// The book table's columns. Author only appears under All Books.
    private static let columns: [MediaColumn<Audiobook>] = [
        MediaColumn(id: "title", title: "Title", width: 260, minWidth: 160,
                    compare: { $0.title.localizedStandardCompare($1.title) },
                    cell: { tableView, item, _ in TableCells.text(tableView, id: "title", item.title, toolTip: item.title) }),
        MediaColumn(id: "author", title: "Author", width: 160, minWidth: 100,
                    compare: { $0.authorSortKey.localizedStandardCompare($1.authorSortKey) },
                    cell: { tableView, item, _ in TableCells.text(tableView, id: "author", item.author ?? "", secondary: true, toolTip: item.author) }),
        MediaColumn(id: "length", title: "Length", width: 70, minWidth: 60, maxWidth: 90, alignRight: true,
                    compare: { valueOrder($0.durationSeconds, $1.durationSeconds) },
                    cell: { tableView, item, _ in TableCells.text(tableView, id: "length", item.lengthText, secondary: true,
                                            monospacedDigits: true, alignment: .right) }),
        MediaColumn(id: "size", title: "Size", width: 75, minWidth: 60, maxWidth: 90, alignRight: true,
                    compare: { valueOrder($0.totalSize, $1.totalSize) },
                    cell: { tableView, item, _ in TableCells.text(tableView, id: "size", Int64(item.totalSize).formatted(.byteCount(style: .file)),
                                            secondary: true, monospacedDigits: true, alignment: .right) }),
        MediaColumn(id: "q2", title: "On Q2", width: 48, minWidth: 48, maxWidth: 60,
                    cell: { tableView, book, placement in
                        TableCells.icons(tableView, id: "q2", [TableIcon.book(book, placement: placement)],
                                         placeholder: placement == .notChosen,
                                         placeholderHelp: "Not chosen for your Q2. Choose it on the Q2's Audiobooks tab.")
                    }),
    ]

    /// "Compared with Shanling-Q2 · as of Nov 22, 10:14", or a hint.
    private var comparisonSubtitle: String {
        guard case .loaded = model.state else { return "" }
        guard let reference = devices.referenceContents, reference.record.audiobookIDs != nil else {
            return "Connect your Q2 to see which books are on it"
        }
        let when = reference.record.checkedAt.formatted(date: .abbreviated, time: .shortened)
        return devices.connected?.device.volumeUUID == reference.device.volumeUUID
            ? "Compared with \(reference.device.name)"
            : "Compared with \(reference.device.name) · as of \(when)"
    }
}

extension TableIcon {
    /// A book's On Q2 icon; a book that can't sync (protected, say) gets
    /// its orange lock or other symbol with the reason.
    static func book(_ book: Audiobook, placement: TrackPlacement?) -> TableIcon? {
        let cantSync = TableIcon(symbol: book.availability.symbolName, color: .systemOrange,
                                 help: book.availability.audiobookExplanation + " Select it and open Book Info for more.")
        return item(placement, cantSync: cantSync)
    }
}

extension Audiobook {
    /// The author for sorting; books without one sort first.
    var authorSortKey: String { author ?? "" }

    /// "11h 3m", or "" under a minute.
    var lengthText: String {
        guard durationSeconds >= 60 else { return "" }
        return Duration.seconds(durationSeconds)
            .formatted(.units(allowed: [.hours, .minutes], width: .narrow, maximumUnitCount: 2))
    }
}

/// The Books browser's author list and lookups, kept until Apple Books is
/// re-read or the Q2's record or settings change, like `PhotoBrowserCache`.
/// A class held in `@State`: updating it doesn't redraw the view.
final class AudiobookBrowserCache {

    /// The All Books row's ID.
    static let allID = "all"

    /// Everything the data depends on.
    struct Key: Equatable {
        /// `AudiobookLibraryModel.loadCount`, not the books.
        var libraryLoad: Int
        /// The Q2 compared with, when its record was taken and how many
        /// books it records.
        var device: String?
        var checkedAt: Date?
        var onQ2Count: Int?
        /// Its applied audiobook settings (what "next sync" means).
        var settings: AudiobookSelection?
    }

    /// What the lists and Book Info read.
    struct Values {
        let marks: AudiobookMarks
        let booksByID: [String: Audiobook]
        /// All Books, then the authors.
        let groups: [TrackGroup]
        /// Each row's counts, by group ID.
        let groupMarks: [String: GroupMarks]

        init(books: [Audiobook], record: CardContentsRecord?, selection: AudiobookSelection?) {
            let marks = AudiobookMarks(record: record, selection: selection)
            self.marks = marks
            let booksByID = Dictionary(books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            self.booksByID = booksByID
            let groups = AudiobookBrowserCache.groups(for: books)
            self.groups = groups
            var counts: [String: GroupMarks] = [:]
            for group in groups {
                var count = GroupMarks()
                for book in group.trackIDs.compactMap({ booksByID[$0] }) {
                    count.total += 1
                    if book.availability == .available { count.syncable += 1 }
                    switch marks.placement(of: book) {
                    case .onQ2: count.onQ2 += 1
                    case .nextSync: count.nextSync += 1
                    default: break
                    }
                }
                counts[group.id] = count
            }
            groupMarks = counts
        }
    }

    /// All Books, then each author by name, then Unknown Author (books
    /// with none), like Music's Unknown Genre. The rows' IDs are the book
    /// IDs. Authors that differ only in case are one row.
    static func groups(for books: [Audiobook]) -> [TrackGroup] {
        let all = TrackGroup(id: allID, title: "All Books", subtitle: nil, trackIDs: books.map(\.id))
        var names: [String: String] = [:]
        var ids: [String: [String]] = [:]
        var unknown: [String] = []
        for book in books {
            guard let author = book.author?.trimmingCharacters(in: .whitespaces), !author.isEmpty else {
                unknown.append(book.id)
                continue
            }
            let key = author.lowercased()
            if names[key] == nil { names[key] = author }
            ids[key, default: []].append(book.id)
        }
        let authors = names.sorted { SortKey.compare($0.value, $1.value) }
            .map { TrackGroup(id: "author:" + $0.key, title: $0.value, subtitle: nil, trackIDs: ids[$0.key] ?? []) }
        let none = unknown.isEmpty ? [] : [TrackGroup(id: "author:", title: "Unknown Author", subtitle: nil, trackIDs: unknown)]
        return [all] + authors + none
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
