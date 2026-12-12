//
//  DevicePhotosView.swift
//  Q2-Sync › Views
//
//  PURPOSE
//  The Q2's Photos tab, shaped like Finder's iPod Photos tab: "Sync photos
//  onto <Q2>", where from (the Photos library; a chosen folder comes
//  later), all photos and albums or only the ticked ones, "Only
//  favorites", "Automatically include photos from", and the albums list.
//
//  HOW IT FITS
//  Shown by `DeviceView`. Changes are edits until Apply (the Sync bar
//  below every tab). Albums come from `PhotoLibraryModel`, access from
//  `PhotosAccess`. The list (`ChecklistTableView`) is in the sidebar's
//  Photos browser order: Favorites, Recently Added, Hidden, then Media
//  Types and My Albums under headings (folders flattened, the folder
//  shown under the title). "All photos and albums" ticks your own albums
//  only, plus photos in no album (loose in Photos/, so All Photos on the
//  Q2 shows everything). PhotoKit can't read People or Recently Deleted.
//  Photos need Q2 Pod; on stock firmware the tab says so.
//

import AppKit
import SwiftUI

struct DevicePhotosView: View {

    let connected: ConnectedDevice
    let devices: DeviceMonitor

    @Environment(AutoSyncController.self) private var autoSync

    @State private var searchText = ""

    private var model: PhotoLibraryModel { autoSync.photos }
    private var access: PhotosAccess { autoSync.photosAccess }

    private var settings: PhotoSelection {
        devices.shownSyncSettings?.photos ?? connected.device.effectivePhotos
    }

