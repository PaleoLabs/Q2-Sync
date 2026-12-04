//
//  SavedStockFirmware.swift
//  Q2-Sync › Core › Device
//
//  PURPOSE
//  Keeps a copy of Shanling's stock firmware on the Mac, so going back to
//  stock never depends on Shanling's download page still being there.
//
//  WHAT'S SAVED
//  One `update.tar`: the latest stock firmware Q2 Sync has checked, from a
//  file you chose or put on the card. A newer copy replaces it. Beside it,
//  `Saved Stock Firmware.json` records the version, size, SHA-256 and when
//  it was saved:
//
//      Application Support/Q2 Sync/Firmware/update.tar
//      Application Support/Q2 Sync/Firmware/Saved Stock Firmware.json
//
//  Only files that passed `FirmwareImage.inspect` as stock are saved, and
//  a saved copy is checked again (`verifiedFile`) before it's used.
//
//  HOW IT FITS
//  `FirmwareInstaller` (App) saves every stock file it checks, and offers
//  the saved copy when installing stock. Q2 Sync can't read firmware back
//  off the Q2, so a copy exists only if Q2 Sync saw the file; that's why
//  installing Q2 Pod first offers to get stock firmware.
//

import Foundation

/// What's known about the saved stock firmware.
struct SavedStockFirmwareRecord: Codable, Equatable, Sendable {
    /// The firmware, as `FirmwareImage.inspect` read it.
    let image: FirmwareImageInfo
    /// SHA-256 of the saved `update.tar`, lowercase hex.
    let sha256: String
    /// When it was saved.
    let savedAt: Date
}

/// Problems with the saved stock firmware.
enum SavedStockFirmwareError: LocalizedError, Equatable {
    case notStock
    case missing
    case damaged

    var errorDescription: String? {
        switch self {
        case .notStock: return "Only Shanling's stock firmware is saved on your Mac."
        case .missing: return "The saved stock firmware is missing from your Mac."
        case .damaged: return "The saved stock firmware has changed since it was saved, so Q2 Sync won't use it. Delete it and choose Shanling's file again."
        }
    }
}

/// The saved copy of Shanling's stock firmware.
struct SavedStockFirmware: Sendable {

    /// The folder holding the copy.
    let folder: URL

    /// The saved `update.tar`.
    var fileURL: URL { folder.appending(path: FirmwareImage.fileName) }

    private var recordURL: URL { folder.appending(path: "Saved Stock Firmware.json") }

    /// - Parameter folder: Where to keep it. Defaults to
    ///   `Application Support/Q2 Sync/Firmware`; tests pass a temp folder.
    init(folder: URL = DeviceStore.defaultDirectory.appending(path: "Firmware", directoryHint: .isDirectory)) {
        self.folder = folder
    }

    /// The saved copy's record, or `nil` if there's none (or its file is
    /// gone).
    func record() -> SavedStockFirmwareRecord? {
        guard let data = try? Data(contentsOf: recordURL),
              let record = try? JSONDecoder().decode(SavedStockFirmwareRecord.self, from: data),
              FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        return record
    }

    /// Saves a checked stock `update.tar`, replacing any earlier copy.
    /// Does nothing if the same file is already saved.
    ///
    /// - Parameters:
    ///   - file: The `update.tar` (not a zip).
    ///   - image: What `FirmwareImage.inspect` read from it.
    ///   - sha256: Its SHA-256.
    /// - Returns: The saved record.
    /// - Throws: `SavedStockFirmwareError.notStock`, or file errors.
    /// - Side effects: Writes to `folder`. The file is copied beside the
    ///   old one first, then swapped in, so a failed copy leaves the old
    ///   copy as it was.
    @discardableResult
    func save(_ file: URL, image: FirmwareImageInfo, sha256: String, now: Date = .now) throws -> SavedStockFirmwareRecord {
        guard image.kind == .stock else { throw SavedStockFirmwareError.notStock }
        if let existing = record(), existing.sha256 == sha256 { return existing }
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let incoming = folder.appending(path: "update.tar.incoming")
        try? manager.removeItem(at: incoming)
        try manager.copyItem(at: file, to: incoming)
        if manager.fileExists(atPath: fileURL.path) {
            _ = try manager.replaceItemAt(fileURL, withItemAt: incoming)
        } else {
            try manager.moveItem(at: incoming, to: fileURL)
        }
        let record = SavedStockFirmwareRecord(image: image, sha256: sha256, savedAt: now)
        try JSONEncoder().encode(record).write(to: recordURL, options: .atomic)
        return record
    }

    /// The saved file, after checking it's still what was saved.
    ///
    /// - Returns: The file and what it is.
    /// - Throws: `SavedStockFirmwareError.missing` or `.damaged`.
    /// - Side effects: Reads the whole file (to check its SHA-256).
    func verifiedFile() throws -> (url: URL, image: FirmwareImageInfo) {
        guard let record = record() else { throw SavedStockFirmwareError.missing }
        guard let image = try? FirmwareImage.inspect(fileURL), image.kind == .stock,
              (try? FirmwareImage.sha256(of: fileURL)) == record.sha256 else {
            throw SavedStockFirmwareError.damaged
        }
        return (fileURL, image)
    }

    /// Deletes the saved copy.
    func delete() throws {
        let manager = FileManager.default
        for url in [fileURL, recordURL] where manager.fileExists(atPath: url.path) {
            try manager.removeItem(at: url)
        }
    }
}
