//
//  CardFileSystem.swift
//  Q2-Sync › Core › SyncEngine
//
//  PURPOSE
//  The ONLY code in the app that creates, overwrites, moves or deletes
//  files on the card. Every method asks `PathGuard` first.
//
//  HOW IT FITS
//      SyncExecutor ──▶ CardFileSystem ──check──▶ PathGuard
//                              │
//                              └──▶ FileManager / POSIX calls
//
//  COPYING, STEP BY STEP (`copyFromMac`)
//  1. Open the Mac file READ-ONLY (`FileHandle(forReadingFrom:)`).
//  2. Write into a temp file in `.q2sync/tmp/` on the card, in 1 MB chunks,
//     checking for Cancel between chunks.
//  3. Flush it to the card (`synchronize`), so the data is really there.
//  4. Check the temp file's size equals the Mac file's size.
//  5. Copy the Mac file's creation/modification dates (Q2 Pod sorts
//     "Recently Added" by creation date).
//  6. Remove extended attributes macOS attached to the new file, then
//     rename the temp file into place. A rename is all-or-nothing, so the
//     card never holds a half-written song under its real name.
//  7. Delete any leftover `._` companion file (see "AppleDouble" below).
//
//  APPLEDOUBLE ("._") FILES
//  FAT and exFAT can't store macOS extended attributes, so macOS keeps them
//  in a hidden companion file, e.g. `._01 Hello.m4a`. macOS adds such an
//  attribute to every file a sandboxed app creates, and some players list
//  these companions as broken songs. So after each copy or move we strip
//  the attributes and remove the companion of OUR file, via the guard's
//  narrow `checkAppleDoubleCompanion` exception. At the end of each sync,
//  `removeStrayAppleDoubleFiles` also sweeps Music/ and the playlist folder
//  for any other `._` file (music copied in Finder, songs since deleted).
//

import Foundation

/// Problems copying files, beyond guard refusals.
enum CardFileError: LocalizedError, Equatable {
    case sizeMismatch(expected: UInt64, actual: UInt64)
    case sourceUnreadable(String)
    case notEmptyFolder(String)

    var errorDescription: String? {
        switch self {
        case .sizeMismatch(let expected, let actual):
            return "The copy on the card has the wrong size (\(actual) bytes, expected \(expected))."
        case .sourceUnreadable(let reason):
            return "The song file on your Mac couldn't be read: \(reason)"
        case .notEmptyFolder(let path):
            return "The folder isn't empty: \(path)"
        }
    }
}

/// Guarded file operations on the card.
struct CardFileSystem: Sendable {

    /// The gatekeeper consulted before every change.
    let pathGuard: PathGuard

    /// Size of each read/write chunk when copying.
    static let chunkSize = 1 << 20 // 1 MB

    /// Card folder for temp files (inside the app's own hidden folder).
    var tempFolder: CardPath { "\(pathGuard.profile.appStateFolderName)/tmp" }

    // MARK: - Reading (no guard needed: reading changes nothing)

    /// The absolute URL for a card path, WITHOUT approval. Only for reading.
    func urlForReading(_ path: CardPath) -> URL {
        pathGuard.cardRoot.appending(path: path)
    }

    /// The size of a card file, or `nil` if it doesn't exist.
    func fileSize(at path: CardPath) -> UInt64? {
        let values = try? urlForReading(path).resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values?.isRegularFile == true, let size = values?.fileSize else { return nil }
        return UInt64(size)
    }

    /// `true` if anything is at a card path. `stat` finds a name in either
    /// Unicode form, and exFAT ignores case, so this sees the file however
    /// its name is spelled.
    func fileExists(at path: CardPath) -> Bool {
        FileManager.default.fileExists(atPath: urlForReading(path).path)
    }

    // MARK: - Folders

