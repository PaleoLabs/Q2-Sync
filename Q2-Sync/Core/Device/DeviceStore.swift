//
//  DeviceStore.swift
//  Q2-Sync › Core › Device
//
//  PURPOSE
//  Remembers which cards the user confirmed as their Q2 (by volume UUID),
//  which firmware each runs, and the security-scoped bookmark that lets the
//  sandboxed app write to that card. Also remembers drives the user said
//  are NOT a Q2, so we don't keep asking.
//
//  HOW IT FITS
//  `DeviceMonitor` loads the store at launch and saves it whenever the user
//  confirms or forgets a device. Saved as a small JSON file in the app's
//  sandbox container (Application Support), never on the card or in ~/Music.
//
//  SECURITY-SCOPED BOOKMARKS (explained)
//  A sandboxed app may only touch files the user picked in an Open panel.
//  To keep that permission after the app quits, we save a "bookmark": an
//  opaque blob of data that macOS can turn back into a URL *with* the
//  permission attached. Before using it we call
//  `startAccessingSecurityScopedResource()`, and afterwards
//  `stopAccessingSecurityScopedResource()`.
//

import Foundation
import Observation

/// A card the user confirmed is their Q2.
struct KnownDevice: Codable, Hashable, Identifiable, Sendable {

    /// The card's volume UUID. This is how we recognise it.
    let volumeUUID: String

    /// The name the app shows: the card's volume name, kept up to date by
    /// `followVolumeName` when the card connects or is renamed.
    var name: String

    /// Which firmware the Q2 runs. The user can change this later.
    var firmware: FirmwareKind

    /// Security-scoped bookmark granting write access to the card root.
    var bookmarkData: Data

    /// When the user first confirmed this card.
    let addedDate: Date

    /// `false` until a sync has completed. Until then, automatic syncs
    /// stop for review instead of applying (a safety rule).
    var hasCompletedFirstSync: Bool

    /// What happens when this card connects. Optional for the same reason
    /// as `selection`; `nil` means the default, `.ask`.
    var autoSync: AutoSyncMode?

    /// The firmware version the user typed in (the Q2 shows it under About
    /// as "CFW. Version"), used for update checks. Optional.
    var installedFirmwareVersion: String?

    /// The last firmware release the user dismissed, e.g. "1.8.5".
    var dismissedFirmwareRelease: String?

    /// `true` once the user chose "Don't ask again for this Q2" in the
    /// install sheet's stock-first step. Optional so older files load;
    /// `nil` means ask. Use `asksForStockFirmware`.
    var stockFirmwareQuestionOff: Bool?

    /// Whether installing Q2 Pod first asks for Shanling's firmware when no
    /// copy is saved on the Mac (the default).
    var asksForStockFirmware: Bool { !(stockFirmwareQuestionOff ?? false) }

    /// Firmware Q2 Sync put on this card that the Q2 hasn't been confirmed
    /// to have installed yet. Next time the card connects, the app asks
    /// whether the update finished (the card can't tell us).
    var pendingFirmwareInstall: PendingFirmwareInstall?

    /// The firmware this Q2 is known to run, or `nil` while that's in doubt:
    /// the other firmware is on the card and you haven't said whether the Q2
    /// installed it. (A waiting update of the same firmware leaves no doubt.)
    var knownFirmware: FirmwareKind? {
        if let pending = pendingFirmwareInstall, pending.image.kind != firmware { return nil }
        return firmware
    }

    /// Whether to put a `cover.jpg` in each album folder. Optional so
    /// older files load; `nil` means on (the default).
    var albumCovers: Bool?

    /// The album-covers setting, with its default (on: most Apple Music
    /// artwork isn't inside the song files, so without covers the Q2 shows
    /// none). Turning it on adds covers at the next sync; turning it off
    /// removes Q2 Sync's covers then.
    var effectiveAlbumCovers: Bool { albumCovers ?? true }

    /// Keep only new or changed playlists in the import folder, so the
    /// Q2's Import is quick. Optional so older files load; `nil` means off.
    var importOnlyChangedPlaylists: Bool?

    /// The setting, with its default (off: every playlist stays in the
    /// import folder, so none can miss the Q2's Import).
    var effectiveImportOnlyChangedPlaylists: Bool { importOnlyChangedPlaylists ?? false }

    /// Put every playlist up for import at the next sync (one time).
    var reimportAllPlaylists: Bool?

    /// The auto-sync setting, with its default.
    var effectiveAutoSync: AutoSyncMode { autoSync ?? .ask }

    /// What the user chose to sync to this device.
    ///
    /// Optional so that `devices.json` files saved before this property
    /// existed still load: Swift's automatic `Codable` treats a missing
    /// optional key as `nil` instead of failing. Use `effectiveSelection`.
    var selection: SyncSelection?

    /// The selection, or an empty one if none was saved yet.
    var effectiveSelection: SyncSelection { selection ?? SyncSelection() }

    /// What the Audiobooks tab is set to. Optional so older `devices.json`
    /// files still load. Use `effectiveAudiobooks`.
    var audiobooks: AudiobookSelection?

    /// The audiobook settings, or the default (off) if none were saved.
    var effectiveAudiobooks: AudiobookSelection { audiobooks ?? AudiobookSelection() }

    /// What the Podcasts tab is set to. Optional so older `devices.json`
    /// files still load. Use `effectivePodcasts`.
    var podcasts: PodcastSelection?

