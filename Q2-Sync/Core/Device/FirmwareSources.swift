//
//  FirmwareSources.swift
//  Q2-Sync › Core › Device
//
//  PURPOSE
//  Where each firmware comes from.
//
//  THE SOURCES
//  • Q2 Pod (checked 2026-11-21): the latest GitHub release's `update.tar`,
//    with GitHub's own SHA-256 of it (see `FirmwareRelease`). The download
//    must match. GitHub's releases API is stable, so Q2 Sync downloads it.
//  • Shanling stock: Shanling's Q2 download page
//    (https://en.shanling.com/download/150) links a zip with one
//    `update.tar` inside. Q2 Sync does NOT read that page or download from
//    it: the page and its download host can change at any time. You
//    download the zip yourself and choose it; `FirmwareImage.inspect` and
//    the zip's CRC-32 check it, and `SavedStockFirmware` keeps a copy so
//    going back to stock doesn't depend on the page.
//
//  Q2 Pod's README describes going back to stock the same way: install
//  Shanling's official firmware from that page.
//

import Foundation

/// One firmware the user can install.
struct FirmwareOffer: Equatable, Sendable {
    /// Which firmware.
    let kind: FirmwareKind
    /// Its version for people, e.g. "1.8.9" or "1.36".
    let version: String
    /// The download link.
    let downloadURL: URL
    /// The expected SHA-256 of the `update.tar`, when the source gives one.
    let expectedSHA256: String?
    /// The expected download size, when known.
    let expectedSize: Int64?
    /// A web page about this firmware (release notes / download page).
    let infoPage: URL

    /// e.g. "Q2 Pod 1.8.9".
    var displayName: String {
        FirmwareImageInfo(kind: kind, version: version, size: 0).displayName
    }
}

/// Problems finding a download.
enum FirmwareSourceError: LocalizedError, Equatable {
    case noUpdateFile

    var errorDescription: String? {
        switch self {
        case .noUpdateFile: return "The latest Q2 Pod release has no update.tar to download."
        }
    }
}

/// Building offers from each source's answer.
enum FirmwareSources {

    /// GitHub's page listing Q2 Pod releases (for the manual fallback).
    static let q2PodReleasesPage = URL(string: "https://github.com/DiamondBond/q2-pod/releases/latest")!

    /// Shanling's Q2 download page.
    static let stockDownloadPage = URL(string: "https://en.shanling.com/download/150")!

    /// Shanling's recovery package, linked from Q2 Pod's README for a Q2
    /// that won't start up after an update.
    static let recoveryHelpPage = URL(string: "https://github.com/DiamondBond/q2-pod#restoring-stock-firmware")!

    /// The offer for a Q2 Pod release.
    ///
    /// - Parameter release: The latest release, from `FirmwareUpdateChecker`.
    /// - Returns: The offer.
    /// - Throws: `FirmwareSourceError.noUpdateFile` if it has no `update.tar`.
    static func q2PodOffer(from release: FirmwareRelease) throws -> FirmwareOffer {
        guard let file = release.updateFile else { throw FirmwareSourceError.noUpdateFile }
        return FirmwareOffer(kind: .q2Pod, version: FirmwareVersion(release.tag)?.description ?? release.tag,
                             downloadURL: file.url, expectedSHA256: file.sha256,
                             expectedSize: file.size, infoPage: release.pageURL)
    }
}
