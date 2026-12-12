//
//  CapacityTests.swift
//  Q2-Sync › Tests
//
//  PURPOSE
//  Tests for the capacity bar's numbers and the "will it fit?" verdict.
//

import Foundation
import Testing
@testable import Q2SyncCore

@Suite("Capacity estimate")
struct CapacityEstimateTests {

    let gb: Int64 = 1_000_000_000

    /// A manifest with two songs on the card: "keep" (selected) and "old" (deselected).
    var manifest: SyncManifest {
        var manifest = SyncManifest()
        manifest.entries["keep"] = makeEntry("Music/a.mp3", size: 2_000_000_000)
        manifest.entries["old"] = makeEntry("Music/b.mp3", size: 3_000_000_000)
        return manifest
    }

    func selection(adding bytes: UInt64) -> ResolvedSelection {
        resolved([makeCopyableTrack(id: "keep", title: "Keep", size: 2_000_000_000),
                  makeCopyableTrack(id: "new", title: "New", size: bytes)])
    }

    @Test("An unreadable card shows all used space as used, with nothing to add")
    func unreadable() {
        let estimate = CapacityEstimate.compute(totalBytes: 256 * gb, freeBytes: 158 * gb,
                                                manifest: nil, selection: selection(adding: 96_000_000_000),
                                                cardReadable: false)
        #expect(!estimate.isCardReadable)
        #expect(estimate.otherBytes == 98 * gb)
        #expect(estimate.toAddBytes == 0)
        #expect(estimate.selectedMusicBytes == 0)
        #expect(estimate.fit == .fits)
        #expect(!estimate.mayIncludeOwnMusic)
    }

    @Test("While the record is read, or if it couldn't be, only used and free show: no red (#175)",
          arguments: [CapacityEstimate.Record.reading, .unreadable])
    func recordNotKnown(record: CapacityEstimate.Record) {
        // 20 GB on the card, 5.9 GB free: every selected song counted as
        // to add would say "doesn't fit".
        let estimate = CapacityEstimate.compute(totalBytes: 26 * gb, freeBytes: 5_900_000_000,
                                                manifest: nil, record: record,
                                                selection: selection(adding: 1_000_000_000))
        #expect(estimate.record == record && estimate.isCardReadable)
        #expect(estimate.otherBytes == 20_100_000_000)
        #expect(estimate.toAddBytes == 0 && estimate.selectedMusicBytes == 0)
        #expect(estimate.fit == .fits)
        #expect(!estimate.mayIncludeOwnMusic)
    }

    @Test("Once the record is read, its state no longer matters (#175)")
    func recordKnown() {
        let estimate = CapacityEstimate.compute(totalBytes: 100 * gb, freeBytes: 90 * gb,
                                                manifest: manifest, record: .reading,
                                                selection: selection(adding: 1_000_000_000))
        #expect(estimate.record == .known)
        #expect(estimate.selectedMusicBytes == 2 * gb && estimate.toAddBytes == 1 * gb)
    }

    @Test("A lot not from Q2 Sync, while adding songs, flags possible hand-copied music")
    func ownMusicHint() {
        let lots = CapacityEstimate.compute(totalBytes: 256 * gb, freeBytes: 150 * gb,
                                            manifest: nil, selection: selection(adding: 96_000_000_000))
        #expect(lots.mayIncludeOwnMusic)
        let little = CapacityEstimate.compute(totalBytes: 256 * gb, freeBytes: 255_800_000_000,
                                              manifest: nil, selection: selection(adding: 96_000_000_000))
        #expect(!little.mayIncludeOwnMusic)
        let nothingToAdd = CapacityEstimate.compute(totalBytes: 100 * gb, freeBytes: 90 * gb,
                                                    manifest: manifest, selection: resolved([]))
        #expect(!nothingToAdd.mayIncludeOwnMusic)
    }

    @Test("Splits used space into selected music, deselected music and other files")
    func breakdown() {
        let estimate = CapacityEstimate.compute(totalBytes: 100 * gb, freeBytes: 90 * gb,
                                                manifest: manifest, selection: selection(adding: 1_000_000_000))
        #expect(estimate.selectedMusicBytes == 2 * gb)
        #expect(estimate.deselectedMusicBytes == 3 * gb)
        #expect(estimate.otherBytes == 5 * gb)
        #expect(estimate.toAddBytes == 1 * gb)
        #expect(estimate.freeAfterBytes == 89 * gb)
        #expect(estimate.fit == .fits)
    }

    @Test("Fits only if deselected songs are removed")
    func fitsIfRemoving() {
        let estimate = CapacityEstimate.compute(totalBytes: 100 * gb, freeBytes: 2 * gb,
                                                manifest: manifest, selection: selection(adding: 4_000_000_000))
        #expect(estimate.fit == .fitsIfRemovingDeselected)
    }

    @Test("Doesn't fit at all: reports by how much")
    func doesNotFit() {
        let estimate = CapacityEstimate.compute(totalBytes: 100 * gb, freeBytes: 2 * gb, manifest: manifest,
                                                selection: selection(adding: 10_000_000_000), reserve: 0)
        #expect(estimate.fit == .doesNotFit(shortBy: 5 * gb))
    }

    @Test("Without a library read yet, everything on the card counts as selected and nothing is added")
    func noSelection() {
        let estimate = CapacityEstimate.compute(totalBytes: 100 * gb, freeBytes: 90 * gb,
                                                manifest: manifest, selection: nil)
        #expect(estimate.selectedMusicBytes == 5 * gb)
        #expect(estimate.deselectedMusicBytes == 0)
        #expect(estimate.toAddBytes == 0)
    }

    @Test("A changed song only counts its growth")
    func changedSong() {
        var manifest = SyncManifest()
        manifest.entries["s"] = makeEntry("Music/s.mp3", size: 1_000)
        let grown = resolved([makeCopyableTrack(id: "s", title: "S", size: 1_500)])
        let shrunk = resolved([makeCopyableTrack(id: "s", title: "S", size: 500)])
        #expect(CapacityEstimate.compute(totalBytes: gb, freeBytes: gb, manifest: manifest, selection: grown).toAddBytes == 500)
        #expect(CapacityEstimate.compute(totalBytes: gb, freeBytes: gb, manifest: manifest, selection: shrunk).toAddBytes == 0)
    }
}

@Suite("Capacity bar layout")
struct CapacityBarLayoutTests {

    @Test("Parts and gaps fill the bar exactly, even with tiny parts")
    func fillsExactly() {
        // A big free part, plus tiny ones that each get a 2-point sliver.
        let bytes: [Int64] = [1, 1, 1, 1_000, 230_000_000_000]
        let widths = CapacityBarLayout.widths(of: bytes, in: 400, spacing: 1)
        #expect(widths.count == bytes.count)
        #expect(abs(widths.reduce(0, +) + 4 - 400) < 0.001)
        #expect(widths.dropLast().allSatisfy { $0 == 2 })
    }

    @Test("Sizes are in proportion when nothing is tiny")
    func proportional() {
        let widths = CapacityBarLayout.widths(of: [100, 300], in: 401, spacing: 1)
        #expect(widths == [100, 300])
    }

    @Test("No parts, no widths")
    func empty() {
        #expect(CapacityBarLayout.widths(of: [], in: 400, spacing: 1).isEmpty)
    }
}