    /// Creates a folder and any missing parents, each one approved.
    ///
    /// - Parameter path: e.g. `"Music/Adele/25"`.
    /// - Throws: `PathGuard.Violation` or file-system errors.
    func createDirectory(_ path: CardPath) throws {
        var built: [String] = []
        for component in path.split(separator: "/").map(String.init) {
            built.append(component)
            let partial = built.joined(separator: "/")
            let url = try pathGuard.check(partial, for: .createDirectory)
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
                if !isDirectory.boolValue { throw CocoaError(.fileWriteFileExists) }
                continue
            }
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        }
    }

    // MARK: - Copying

    /// Copies a song from the Mac to the card safely (see file header).
    ///
    /// - Parameters:
    ///   - source: The Mac file. Opened read-only; never modified.
    ///   - destination: Card path to create or replace.
    ///   - onProgress: Called with the bytes written by each chunk.
    /// - Returns: The number of bytes copied.
    /// - Throws: Guard violations, `CardFileError`, `CancellationError`,
    ///   or file-system errors. The temp file is removed on any failure.
    @discardableResult
    func copyFromMac(source: URL, to destination: CardPath,
                     onProgress: (Int) -> Void = { _ in }) throws -> UInt64 {
        // Approve both the temp file and the final destination up front.
        try createDirectory(tempFolder)
        let tempPath = "\(tempFolder)/\(UUID().uuidString).part"
        let tempURL = try pathGuard.check(tempPath, for: .write)
        let destinationURL = try pathGuard.check(destination, for: .write)
        let parent = (destination as NSString).deletingLastPathComponent
        if !parent.isEmpty { try createDirectory(parent) }

        do {
            let sourceAttributes = try FileManager.default.attributesOfItem(atPath: source.path)
            let sourceSize = (sourceAttributes[.size] as? NSNumber)?.uint64Value ?? 0

            // Step 1: read-only source handle.
            let input: FileHandle
            do { input = try FileHandle(forReadingFrom: source) }
            catch { throw CardFileError.sourceUnreadable(error.localizedDescription) }
            defer { try? input.close() }

            // Step 2: write the temp file chunk by chunk.
            guard FileManager.default.createFile(atPath: tempURL.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            let output = try FileHandle(forWritingTo: tempURL)
            var written: UInt64 = 0
            do {
                // A pool per chunk: FileHandle's reads return autoreleased
                // buffers, which would otherwise pile up for the whole sync
                // (gigabytes) until macOS kills the app.
                while true {
                    let count: Int = try autoreleasepool {
                        guard let chunk = try input.read(upToCount: Self.chunkSize), !chunk.isEmpty else { return 0 }
                        try Task.checkCancellation()
                        try output.write(contentsOf: chunk)
                        return chunk.count
                    }
                    guard count > 0 else { break }
                    written += UInt64(count)
                    onProgress(count)
                }
                // Step 3: make sure the bytes are on the card.
                try output.synchronize()
                try output.close()
            } catch {
                try? output.close()
                throw error
            }

            // Step 4: verify the size on the card.
            let tempSize = (try FileManager.default.attributesOfItem(atPath: tempURL.path)[.size] as? NSNumber)?
                .uint64Value ?? 0
            guard tempSize == sourceSize, written == sourceSize else {
                throw CardFileError.sizeMismatch(expected: sourceSize, actual: tempSize)
            }

            // Step 5: keep the original dates.
            var dates: [FileAttributeKey: Any] = [:]
            if let created = sourceAttributes[.creationDate] { dates[.creationDate] = created }
            if let modified = sourceAttributes[.modificationDate] { dates[.modificationDate] = modified }
            if !dates.isEmpty { try? FileManager.default.setAttributes(dates, ofItemAtPath: tempURL.path) }

            // Step 6: drop extended attributes, then atomic rename into place
            // (replaces an older copy).
            Self.removeExtendedAttributes(at: tempURL)
            try Self.rename(tempURL, to: destinationURL)

            // Step 7: remove a `._` companion if macOS made one anyway.
            removeAppleDoubleCompanion(of: destination)
            return tempSize
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }
    }

    // MARK: - Moving and deleting

    /// Renames a card file from one approved path to another.
    ///
    /// - Throws: Guard violations or file-system errors. Refuses to
    ///   overwrite an existing file at the destination.
    func move(_ source: CardPath, to destination: CardPath) throws {
        let sourceURL = try pathGuard.check(source, for: .delete)
        let destinationURL = try pathGuard.check(destination, for: .write)
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            throw CocoaError(.fileWriteFileExists)
        }
        let parent = (destination as NSString).deletingLastPathComponent
        if !parent.isEmpty { try createDirectory(parent) }
        try Self.rename(sourceURL, to: destinationURL)
        removeAppleDoubleCompanion(of: destination)
    }

    /// Deletes one card file.
    ///
    /// - Parameters:
    ///   - path: The file to delete.
    ///   - confirmedByUser: `true` only for card-only files the user chose
    ///     to delete in the confirmation dialog (allows paths outside the
    ///     app's folders, but never reserved items).
    func removeFile(_ path: CardPath, confirmedByUser: Bool = false) throws {
        let url = try pathGuard.check(path, for: confirmedByUser ? .deleteConfirmedByUser : .delete)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return }
        guard !isDirectory.boolValue else { throw CardFileError.notEmptyFolder(path) }
        try Self.unlink(url)
    }

    /// Removes empty folders left behind by moves/deletes, walking up from
    /// `path`'s folder but never removing the top-level managed folder.
    ///
    /// Only truly empty folders go (`rmdir` refuses non-empty ones), so a
    /// folder holding anything at all, even a `.DS_Store`, stays.
    func removeEmptyFolders(above path: CardPath) {
        var folder = (path as NSString).deletingLastPathComponent
        while folder.contains("/") {
            guard let url = try? pathGuard.check(folder, for: .delete),
                  Self.inEitherNameForm(url.path, Darwin.rmdir) == 0 else { return }
            folder = (folder as NSString).deletingLastPathComponent
        }
    }

    // MARK: - Small files (manifest, markers)

    /// Writes data to a card file via a temp file and rename.
    func writeAtomically(_ data: Data, to path: CardPath) throws {
        try createDirectory(tempFolder)
        let tempURL = try pathGuard.check("\(tempFolder)/\(UUID().uuidString).part", for: .write)
        let destinationURL = try pathGuard.check(path, for: .write)
        let parent = (path as NSString).deletingLastPathComponent
        if !parent.isEmpty { try createDirectory(parent) }
        do {
            try data.write(to: tempURL)
            try Self.rename(tempURL, to: destinationURL)
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }
    }

    // MARK: - Firmware file

    /// The size of `update.tar` at the card root, or `nil` if there's none.
    func firmwareUpdateFileSize() -> UInt64? {
        fileSize(at: FirmwareImage.fileName)
    }

    /// Puts a checked firmware file on the card as `update.tar`.
    ///
    /// Steps: copy into `.q2sync/tmp/` (the same safe copy songs use), read
    /// the copy back from the card and compare its SHA-256 with the Mac
    /// file's, then rename it into place at the card root (replacing an
    /// older `update.tar`) and tidy any `._update.tar`.
    ///
    /// - Parameters:
    ///   - source: The `update.tar` on the Mac, already checked by
    ///     `FirmwareImage.inspect`.
    ///   - expectedSHA256: The source's SHA-256 (lowercase hex).
    ///   - onProgress: Called with bytes copied, then bytes re-read.
    /// - Throws: Guard violations, `FirmwareImageError.checksumMismatch`,
    ///   `CancellationError` or file errors. Nothing is left in place on failure.
    func placeFirmwareUpdate(from source: URL, expectedSHA256: String,
                             onProgress: (Int) -> Void = { _ in }) throws {
        let target = try pathGuard.checkFirmwareUpdateFile(for: .write)
        let staged = "\(tempFolder)/firmware-\(UUID().uuidString).part"
        try copyFromMac(source: source, to: staged, onProgress: onProgress)
        let stagedURL = try pathGuard.check(staged, for: .delete)
        do {
            let copied = try FirmwareImage.sha256(of: stagedURL, onProgress: onProgress)
            guard copied == expectedSHA256.lowercased() else { throw FirmwareImageError.checksumMismatch }
            Self.removeExtendedAttributes(at: stagedURL)
            // Re-check right before the rename: the card must still be the card.
            _ = try pathGuard.checkFirmwareUpdateFile(for: .write)
            try Self.rename(stagedURL, to: target)
        } catch {
            try? FileManager.default.removeItem(at: stagedURL)
            throw error
        }
        if let companion = try? pathGuard.checkFirmwareUpdateCompanion() {
            _ = Darwin.unlink(companion.path)
        }
    }

    /// Deletes `update.tar` from the card root (and its `._` companion).
    func removeFirmwareUpdate() throws {
        let url = try pathGuard.checkFirmwareUpdateFile(for: .delete)
        if let companion = try? pathGuard.checkFirmwareUpdateCompanion() {
            _ = Darwin.unlink(companion.path)
        }
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }

    // MARK: - Q2 Pod data

    /// Puts files from a Q2 Pod data backup back on the card.
    ///
    /// Each file is copied into `.q2sync/tmp/` with the usual safe copy,
    /// then renamed onto its place, approved by `PathGuard.checkPodDataPath`
    /// (so only Q2 Pod's data paths can be written). Existing files there
    /// are replaced.
    ///
    /// - Parameters:
    ///   - backupFolder: The backup on the Mac (only read).
    ///   - files: The backed-up card paths to restore.
    /// - Returns: How many files were restored.
    /// - Throws: Guard violations or file errors (stops at the first).
    @discardableResult
    func restorePodData(from backupFolder: URL, files: [CardPath]) throws -> Int {
        var restored = 0
        for path in files {
            try Task.checkCancellation()
            let target = try pathGuard.checkPodDataPath(path, for: .write)
            // Parent folders, each approved (e.g. ".q2", "EQ/Presets").
            var built: [String] = []
            for component in path.split(separator: "/").dropLast().map(String.init) {
                built.append(component)
                let folder = try pathGuard.checkPodDataPath(built.joined(separator: "/"), for: .createDirectory)
                if !FileManager.default.fileExists(atPath: folder.path) {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                }
            }
            let staged = "\(tempFolder)/restore-\(UUID().uuidString).part"
            try copyFromMac(source: backupFolder.appending(path: path), to: staged)
            let stagedURL = try pathGuard.check(staged, for: .delete)
            do {
                Self.removeExtendedAttributes(at: stagedURL)
                _ = try pathGuard.checkPodDataPath(path, for: .write) // still the card, still a plain file
                try Self.rename(stagedURL, to: target)
            } catch {
                try? FileManager.default.removeItem(at: stagedURL)
                throw error
            }
            restored += 1
        }
        return restored
    }

    // MARK: - AppleDouble companions

    /// What happened when tidying a `._` companion.
    enum CompanionRemoval: Equatable {
        /// There was no companion file.
        case none
        /// The companion was deleted.
        case removed
        /// It couldn't be deleted; the reason goes in the sync log.
        case failed(String)
    }

    /// Deletes the `._` companion of a managed file, if there is one.
    ///
    /// - Parameter path: The main file, e.g. `"Music/A/B/01 X.m4a"`.
    /// - Returns: What happened, so the sync log can explain failures.
    @discardableResult
    func removeAppleDoubleCompanion(of path: CardPath) -> CompanionRemoval {
        let folder = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        let companionPath = urlForReading(folder.isEmpty ? "._\(name)" : "\(folder)/._\(name)").path
        // `lstat` returns -1 when there's nothing there: the normal case.
        var info = stat()
        guard lstat(companionPath, &info) == 0 else { return .none }
        do {
            let companion = try pathGuard.checkAppleDoubleCompanion(of: path)
            guard Self.inEitherNameForm(companion.path, Darwin.unlink) == 0 else {
                return .failed("\(path): \(Self.posixReason(errno))")
            }
            return .removed
        } catch {
            return .failed("\(path): \(error.localizedDescription)")
        }
    }

    /// What the end-of-sync `._` sweep did.
    struct StrayAppleDoubleSweep: Equatable {
        var removed = 0
        /// Files that looked like `._` files but couldn't be removed, with
        /// the reason, for the sync log.
        var failures: [String] = []
    }

    /// Deletes every macOS `._` file in Music/ (any depth) and directly in
    /// the playlist folder, including ones next to music copied in Finder
    /// and ones whose song is gone. Hidden folders are never entered, and
    /// each file must pass `PathGuard.checkStrayAppleDouble`.
    ///
    /// - Returns: How many were removed, and why any couldn't be.
    func removeStrayAppleDoubleFiles() -> StrayAppleDoubleSweep {
        var sweep = StrayAppleDoubleSweep()
        let profile = pathGuard.profile
        var candidates: [CardPath] = []

        // Foundation's directory listings silently leave out `._` files, so
        // folders are read with `readdir`. Music/ is walked recursively,
        // never entering hidden folders or following symlinks.
        var folders: [CardPath] = [profile.musicFolderName]
        while let folder = folders.popLast() {
            for (name, kind) in Self.rawEntries(of: urlForReading(folder).path) {
                if kind == DT_DIR {
                    if !name.hasPrefix(".") { folders.append("\(folder)/\(name)") }
                } else if kind == DT_REG, name.hasPrefix("._") {
                    candidates.append("\(folder)/\(name)")
                }
            }
        }
        // The playlist folder, top level only.
        for (name, kind) in Self.rawEntries(of: urlForReading(profile.playlistFolderName).path)
        where kind == DT_REG && name.hasPrefix("._") {
            candidates.append("\(profile.playlistFolderName)/\(name)")
        }

        // A plain file someone named "._…" that isn't macOS metadata is
        // simply left alone (not an error); the guard re-checks the rest.
        for path in candidates where PathGuard.startsWithAppleDoubleMagic(urlForReading(path).path) {
            do {
                let url = try pathGuard.checkStrayAppleDouble(path)
                if Self.inEitherNameForm(url.path, Darwin.unlink) == 0 {
                    sweep.removed += 1
                } else {
                    sweep.failures.append("\(path): \(Self.posixReason(errno))")
                }
            } catch {
                sweep.failures.append("\(path): \(error.localizedDescription)")
            }
        }
        return sweep
    }

    /// Every entry in a folder (except "." and "..") with its `d_type`,
    /// read with `readdir`, which, unlike `FileManager`, includes `._`
    /// files. Empty if the folder can't be opened.
    static func rawEntries(of folderPath: String) -> [(name: String, kind: Int32)] {
        guard let dir = opendir(folderPath) else { return [] }
        defer { closedir(dir) }
        var entries: [(name: String, kind: Int32)] = []
        while let entry = readdir(dir) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { raw in
                String(decoding: raw.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
            }
            guard name != ".", name != ".." else { continue }
            var kind = Int32(entry.pointee.d_type)
            if kind == DT_UNKNOWN {
                // Some file systems don't fill in d_type: ask lstat.
                var info = stat()
                if lstat(folderPath + "/" + name, &info) == 0 {
                    kind = (info.st_mode & S_IFMT) == S_IFDIR ? DT_DIR : DT_REG
                }
            }
            entries.append((name, kind))
        }
        return entries
    }

    /// Removes every extended attribute from a file we just created on the
    /// card (so macOS has nothing to put in a `._` companion).
    /// Attributes macOS won't let us remove are simply left; step 7 then
    /// cleans up the companion file instead.
    ///
    /// - Parameter url: An approved card file.
    static func removeExtendedAttributes(at url: URL) {
        // First ask for the size of the name list, then fetch it. Names are
        // C strings separated by NUL bytes.
        let size = listxattr(url.path, nil, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return }
        var buffer = [CChar](repeating: 0, count: size)
        guard listxattr(url.path, &buffer, size, XATTR_NOFOLLOW) == size else { return }
        let names = buffer.split(separator: 0).map { String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self) }
        for name in names {
            _ = removexattr(url.path, name, XATTR_NOFOLLOW)
        }
    }

    /// Deletes leftover temp files from an interrupted sync.
    func cleanTempFolder() {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: urlForReading(tempFolder).path) else { return }
        for name in names where name.hasSuffix(".part") {
            if let url = try? pathGuard.check("\(tempFolder)/\(name)", for: .delete) {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    /// POSIX `rename`, which replaces the destination in one step. Both URLs
    /// must already be approved by the guard. The source is tried in both
    /// Unicode forms (see `inEitherNameForm`).
    private static func rename(_ source: URL, to destination: URL) throws {
        let result = destination.path.withCString { target in
            inEitherNameForm(source.path) { Darwin.rename($0, target) }
        }
        guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    // MARK: - Accented names (Unicode forms)

    /// Deletes one approved card file with `unlink`, trying both Unicode
    /// forms of its name (see `inEitherNameForm`).
    ///
    /// - Throws: `POSIXError` with the reason (e.g. `ENOENT`, `EIO`).
    static func unlink(_ url: URL) throws {
        guard inEitherNameForm(url.path, Darwin.unlink) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    /// Runs a POSIX call that removes or renames a name, first with the path
    /// composed (NFC), then, if that finds nothing (`ENOENT`), decomposed (NFD).
    ///
    /// WHY: macOS's exFAT driver FINDS a name in either form (`stat` works),
    /// but REMOVES it only in the form it was stored in, usually composed.
    /// `FileManager` and `readdir` hand us decomposed names, so `unlink`,
    /// `rmdir` and `rename` failed with "No such file or directory" for any
    /// accented name (issue #147). Plain ASCII names are the same in both
    /// forms and are tried once.
    ///
    /// - Parameters:
    ///   - path: An approved absolute card path.
    ///   - call: e.g. `Darwin.unlink`; returns 0 on success, sets `errno`.
    /// - Returns: The call's result; `errno` is from the last attempt.
    static func inEitherNameForm(_ path: String, _ call: (UnsafePointer<CChar>) -> Int32) -> Int32 {
        let composed = path.precomposedStringWithCanonicalMapping
        let decomposed = path.decomposedStringWithCanonicalMapping
        // Compare bytes: Swift's `==` treats the two forms as equal.
        var forms = [composed]
        if !decomposed.utf8.elementsEqual(composed.utf8) { forms.append(decomposed) }
        var result: Int32 = -1
        var error: Int32 = 0
        for form in forms {
            (result, error) = form.withCString { (call($0), errno) }
            if result == 0 || error != ENOENT { break }
        }
        errno = error
        return result
    }

    /// `strerror` text plus the number, e.g. "No such file or directory (errno 2)".
    static func posixReason(_ code: Int32) -> String {
        "\(String(cString: strerror(code))) (errno \(code))"
    }
}
