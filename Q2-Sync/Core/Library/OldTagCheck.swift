//
//  OldTagCheck.swift
//  Q2-Sync › Core › Library
//
//  PURPOSE
//  Finds MP3s whose tags are ID3v2.2, the version iTunes 7 and earlier
//  wrote. Music reads them fine, but the Q2 shows these songs under
//  "Unknown Artist" (#150). Q2 Sync copies song files unchanged, so the fix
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

    /// What the user should do, shown in the footer's tooltip and Song Info.
    static let fixText = "The Q2 can't read these old MP3 tags (ID3v2.2) and lists the songs under Unknown Artist. "
        + "To fix them, select the songs in Music and choose File → Convert → Convert ID3 Tags…, then v2.3. "
        + "The next sync copies them again."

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
