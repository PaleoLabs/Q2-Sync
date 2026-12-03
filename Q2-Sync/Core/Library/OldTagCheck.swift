//
//  OldTagCheck.swift
//  Q2-Sync › Core › Library
//
//  PURPOSE
//  Finds MP3s whose tags are ID3v2.2, the version iTunes 7 and earlier
//  wrote. Music reads them fine, but the Q2 shows these songs under
//  "Unknown Artist" (#150). Q2 Pod 1.9.9 and later read them (#155), so
//  `advice(for:)` decides from your cards' firmware whether to flag them
//  and what to say. Q2 Sync copies song files unchanged, so the other fix
//  is in Music: File → Convert → Convert ID3 Tags… → v2.3.
//
//  HOW IT FITS
//  `LibraryModel` runs `oldTagTrackIDs(in:)` in the background after each
//  library read. The sidebar footer counts the songs and Song Info flags
//  one. Reading Music's library itself never opens song files; this check
//  reads only the first 10 bytes of each MP3, and never writes.
//

import Foundation

/// Spots MP3s tagged with ID3v2.2.
enum OldTagCheck {

    /// The first Q2 Pod release that reads ID3v2.2 tags.
    static let firstQ2PodReadingOldTags = FirmwareVersion("1.9.9")!

    /// Whether to flag old tags, and what to tell the user.
    enum Advice: Equatable, Sendable {
        /// Every Q2 reads them: don't flag.
        case none
        /// Every Q2 runs Q2 Pod, some older than 1.9.9 (or the version
        /// isn't known): updating the firmware fixes it.
        case updateQ2Pod
        /// Stock firmware, or no Q2 set up: convert the tags in Music.
        case convertTags

        /// Shown in the footer's tooltip and Song Info; `nil` for `.none`.
        var text: String? {
            switch self {
            case .none:
                return nil
            case .updateQ2Pod:
                return "Q2 Pod before 1.9.9 can't read these old MP3 tags (ID3v2.2) and lists the songs under Unknown Artist. "
                    + "Q2 Pod 1.9.9 and later read them: update your Q2, then run Update Library on it once. "
                    + "Or select the songs in Music and choose File → Convert → Convert ID3 Tags…, then v2.3; "
                    + "the next sync copies them again."
            case .convertTags:
                return "The Q2 may not read these old MP3 tags (ID3v2.2) and list the songs under Unknown Artist. "
                    + "To fix them, select the songs in Music and choose File → Convert → Convert ID3 Tags…, then v2.3. "
                    + "The next sync copies them again. (Q2 Pod 1.9.9 and later read them as they are.)"
            }
        }
    }

    /// What to say about old tags, given the Q2s set up on this Mac.
    ///
    /// A card counts as reading them only when it's known to run Q2 Pod and
    /// its Installed version (set when you type it or install firmware) is 1.9.9 or
    /// later. Any stock card, or a card whose firmware is in doubt, means
    /// converting the tags, which works on every firmware.
    ///
    /// - Parameter devices: The known cards.
    static func advice(for devices: [KnownDevice]) -> Advice {
        guard !devices.isEmpty else { return .convertTags }
        var needsUpdate = false
        for device in devices {
            guard device.knownFirmware == .q2Pod else { return .convertTags }
            let version = device.installedFirmwareVersion.flatMap(FirmwareVersion.init)
            if version.map({ $0 < firstQ2PodReadingOldTags }) ?? true { needsUpdate = true }
        }
        return needsUpdate ? .updateQ2Pod : .none
    }

    /// The ID3v2 major version at the start of a file: 2, 3 or 4, or `nil`
    /// when the file has no ID3v2 tag or can't be read.
    ///
    /// - Parameter url: The song file.
    /// - Side effects: Reads the first 10 bytes of the file. Never writes.
    static func id3MajorVersion(of url: URL) -> Int? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 10) else { return nil }
        return id3MajorVersion(header: header)
    }

    /// The ID3v2 major version in a header's first bytes (see above).
    ///
    /// - Parameter header: The file's first bytes ("ID3", major, minor, flags, size).
    static func id3MajorVersion(header: Data) -> Int? {
        let bytes = [UInt8](header.prefix(10))
        guard bytes.count == 10, bytes[0] == 0x49, bytes[1] == 0x44, bytes[2] == 0x33 else { return nil }
        let major = Int(bytes[3])
        return (2...4).contains(major) ? major : nil
    }

    /// The songs whose files carry ID3v2.2 tags.
    ///
    /// Only songs that can sync and whose file ends in `.mp3` are read;
    /// other formats don't use ID3.
    ///
    /// - Parameter tracks: The library's songs.
    /// - Returns: Their IDs.
    /// - Side effects: Reads the first 10 bytes of each MP3. Never writes.
    static func oldTagTrackIDs(in tracks: [Track]) -> Set<PersistentID> {
        var ids = Set<PersistentID>()
        for track in tracks where track.isCopyable {
            guard let url = track.fileURL, url.pathExtension.lowercased() == "mp3" else { continue }
            if id3MajorVersion(of: url) == 2 { ids.insert(track.id) }
        }
        return ids
    }
}
