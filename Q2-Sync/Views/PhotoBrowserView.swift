//
//  PhotoBrowserView.swift
//  Q2-Sync › Views
//
//  PURPOSE
//  The sidebar's Photos › Albums page: the Photos library's albums on the
//  left (All Photos, Favorites, Recently Added, Hidden, then the Media
//  Types and My Albums headings), the chosen album's photos on the right
//  (name, date, size, favourite), and where each album and photo stands
//  with the Q2: on it, partly, copied at the next sync, or not chosen. From the Mac-side record of the
//  card, so it works while the Q2 is unplugged. The toolbar's search field
//  narrows the photos by file name; Photo Info (⌘I) shows the selected
//  photo with a small preview. Read-only; choosing albums happens on the
//  Q2's Photos tab.
//
//  HOW IT FITS
//  Shown by `RootView` when Albums is selected. The sidebar section shows
//  while any Q2 syncs photos (#68). Built from the template of
//  `PodcastBrowserView`, on the same tables: `GroupTableView` on the left
//  (with section headings), `MediaTableView` on the right. The marks come
//  from `PhotoMarks`.
//

import AppKit
import SwiftUI

extension FocusedValues {
    /// `true` when the frontmost window shows the Albums browser (read by
    /// `SongInfoCommands` to offer Show Photo Info).
    @Entry var offersPhotoInfo: Bool?
}

/// Browses the Photos library's albums and photos against the Q2.
struct PhotoBrowserView: View {

    let devices: DeviceMonitor

    @Environment(AutoSyncController.self) private var autoSync

    /// The album shown on the right (`PhotoBrowserCache.allID` is All
    /// Photos); `nil` when none is selected.
    @State private var albumID: String? = PhotoBrowserCache.allID

    /// The selected photos.
    @State private var selection: Set<PhotoAsset.ID> = []

    /// Whether the photo inspector is open (remembered across launches).
    @AppStorage("showPhotoInfo") private var showPhotoInfo = false

    @State private var searchText = ""

    /// The marks and lookups, kept between clicks (see `PhotoBrowserCache`).
    @State private var cache = PhotoBrowserCache()
    @FocusState private var isSearchFocused: Bool

    private var model: PhotoLibraryModel { autoSync.photos }

