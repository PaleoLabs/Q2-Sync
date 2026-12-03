//
//  OldTagCheckTests.swift
//  Q2-Sync › Tests
//
//  PURPOSE
//  Unit tests for spotting MP3s with ID3v2.2 tags, which the Q2 lists
//  under "Unknown Artist" (#150), and for deciding from your Q2s'
//  firmware whether to flag them (#155).
//
//  SAFETY
//  Temporary folders only. Never touches the Music library.
//

import Foundation
import Testing
@testable import Q2SyncCore

@Suite("Old MP3 tags (ID3v2.2)")
struct OldTagCheckTests {

    /// A file that starts with an ID3v2 header of this major version.
    private func song(_ name: String, major: UInt8?, in folder: URL) throws -> URL {
        let url = folder.appending(path: name)
        var bytes: [UInt8] = major.map { [0x49, 0x44, 0x33, $0, 0, 0, 0, 0, 0, 0] } ?? [0xFF, 0xFB, 0x90, 0x00]
        bytes += [UInt8](repeating: 0, count: 32)
        try Data(bytes).write(to: url)
        return url
    }

    private func track(_ id: String, _ url: URL?, _ availability: TrackAvailability = .available) -> Track {
        Track(id: id, title: id, artist: "Artist", albumArtist: nil, album: "Album", genre: nil,
              trackNumber: 1, discNumber: 1, discCount: 1, isCompilation: false, durationSeconds: 60,
              fileSize: 42, fileURL: url, fileKind: "MPEG audio file", modifiedDate: nil,
              availability: availability)
    }

    @Test("Reads the ID3v2 major version from the header")
    func headerVersion() {
        #expect(OldTagCheck.id3MajorVersion(header: Data([0x49, 0x44, 0x33, 2, 0, 0, 0, 0, 0, 0])) == 2)
        #expect(OldTagCheck.id3MajorVersion(header: Data([0x49, 0x44, 0x33, 3, 0, 0, 0, 0, 0, 0])) == 3)
        #expect(OldTagCheck.id3MajorVersion(header: Data([0x49, 0x44, 0x33, 4, 0, 0, 0, 0, 0, 0])) == 4)
        #expect(OldTagCheck.id3MajorVersion(header: Data([0x49, 0x44, 0x33, 9, 0, 0, 0, 0, 0, 0])) == nil)
        #expect(OldTagCheck.id3MajorVersion(header: Data([0xFF, 0xFB, 0x90, 0, 0, 0, 0, 0, 0, 0])) == nil)
        #expect(OldTagCheck.id3MajorVersion(header: Data([0x49, 0x44, 0x33])) == nil)
    }

    @Test("Finds only syncable MP3s tagged v2.2")
    func findsOldTags() throws {
        let folder = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tracks = [
            track("old", try song("old.mp3", major: 2, in: folder)),
            track("oldUpper", try song("Shout.MP3", major: 2, in: folder)),
            track("v23", try song("new.mp3", major: 3, in: folder)),
            track("v24", try song("newer.mp3", major: 4, in: folder)),
            track("noTag", try song("bare.mp3", major: nil, in: folder)),
            track("notMP3", try song("aac.m4a", major: 2, in: folder)),
            track("missing", folder.appending(path: "gone.mp3"), .fileMissing),
            track("noFile", nil, .cloudOnly),
        ]
        #expect(OldTagCheck.oldTagTrackIDs(in: tracks) == ["old", "oldUpper"])
    }

    private func card(_ firmware: FirmwareKind, _ version: String?) -> KnownDevice {
        var device = KnownDevice(volumeUUID: UUID().uuidString, name: "Q2", firmware: firmware, bookmarkData: Data(),
                                 addedDate: .now, hasCompletedFirstSync: true)
        device.installedFirmwareVersion = version
        return device
    }

    @Test("Q2 Pod 1.9.9 and later read old tags, so they aren't flagged")
    func newQ2PodNotFlagged() {
        #expect(OldTagCheck.advice(for: [card(.q2Pod, "1.9.9")]) == .none)
        #expect(OldTagCheck.advice(for: [card(.q2Pod, "v2.0"), card(.q2Pod, "1.10.0")]) == .none)
        #expect(OldTagCheck.Advice.none.text == nil)
    }

    @Test("Older or unknown Q2 Pod versions say to update")
    func oldQ2PodUpdates() {
        #expect(OldTagCheck.advice(for: [card(.q2Pod, "1.9.8")]) == .updateQ2Pod)
        #expect(OldTagCheck.advice(for: [card(.q2Pod, nil)]) == .updateQ2Pod)
        #expect(OldTagCheck.advice(for: [card(.q2Pod, "1.9.9"), card(.q2Pod, "1.8.5")]) == .updateQ2Pod)
        #expect(OldTagCheck.Advice.updateQ2Pod.text?.contains("Update Library") == true)
    }

    @Test("Stock firmware or no Q2 say to convert the tags")
    func stockConverts() {
        #expect(OldTagCheck.advice(for: []) == .convertTags)
        #expect(OldTagCheck.advice(for: [card(.stock, nil)]) == .convertTags)
        #expect(OldTagCheck.advice(for: [card(.q2Pod, "1.9.9"), card(.stock, "1.9.9")]) == .convertTags)
        #expect(OldTagCheck.Advice.convertTags.text?.contains("Convert ID3 Tags") == true)
    }
}