    /// The podcast settings, or the default (off) if none were saved.
    var effectivePodcasts: PodcastSelection { podcasts ?? PodcastSelection() }

    /// What the Photos tab is set to. Optional so older `devices.json`
    /// files still load. Use `effectivePhotos`.
    var photos: PhotoSelection?

    /// The photo settings, or the default (off) if none were saved.
    var effectivePhotos: PhotoSelection { photos ?? PhotoSelection() }

    var id: String { volumeUUID }

    /// This device's firmware profile.
    var profile: DeviceProfile { firmware.profile }

    /// Takes the card's current volume name, so a card renamed in Finder
    /// is shown by its new name. The card is still recognised by its UUID.
    ///
    /// - Parameter volumeName: The name of the mounted volume with this
    ///   device's UUID. A blank name is ignored.
    /// - Returns: `true` if `name` changed (and so needs saving).
    mutating func followVolumeName(_ volumeName: String) -> Bool {
        guard volumeName != name,
              !volumeName.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        name = volumeName
        return true
    }
}

/// A firmware file Q2 Sync placed on the card as `update.tar`.
struct PendingFirmwareInstall: Codable, Hashable, Sendable {
    /// What the file is.
    let image: FirmwareImageInfo
    /// When it was put on the card.
    let placedAt: Date
}

/// Persistent list of known and ignored devices.
///
/// A `class` (not a `struct`) because the app shares one instance. It's
/// only used from the main thread via `DeviceMonitor`, so it doesn't need
/// to be `Sendable`. Observable so views reading the known devices through
/// `DeviceMonitor` (the sidebar's sections, say) update when one is saved.
@Observable
final class DeviceStore {

    /// The saved file's structure.
    private struct FileFormat: Codable {
        var knownDevices: [KnownDevice] = []
        var ignoredVolumeUUIDs: Set<String> = []
    }

    /// Where the JSON is saved.
    let fileURL: URL

    /// In-memory contents.
    private var contents = FileFormat()

    /// All confirmed devices.
    var knownDevices: [KnownDevice] { contents.knownDevices }

    /// Creates a store, loading any existing file.
    ///
    /// - Parameter directory: Folder to save in. Defaults to the app's
    ///   Application Support folder (inside the sandbox container). Tests
    ///   pass a temp folder.
    init(directory: URL = DeviceStore.defaultDirectory) {
        self.fileURL = directory.appending(path: "devices.json")
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(FileFormat.self, from: data) {
            contents = decoded
        }
        // A missing or unreadable file just means "no devices yet".
    }

    /// `~/Library/Containers/<app>/Data/Library/Application Support/Q2 Sync`
    /// when sandboxed.
    static var defaultDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "Q2 Sync", directoryHint: .isDirectory)
    }

    /// Finds a confirmed device by volume UUID.
    func device(withUUID uuid: String) -> KnownDevice? {
        contents.knownDevices.first { $0.volumeUUID == uuid }
    }

    /// `true` if the user said this volume is not a Q2.
    func isIgnored(uuid: String) -> Bool {
        contents.ignoredVolumeUUIDs.contains(uuid)
    }

    /// Adds or replaces a confirmed device and saves.
    ///
    /// - Throws: File-system errors from saving.
    func upsert(_ device: KnownDevice) throws {
        contents.knownDevices.removeAll { $0.volumeUUID == device.volumeUUID }
        contents.knownDevices.append(device)
        contents.ignoredVolumeUUIDs.remove(device.volumeUUID)
        try save()
    }

    /// Saves access the user just granted to a card, and saves.
    ///
    /// A card set up for the first time gets a new record. A card that's
    /// already known (**Grant Access…** on its page) keeps its record:
    /// only the bookmark, name and firmware change, so its selection,
    /// settings, added date and first-sync state stay.
    ///
    /// - Parameters:
    ///   - uuid: The card's volume UUID.
    ///   - name: The card's volume name.
    ///   - firmware: The firmware the user said (or kept) for it.
    ///   - bookmarkData: The new security-scoped bookmark.
    /// - Returns: The saved record.
    /// - Throws: File-system errors from saving.
    @discardableResult
    func rememberAccess(uuid: String, name: String, firmware: FirmwareKind,
                        bookmarkData: Data) throws -> KnownDevice {
        var record: KnownDevice
        if let existing = device(withUUID: uuid) {
            record = existing
            record.bookmarkData = bookmarkData
            record.firmware = firmware
            _ = record.followVolumeName(name)
        } else {
            record = KnownDevice(volumeUUID: uuid, name: name, firmware: firmware,
                                 bookmarkData: bookmarkData, addedDate: .now,
                                 hasCompletedFirstSync: false)
        }
        try upsert(record)
        return record
    }

    /// Forgets a device (its bookmark and settings) and saves.
    /// Nothing on the card is touched.
    func forget(uuid: String) throws {
        contents.knownDevices.removeAll { $0.volumeUUID == uuid }
        try save()
    }

    /// Remembers that a volume is not a Q2, and saves.
    func ignore(uuid: String) throws {
        contents.ignoredVolumeUUIDs.insert(uuid)
        try save()
    }

    /// Clears the "not a Q2" list so those drives are offered again.
    func clearIgnored() throws {
        contents.ignoredVolumeUUIDs.removeAll()
        try save()
    }

    /// Writes the JSON file atomically (temp file + rename).
    ///
    /// - Side effects: Creates the directory if needed; writes one file in
    ///   the app's own container.
    private func save() throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(contents).write(to: fileURL, options: .atomic)
    }
}