    var body: some View {
        Group {
            switch model.access.status {
            case .notAllowed:
                ContentUnavailableView {
                    Label("Photos from Your Photos Library", systemImage: "photo.on.rectangle")
                } description: {
                    Text("To list your albums, allow Q2 Sync to read your Photos library. It only reads it, and never changes your photos.")
                } actions: {
                    Button("Allow Access to Photos…") { Task { await model.allowAccess() } }
                        .buttonStyle(.borderedProminent)
                }
            case .denied:
                ContentUnavailableView {
                    Label("Q2 Sync Can't Read Your Photos", systemImage: "photo.on.rectangle")
                } description: {
                    Text("Access to Photos was turned off. Turn on Q2 Sync in System Settings › Privacy & Security › Photos, then come back here.")
                } actions: {
                    Button("Open Privacy Settings…") { model.access.openPrivacySettings() }
                    Button("Check Again") { Task { await model.load() } }
                }
            case .allowed:
                content
            }
        }
        .navigationTitle("Albums")
        .navigationSubtitle(comparisonSubtitle)
        .searchable(text: $searchText, placement: .toolbar, prompt: "Search Photos")
        .searchFocused($isSearchFocused)
        // Edit › Find (⌘F) puts the cursor in the search field.
        .onAppear { autoSync.navigation.filterAppeared(.library) }
        .onDisappear { autoSync.navigation.filterDisappeared(.library) }
        .onChange(of: autoSync.navigation.findRequests) {
            if autoSync.navigation.filterField == .library { isSearchFocused = true }
        }
        // Read once; Refresh Photos reads again (a big library is slow).
        .task { if model.contents == nil { await model.load() } }
        .onChange(of: albumID) { selection = [] }
        // Enables View › Show Photo Info while this view is showing.
        .focusedSceneValue(\.offersPhotoInfo, true)
        .inspector(isPresented: $showPhotoInfo) {
            let data = data
            let photo = selection.count == 1 ? data?.assetsByID[selection.first ?? ""] : nil
            PhotoInspectorView(photo: photo, selectedCount: selection.count,
                               placement: photo.flatMap { data?.marks.placement(of: $0) },
                               albums: photo.map { albumTitles(of: $0) } ?? [])
                .inspectorColumnWidth(min: 220, ideal: 260, max: 300)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Toggle(isOn: $showPhotoInfo) {
                    Label("Photo Info", systemImage: "info.circle")
                }
                .labelStyle(.titleAndIcon)
                .help("Show or hide details of the selected photo (⌘I)")
            }
        }
    }

    /// The marks against the Q2 compared with, and the lookups the list
    /// and table need. Worked out once per library read, Q2 record or
    /// settings change, not on every click: the marks plan the whole
    /// library, which made each album click lag.
    private var data: PhotoBrowserCache.Values? {
        guard let library = model.contents else { return nil }
        let reference = devices.referenceContents
        let settings = reference?.device.effectivePhotos
        let key = PhotoBrowserCache.Key(libraryLoad: model.loadCount, device: reference?.device.volumeUUID,
                                        checkedAt: reference?.record.checkedAt,
                                        onQ2Count: reference?.record.photoAssetIDs?.count, settings: settings)
        return cache.data(for: key) {
            PhotoBrowserCache.Values(library: library, record: reference?.record, selection: settings)
        }
    }

    /// The user albums a photo is in, for the info panel.
    private func albumTitles(of photo: PhotoAsset) -> [String] {
        (model.contents?.albums ?? []).filter { $0.kind == .user && $0.assetIDs.contains(photo.id) }
            .map { ($0.folderPath + [$0.title]).joined(separator: " › ") }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .idle, .loading:
            PhotoReadProgressView(progress: model.readProgress)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView {
                Label("Your Photos Library Couldn't Be Read", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { Task { await model.load() } }
            }
        case .loaded(let library) where library.isEmpty:
            ContentUnavailableView {
                Label("No Photos", systemImage: "photo.on.rectangle")
            } description: {
                Text("Your Photos library has no photos Q2 Sync can read. Videos aren't synced yet.")
            } actions: {
                Button("Check Again") { Task { await model.load() } }
            }
        case .loaded(let library):
            let data = data ?? PhotoBrowserCache.Values(library: library, record: nil, selection: nil)
            HSplitView {
                albumList(library, data: data)
                    .frame(minWidth: 180, idealWidth: 230, maxWidth: 360, maxHeight: .infinity)
                // Both panes fill the height: an empty album's message is
                // short, and HSplitView would shrink the list to match.
                photos(library, data: data)
                    .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// All Photos, the Photos library's own albums, then the user's, with
    /// the On Q2 icon and photo count, like the other browsers' lists.
    private func albumList(_ library: PhotoLibraryContents, data: PhotoBrowserCache.Values) -> some View {
        let all = GroupRow(group: TrackGroup(id: PhotoBrowserCache.allID, title: "All Photos", subtitle: nil,
                                             trackIDs: data.allPhotos.map(\.id)),
                           marks: data.groupMarks[PhotoBrowserCache.allID], hasQ2: data.marks.hasQ2,
                           symbol: "photo.on.rectangle", symbolHelp: "Every photo except hidden ones")
        let albums = PhotoBrowserCache.listOrder(library.albums).map { album in
            GroupRow(group: TrackGroup(id: album.id, title: album.title,
                                       // Its Photos folder, if it's in one.
                                       subtitle: album.folderPath.isEmpty ? nil : album.folderPath.joined(separator: " › "),
                                       trackIDs: album.assetIDs),
                     marks: data.groupMarks[album.id], hasQ2: data.marks.hasQ2,
                     symbol: album.kind.symbolName, symbolHelp: album.kind.kindName)
        }
        var headings: [String: String] = [:]
        if let first = library.albums.first(where: { $0.kind == .mediaType }) { headings[first.id] = "Media Types" }
        if let first = library.albums.first(where: { $0.kind == .user }) { headings[first.id] = "My Albums" }
        return GroupTableView(rows: [all] + albums, title: "Album", selection: $albumID, headings: headings,
                              files: nil, countTitle: "Photos")
    }

    /// The chosen album's photos, narrowed by the search field.
    @ViewBuilder
    private func photos(_ library: PhotoLibraryContents, data: PhotoBrowserCache.Values) -> some View {
        let album = albumID.flatMap { id in library.albums.first { $0.id == id } }
        let inAlbum = album.map { $0.assetIDs.compactMap { data.assetsByID[$0] } } ?? data.allPhotos
        let query = searchText.trimmingCharacters(in: .whitespaces)
        // The table sorts (oldest first, like Photos).
        let shown = query.isEmpty ? inAlbum : inAlbum.filter {
            $0.displayName.localizedCaseInsensitiveContains(query)
        }
        if albumID == nil {
            ContentUnavailableView("Select an Album", systemImage: "photo.on.rectangle",
                                   description: Text("Choose one on the left to see its photos."))
        } else if shown.isEmpty {
            if query.isEmpty {
                ContentUnavailableView("No Photos", systemImage: "photo",
                                       description: Text("This album is empty."))
            } else {
                ContentUnavailableView.search(text: searchText)
            }
        } else {
            VStack(spacing: 0) {
                // Oldest first, like Photos.
                MediaTableView(items: shown, columns: Self.columns, initialSort: ("date", true),
                               autosaveName: "PhotoTable",
                               placement: { data.marks.placement(of: $0) },
                               // Photos have no files to show in Finder.
                               files: nil,
                               onSelect: { selection = $0 },
                               onShowInfo: { showPhotoInfo = true },
                               // Double-click, like the song, book and episode tables.
                               onDoubleClick: { showPhotoInfo.toggle() })
                if let album, album.assetIDs.count > PhotoPlanner.maximumPerGrid {
                    Divider()
                    Label("The Q2 shows only the first \(PhotoPlanner.maximumPerGrid) photos of an album. All are copied.",
                          systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                }
            }
        }
    }

    /// The photo table's columns: name (with a heart for favourites),
    /// date, size and the On Q2 icon.
    private static let columns: [MediaColumn<PhotoAsset>] = [
        MediaColumn(id: "name", title: "Name", width: 220, minWidth: 140,
                    compare: { SortKey.order($0.displayName, $1.displayName) },
                    cell: { tableView, photo, _ in
                        TableCells.text(tableView, id: "name", photo.displayName,
                                        trailing: photo.isFavorite ? "heart.fill" : nil,
                                        trailingHelp: "A favourite in Photos", toolTip: photo.displayName)
                    }),
        MediaColumn(id: "date", title: "Date", width: 150, minWidth: 120, maxWidth: 180,
                    compare: { valueOrder($0.created, $1.created) },
                    cell: { tableView, photo, _ in
                        TableCells.text(tableView, id: "date", photo.created.formatted(date: .abbreviated, time: .shortened),
                                        secondary: true, monospacedDigits: true)
                    }),
        MediaColumn(id: "size", title: "Size", width: 100, minWidth: 80, maxWidth: 120, alignRight: true,
                    compare: { valueOrder($0.pixelCount, $1.pixelCount) },
                    cell: { tableView, photo, _ in
                        TableCells.text(tableView, id: "size", "\(photo.pixelWidth) × \(photo.pixelHeight)",
                                        secondary: true, monospacedDigits: true, alignment: .right)
                    }),
        MediaColumn(id: "q2", title: "On Q2", width: 48, minWidth: 48, maxWidth: 60, sortsByPlacement: true,
                    cell: { tableView, _, placement in
                        TableCells.icons(tableView, id: "q2", [TableIcon.item(placement, cantSync: nil)],
                                         placeholder: placement == .notChosen,
                                         placeholderHelp: "Not chosen for your Q2. Choose its album on the Q2's Photos tab.")
                    }),
    ]

    /// "Compared with Shanling-Q2 · as of Nov 22, 10:14", or a hint.
    private var comparisonSubtitle: String {
        guard case .loaded = model.state else { return "" }
        guard let reference = devices.referenceContents, reference.record.photoAssetIDs != nil else {
            return "Connect your Q2 to see which photos are on it"
        }
        let when = reference.record.checkedAt.formatted(date: .abbreviated, time: .shortened)
        return devices.connected?.device.volumeUUID == reference.device.volumeUUID
            ? "Compared with \(reference.device.name)"
            : "Compared with \(reference.device.name) · as of \(when)"
    }
}

/// The Photo Info panel: a preview of the selected photo, where it stands
/// with the Q2, its date, size and albums. Read-only.
struct PhotoInspectorView: View {

    /// The selected photo, or `nil` for none or several.
    let photo: PhotoAsset?
    let selectedCount: Int
    let placement: TrackPlacement?
    /// The user albums it's in.
    let albums: [String]

    @State private var preview: NSImage?

    var body: some View {
        if let photo {
            details(photo)
                .task(id: photo.id) {
                    preview = nil
                    preview = await PhotoKitSource.thumbnail(for: photo.id, side: 240)
                }
        } else {
            ContentUnavailableView(selectedCount > 1 ? "\(selectedCount) Photos Selected" : "No Photo Selected",
                                   systemImage: "info.circle",
                                   description: Text("Select one photo to see its details."))
        }
    }

    private func details(_ photo: PhotoAsset) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Group {
                    if let preview {
                        Image(nsImage: preview).resizable().scaledToFit()
                    } else {
                        Rectangle().fill(.quaternary)
                            .aspectRatio(CGFloat(max(photo.pixelWidth, 1)) / CGFloat(max(photo.pixelHeight, 1)),
                                         contentMode: .fit)
                            .overlay { Image(systemName: "photo").foregroundStyle(.secondary) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: 240)
                .clipShape(.rect(cornerRadius: 6))

                Text(photo.displayName).font(.title3.bold())
                    .textSelection(.enabled)

                switch placement {
                case .onQ2:      Label("On your Q2", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .nextSync:  Label("Copied at the next sync", systemImage: "arrow.down.circle").foregroundStyle(.secondary)
                case .notChosen: Label("Not chosen for your Q2", systemImage: "minus.circle").foregroundStyle(.secondary)
                case .cantSync, nil: EmptyView()
                }

                Divider()
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 4) {
                    row("Taken", photo.created.formatted(date: .long, time: .shortened))
                    if let modified = photo.modified, modified > photo.created {
                        row("Edited", modified.formatted(date: .long, time: .shortened))
                    }
                    row("Size", "\(photo.pixelWidth) × \(photo.pixelHeight)")
                    row("Favourite", photo.isFavorite ? "Yes" : "No")
                    if photo.isHidden { row("Hidden", "Yes") }
                }
                .font(.callout)

                if !albums.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Albums").font(.headline)
                        ForEach(albums, id: \.self) { Text($0).font(.callout) }
                    }
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            Text(value).textSelection(.enabled)
        }
    }
}

extension PhotoAsset {
    /// The original file name, or "Photo" when Photos doesn't know it.
    var displayName: String { originalFileName ?? "Photo" }

    /// Width × height, for sorting the Size column.
    var pixelCount: Int { pixelWidth * pixelHeight }
}

extension PhotoAlbumKind {
    /// The SF Symbol for an album of this kind, on the Photos tab and in
    /// the Albums browser.
    var symbolName: String {
        switch self {
        case .favorites: "heart"
        case .recentlyAdded: "clock"
        case .mediaType: "square.stack"
        case .hidden: "eye.slash"
        case .user: "rectangle.stack"
        }
    }

    /// The kind in words, shown when hovering over the album list's icon.
    var kindName: String {
        switch self {
        case .favorites: "Favorites"
        case .recentlyAdded: "Recently Added"
        case .mediaType: "Media Type"
        case .hidden: "Hidden"
        case .user: "Album"
        }
    }
}

/// The Albums browser's marks and lookups, kept until something they depend
/// on changes, like `MusicTabCache`. A class held in `@State`: updating it
/// doesn't redraw the view.
final class PhotoBrowserCache {

    /// Everything the data depends on.
    struct Key: Equatable {
        /// `PhotoLibraryModel.loadCount`, not the library (big to compare).
        var libraryLoad: Int
        /// The Q2 compared with, when its record was taken and how many
        /// photos it records.
        var device: String?
        var checkedAt: Date?
        var onQ2Count: Int?
        /// Its applied photo settings (what "next sync" means).
        var settings: PhotoSelection?
    }

    /// All Photos' ID in the album list.
    static let allID = "all"

    /// The album list's order, as in Photos' sidebar: Favorites, Recently
    /// Added and Hidden, then the media types, then the user's albums (the
    /// last two under headings).
    static func listOrder(_ albums: [PhotoAlbum]) -> [PhotoAlbum] {
        let kinds: [[PhotoAlbumKind]] = [[.favorites, .recentlyAdded, .hidden], [.mediaType], [.user]]
        return kinds.flatMap { kinds in albums.filter { kinds.contains($0.kind) } }
    }

    /// What the list, table and Photo Info read.
    struct Values {
        let marks: PhotoMarks
        /// Each album's On Q2 marks, by album ID (`allID` for All Photos);
        /// empty without a Q2.
        let groupMarks: [String: GroupMarks]
        let assetsByID: [String: PhotoAsset]
        /// All Photos: every photo except hidden ones, like Photos.
        let allPhotos: [PhotoAsset]

        init(library: PhotoLibraryContents, record: CardContentsRecord?, selection: PhotoSelection?) {
            let marks = PhotoMarks(record: record, selection: selection, library: library)
            let assetsByID = library.assetsByID
            self.marks = marks
            self.assetsByID = assetsByID
            let allPhotos = library.assets.filter { !$0.isHidden }
            self.allPhotos = allPhotos
            var groupMarks: [String: GroupMarks] = [:]
            if marks.hasQ2 {
                groupMarks[PhotoBrowserCache.allID] = marks.groupMarks(of: allPhotos.map(\.id))
                for album in library.albums { groupMarks[album.id] = marks.groupMarks(of: album.assetIDs) }
            }
            self.groupMarks = groupMarks
        }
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

/// "Reading your Photos library…" while the library is read: a spinner, or
/// during a first read a bar with the count and `PhotoReadProgress.onceNote`.
/// Used by the sidebar's Photos browser, the Q2 page's Photos tab and the
/// sync sheet.
struct PhotoReadProgressView: View {
    let progress: PhotoReadProgress?

    var body: some View {
        if let progress {
            VStack(spacing: 8) {
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                    .frame(width: 280)
                Text(PhotoReadProgress.readingText(progress))
                    .multilineTextAlignment(.center)
            }
        } else {
            ProgressView(PhotoReadProgress.readingText(nil))
        }
    }
}
