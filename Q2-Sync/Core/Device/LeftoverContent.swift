//
//  LeftoverContent.swift
//  Q2-Sync › Core › Device
//
//  PURPOSE
//  Finds audiobooks, podcasts and photos Q2 Sync copied under one firmware
//  that are still on the card after the Q2 switched to a firmware that
//  can't use them (e.g. Q2 Pod → stock), so the Q2's tabs and Ready to
//  Sync can say how much is left and where (#149).
//
//  HOW IT FITS
//  `DeviceMonitor` runs `LeftoverContentFinder.find` when it reads the
//  card's manifest, off the main thread. Q2 Sync never deletes these
//  files: syncing on a firmware without the kind doesn't touch its
//  folder, and the user deletes them in Finder or keeps them for switching
//  back. If they're deleted and the Q2 goes back to that firmware, the
//  next sync copies them again (a recorded file missing from the card is
//  copied, or its record dropped).
//
//  Only files the manifest records and that are still on the card count,
//  so files the user put there themselves are never included.
//

import Foundation

/// A kind of content that only some firmware can use.
enum FirmwareContentKind: String, CaseIterable, Sendable, Identifiable {
    case audiobooks, podcasts, photos

    var id: Self { self }

    /// Lower-case plural for sentences: "audiobooks".
    var noun: String { rawValue }

    /// The profile's card folder for this kind, or `nil` if that firmware
    /// can't use it.
    func folderName(in profile: DeviceProfile) -> String? {
        switch self {
        case .audiobooks: return profile.audiobooksFolderName
        case .podcasts: return profile.podcastsFolderName
        case .photos: return profile.photosFolderName
        }
    }

    /// The card paths of every file the manifest records for this kind.
    func recordedFiles(in manifest: SyncManifest) -> [(path: CardPath, size: UInt64)] {
        switch self {
        case .audiobooks:
            return (manifest.audiobooks ?? [:]).values.flatMap { $0.files.map { ($0.path, $0.cardSize) } }
        case .podcasts:
            return (manifest.podcasts ?? [:]).values.map { ($0.path, $0.cardSize) }
        case .photos:
            return (manifest.photos ?? [:]).values.map { ($0.path, $0.cardSize) }
        }
    }
}

/// Content of one kind left on the card by another firmware.
struct LeftoverContent: Equatable, Sendable, Identifiable {
    /// What it is.
    let kind: FirmwareContentKind
    /// The firmware it was synced for (the one that can use it).
    let firmware: FirmwareKind
    /// Its card folder, e.g. `Audiobooks`.
    let folder: CardPath
    /// Size on the card of the recorded files still there.
    let bytes: UInt64

    var id: FirmwareContentKind { kind }

    /// e.g. "11.1 GB".
    var sizeText: String { Int64(bytes).formatted(ByteCountFormatStyle(style: .file)) }
}

/// Finds `LeftoverContent`. Pure apart from the listing it's given.
enum LeftoverContentFinder {

    /// - Parameters:
    ///   - profile: The card's current firmware.
    ///   - manifest: The card's manifest.
    ///   - listFolder: The files now in a card folder (and below), as
    ///     `CardLayout.caseKey`s of their card paths, or `nil` if the
    ///     folder isn't there.
    /// - Returns: One entry per kind the current firmware can't use, that
    ///   another firmware can, whose folder is on the card with recorded
    ///   files still in it. In `FirmwareContentKind` order.
    static func find(profile: DeviceProfile, manifest: SyncManifest,
                     listFolder: (CardPath) -> Set<String>?) -> [LeftoverContent] {
        FirmwareContentKind.allCases.compactMap { kind in
            guard kind.folderName(in: profile) == nil else { return nil }
            for firmware in FirmwareKind.allCases where firmware != profile.firmware {
                guard let folder = kind.folderName(in: firmware.profile),
                      let present = listFolder(folder) else { continue }
                let prefix = CardLayout.caseKey(folder) + "/"
                let bytes = kind.recordedFiles(in: manifest).reduce(UInt64(0)) { sum, file in
                    let key = CardLayout.caseKey(file.path)
                    return key.hasPrefix(prefix) && present.contains(key) ? sum + file.size : sum
                }
                if bytes > 0 {
                    return LeftoverContent(kind: kind, firmware: firmware, folder: folder, bytes: bytes)
                }
            }
            return nil
        }
    }

    /// Lists a card folder's files for `find`, from the real card.
    ///
    /// - Parameters:
    ///   - folder: The card folder, e.g. `Audiobooks`.
    ///   - cardRoot: The card's root folder.
    /// - Returns: The case keys of the files' card paths, or `nil` if the
    ///   folder isn't there. Hidden files are skipped.
    static func listFiles(in folder: CardPath, cardRoot: URL) -> Set<String>? {
        let url = cardRoot.appending(path: folder, directoryHint: .isDirectory)
        var isFolder: ObjCBool = false
        // Relative paths, so a card root reached through a symlink can't
        // throw off where each file's card path starts.
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue,
              let walker = FileManager.default.enumerator(atPath: url.path) else { return nil }
        var keys = Set<String>()
        while let relative = walker.nextObject() as? String {
            guard !relative.split(separator: "/").contains(where: { $0.hasPrefix(".") }),
                  walker.fileAttributes?[.type] as? FileAttributeType == .typeRegular else { continue }
            keys.insert(CardLayout.caseKey("\(folder)/\(relative)"))
        }
        return keys
    }

    /// One sentence for Ready to Sync, e.g. "The card still has 11.1 GB of
    /// audiobooks and 2 GB of podcasts from Q2 Pod. Stock firmware can't
    /// use them. You can delete them in Finder, or keep them for switching
    /// back." `nil` if there's nothing left.
    static func summary(_ leftovers: [LeftoverContent], current: FirmwareKind) -> String? {
        guard !leftovers.isEmpty else { return nil }
        let parts = leftovers.map { "\($0.sizeText) of \($0.kind.noun)" }
        let list = parts.count <= 2 ? parts.joined(separator: " and ")
            : parts.dropLast().joined(separator: ", ") + " and " + parts.last!
        let firmwares = Array(Set(leftovers.map(\.firmware))).sorted { $0.rawValue < $1.rawValue }
        let from = firmwares.map(\.displayName).joined(separator: " and ")
        return "The card still has \(list) from \(from). \(sentenceName(current)) can't use them. You can delete them in Finder, or keep them for switching back."
    }

    /// One sentence for a tab, e.g. "The card still has 11.1 GB of
    /// audiobooks from Q2 Pod in the Audiobooks folder. Stock firmware
    /// can't use them. You can delete them in Finder, or keep them for
    /// switching back."
    static func tabMessage(_ leftover: LeftoverContent, current: FirmwareKind) -> String {
        "The card still has \(leftover.sizeText) of \(leftover.kind.noun) from \(leftover.firmware.displayName) in the \(leftover.folder) folder. \(sentenceName(current)) can't use them. You can delete them in Finder, or keep them for switching back."
    }

    /// The firmware's name as a sentence's subject: "Stock firmware",
    /// "Q2 Pod".
    private static func sentenceName(_ firmware: FirmwareKind) -> String {
        firmware == .stock ? "Stock firmware" : firmware.displayName
    }
}