    var body: some View {
        Group {
            if connected.device.profile.photosFolderName == nil {
                FirmwareNeededView(title: "Photo Sync Needs Q2 Pod", systemImage: "photo.on.rectangle",
                                   message: "Shanling's firmware has no photo viewer, so Q2 Sync only syncs photos to a Q2 running Q2 Pod.",
                                   kind: .photos, connected: connected, devices: devices)
            } else {
                switch access.status {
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
                        Button("Open Privacy Settings…") { access.openPrivacySettings() }
                        Button("Check Again") { Task { await model.load() } }
                    }
                case .allowed:
                    albumsView
                }
            }
        }
        // Fill the space below the tabs, so a message centers both ways
        // like Music Is Off; lists fill it anyway (#174).
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await model.load() }
    }

    // MARK: - Albums

    @ViewBuilder
    private var albumsView: some View {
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
        case .loaded(let library):
            VStack(spacing: 0) {
                header
                VStack(spacing: 0) {
                    HStack {
                        Text("Albums").font(.headline)
                        Spacer()
                        FilterTextField(text: $searchText, prompt: "Search Albums", field: .photosTab)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                    Divider()
                    albumList(library)
                }
                // Like Finder: photos off dims everything below the box.
                .disabled(!settings.isEnabled)
                Divider()
                footer(library)
            }
        }
    }

    /// "Sync photos onto [Q2]", source, all or selected, and the options.
    private var header: some View {
        SyncSectionHeader(
            title: "Sync photos onto \(connected.device.name)",
            isEnabled: Binding(get: { settings.isEnabled },
                               set: { on in devices.editSyncSettings { $0.photos.isEnabled = on } }),
            choice: Binding(get: { settings.includesAll },
                            set: { all in devices.editSyncSettings { $0.photos.includesAll = all } }),
            options: [
                SyncChoiceOption(label: "All photos and albums", value: true),
                SyncChoiceOption(label: "Selected albums", value: false),
            ]) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("Copy photos from:")
                    sourceMenu
                }
                Picker("Automatically include photos from:", selection: Binding(
                    get: { settings.recentWindow },
                    set: { window in devices.editSyncSettings { $0.photos.recentWindow = window } })) {
                    Text("No photos").tag(PhotoRecentWindow?.none)
                    Divider()
                    ForEach(PhotoRecentWindow.allCases, id: \.self) { window in
                        Text(window.title.prefix(1).uppercased() + window.title.dropFirst())
                            .tag(PhotoRecentWindow?.some(window))
                    }
                }
                .fixedSize()
                .disabled(settings.includesAll)
                .help("Under Selected albums, also copies photos taken in this period, loose in the Photos folder (All Photos on the Q2), unless a ticked album already has them.")
                Toggle("Only favorites", isOn: Binding(
                    get: { settings.onlyFavorites },
                    set: { on in devices.editSyncSettings { $0.photos.onlyFavorites = on } }))
                    .toggleStyle(.checkbox)
                    .help("Copies only photos marked as favorites, within the albums chosen.")
            }
            .padding(.leading, 22)
            .disabled(!settings.isEnabled)
            if !settings.isEnabled && hasQ2SyncPhotos {
                SyncSectionNote(text: "Photos are off. When you sync, the review lets you remove the photos Q2 Sync put on this card.",
                                systemImage: "exclamationmark.triangle", color: .orange)
            } else if access.status == .allowed(limited: true) {
                HStack {
                    SyncSectionNote(text: "Q2 Sync can only see the photos you picked for it.",
                                    systemImage: "info.circle")
                    Button("Change…") { access.openPrivacySettings() }
                }
            } else {
                Text("Photos are copied sized for the Q2's screen, without location data. The Q2 shows up to 500 photos per album, and in All Photos.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help("People and Recently Deleted can't be read by other apps, so they aren't listed. Q2 Sync never changes your Photos library.")
            }
        }
    }

    /// Where photos come from. Only the Photos library for now. A pop-up
    /// menu like Finder's: Photos with its app icon and a tick, then
    /// "Choose Folder…" (not yet available, so it can't be picked).
    private var sourceMenu: some View {
        Picker("Copy photos from:", selection: .constant(0)) {
            Label { Text("Photos") } icon: { Image(nsImage: Self.photosAppIcon) }
                .tag(0)
            Divider()
            Text("Choose Folder… (Coming Later)")
                .tag(1)
                .selectionDisabled()
        }
        .labelsHidden()
        .fixedSize()
        .help("Copying photos from a folder instead of your Photos library is planned for a later version.")
    }

    /// The Photos app's icon at menu size (a generic photo icon if Photos
    /// can't be found).
    private static let photosAppIcon: NSImage = {
        let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Photos")
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSImage(systemSymbolName: "photo.on.rectangle", accessibilityDescription: nil)
            ?? NSImage()
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }()

    /// `true` if the card holds photos Q2 Sync copied there.
    private var hasQ2SyncPhotos: Bool {
        !(devices.cardManifest?.photos?.isEmpty ?? true)
    }

    private func albumList(_ library: PhotoLibraryContents) -> some View {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let shown = query.isEmpty ? library.albums : library.albums.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || $0.folderPath.contains { $0.localizedCaseInsensitiveContains(query) }
        }
        // The sidebar's Photos browser order: Favorites, Recently Added and
        // Hidden, then Media Types and My Albums under headings.
        let ordered = PhotoBrowserCache.listOrder(shown)
        let mediaTypes = ordered.filter { $0.kind == .mediaType }.map(\.id)
        let user = ordered.filter { $0.kind == .user }.map(\.id)
        var headings: [String: String] = [:]
        if let first = mediaTypes.first { headings[first] = "Media Types" }
        if let first = user.first { headings[first] = "My Albums" }
        return Group {
            if shown.isEmpty {
                if query.isEmpty {
                    ContentUnavailableView("No Albums", systemImage: "photo.on.rectangle",
                                           description: Text(settings.includesAll
                                                             ? "Every photo in your library is copied, loose in the Photos folder."
                                                             : "Make albums in Photos to choose what to copy."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView.search(text: searchText)
                        // Fill the list's space so the footer stays at the bottom (#120).
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                // AppKit, not a SwiftUI `List`: the same checklist as the
                // Q2 page's Music tab (see `ChecklistTableView`).
                ChecklistTableView(rows: ordered.map(checklistRow), title: "Album",
                                   ticked: Set(ordered.filter(settings.isTicked).map(\.id)),
                                   headings: headings,
                                   columns: [.count("Photos")],
                                   isEnabled: !settings.includesAll) { id, isOn, isForAll in
                    // ⌘-click: every album shown under the same heading
                    // takes the box's new state (all shown above them).
                    let ids: Set<String>
                    if !isForAll {
                        ids = [id]
                    } else if mediaTypes.contains(id) {
                        ids = Set(mediaTypes)
                    } else if user.contains(id) {
                        ids = Set(user)
                    } else {
                        ids = Set(ordered.map(\.id))
                    }
                    devices.editSyncSettings { $0.photos.setTicked(isOn, ids: ids) }
                }
            }
        }
    }

    /// An album as a checklist row: its kind's icon, title, the Photos
    /// folder it's in, a warning past the Q2's 500 a grid, and its count.
    private func checklistRow(_ album: PhotoAlbum) -> ChecklistRow {
        let count = album.assetIDs.count
        let note = count > PhotoPlanner.maximumPerGrid
            ? ChecklistRow.Note(icon: TableIcon(symbol: "exclamationmark.triangle", color: .systemOrange,
                                                help: "The Q2 shows only the first \(PhotoPlanner.maximumPerGrid) photos of an album. All are copied."))
            : nil
        return ChecklistRow(id: album.id, title: album.title,
                            subtitle: album.folderPath.isEmpty ? nil : album.folderPath.joined(separator: " › "),
                            symbol: album.kind.symbolName, symbolHelp: album.kind.kindName,
                            columns: [count.formatted()], note: note,
                            toolTip: album.kind == .hidden ? "Hidden photos are copied only when you tick this album." : nil)
    }

    private func footer(_ library: PhotoLibraryContents) -> some View {
        let wanted = PhotoPlanner.wantedKeys(library: library, selection: settings) ?? [:]
        // Photos already on the card count at their real size, like the
        // capacity bar; only the ones still to copy are estimated (#107).
        let size = PhotoPlanner.cardBytes(of: wanted.keys, records: devices.cardManifest?.photos ?? [:])
        let sizeText = Int64(size.bytes).formatted(ByteCountFormatStyle(style: .file))
        return HStack(spacing: 12) {
            Image(systemName: "photo").foregroundStyle(.secondary)
            Text(pluralized(wanted.count, "photo")).fontWeight(.medium)
            Text(size.estimated > 0 ? "about " + sizeText : sizeText)
                .foregroundStyle(.secondary)
                .help(size.estimated > 0
                      ? "Photos on the card count at their size there. The size of the \(pluralized(size.estimated, "photo")) still to copy is estimated: the copies are made as they're written to the card."
                      : "What these photos take on the card.")
            Spacer()
            Text("\(pluralized(library.assets.count, "photo")) in your library")
                .foregroundStyle(.secondary)
            // Like the Music tab's (#128): only when a listed album is
            // ticked, not albums no longer in Photos (#176).
            if settings.isEnabled && !settings.includesAll
                && !settings.albumIDs.isDisjoint(with: library.albums.map(\.id)) {
                Button("Deselect All") {
                    devices.editSyncSettings { $0.photos.albumIDs = [] }
                }
                .help("Untick every album on this tab. To untick only one group, ⌘-click a checkbox.")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.bar)
    }
}
