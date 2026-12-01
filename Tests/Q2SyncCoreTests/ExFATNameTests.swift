//
//  ExFATNameTests.swift
//  Q2SyncCoreTests
//
//  PURPOSE
//  Checks that files and folders with accented names can be deleted and
//  moved on a real exFAT volume. macOS's exFAT driver finds a name in
//  either Unicode form (composed NFC or decomposed NFD) but deletes only
//  by the form it was stored in, so a temp folder on APFS (which ignores
//  the form) can't show the problem.
//
//  HOW IT WORKS
//  Each test makes a small exFAT disk image with `hdiutil`, mounts it in a
//  temp folder, writes names stored composed AND decomposed (with POSIX
//  calls, which keep the bytes as given), then runs `CardFileSystem` on
//  them. If `hdiutil` can't make or mount the image (e.g. in a sandbox),
//  the test is skipped.
//

import Foundation
import Testing
@testable import Q2SyncCore

/// A mounted exFAT disk image standing in for a card.
struct ExFATImage {
    let mountPoint: URL
    let folder: URL
    let pathGuard: PathGuard
    var fileSystem: CardFileSystem { CardFileSystem(pathGuard: pathGuard) }

    /// Makes and mounts the image, or returns `nil` if `hdiutil` can't.
    static func make() throws -> ExFATImage? {
        let folder = try makeTempFolder()
        let image = folder.appending(path: "card.dmg")
        let mountPoint = folder.appending(path: "mnt", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        guard run(["create", "-size", "8m", "-fs", "ExFAT", "-volname", "Q2TEST", "-layout", "MBRSPUD",
                   image.path]),
              run(["attach", "-nobrowse", "-noverify", "-noautoopen", "-mountpoint", mountPoint.path, image.path])
        else {
            try? FileManager.default.removeItem(at: folder)
            return nil
        }
        do {
            try FileManager.default.createDirectory(at: mountPoint.appending(path: "Music"),
                                                    withIntermediateDirectories: false)
            let pathGuard = try PathGuard(cardRoot: mountPoint, expectedVolumeUUID: TestCard.uuid, profile: .q2Pod,
                                          homeMusicFolder: fakeHomeMusic,
                                          volumeInfo: { _ in makeVolume(uuid: TestCard.uuid) })
            return ExFATImage(mountPoint: mountPoint, folder: folder, pathGuard: pathGuard)
        } catch {
            _ = run(["detach", "-force", mountPoint.path])
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    /// Unmounts and deletes the image.
    func cleanUp() {
        _ = Self.run(["detach", "-force", mountPoint.path])
        try? FileManager.default.removeItem(at: folder)
    }

    /// Runs `hdiutil` quietly; `true` if it exited 0.
    private static func run(_ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/hdiutil")
        process.arguments = arguments + ["-quiet"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    // MARK: - Writing names in an exact Unicode form

    /// The card path with its bytes in the composed (NFC) form.
    static func composed(_ path: String) -> String { path.precomposedStringWithCanonicalMapping }
    /// The card path with its bytes in the decomposed (NFD) form.
    static func decomposed(_ path: String) -> String { path.decomposedStringWithCanonicalMapping }

    /// Absolute path whose bytes are exactly `cardPath`'s (no normalization).
    func rawPath(_ cardPath: String) -> String { mountPoint.path + "/" + cardPath }

    /// Creates a folder named with exactly these bytes.
    func makeFolder(_ cardPath: String) {
        _ = rawPath(cardPath).withCString { mkdir($0, 0o755) }
    }

    /// Creates a file named with exactly these bytes, holding `bytes`.
    func makeFile(_ cardPath: String, bytes: [UInt8] = [1, 2, 3, 4]) {
        let fd = rawPath(cardPath).withCString { open($0, O_CREAT | O_WRONLY | O_TRUNC, 0o644) }
        guard fd >= 0 else { return }
        _ = bytes.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        close(fd)
    }

    /// Whether anything is at this path (lookups find either form).
    func exists(_ cardPath: String) -> Bool {
        var info = stat()
        return lstat(rawPath(cardPath), &info) == 0
    }

    /// AppleDouble header bytes, so the `._` sweep treats a file as macOS metadata.
    static let appleDouble: [UInt8] = PathGuard.appleDoubleMagic + [0, 2, 0, 0] + [UInt8](repeating: 0, count: 24)
}

@Suite("Accented names on exFAT", .serialized)
struct ExFATNameTests {

    /// Song names with accents, as they'd come from a library.
    static let names = ["Music/Café Crème/01 Señor Müller.m4a", "Music/Café Crème/02 Noël à Zürich.m4a"]

    /// Each form a name might be stored in on the card.
    static let forms = [NameForm.composed, .decomposed]

    enum NameForm: String {
        case composed, decomposed
        var label: String { rawValue }
        func convert(_ path: String) -> String {
            self == .composed ? ExFATImage.composed(path) : ExFATImage.decomposed(path)
        }
    }

    @Test("A song stored composed or decomposed is deleted, whichever form the path uses")
    func removesEitherForm() throws {
        guard let card = try ExFATImage.make() else { return }
        defer { card.cleanUp() }
        for stored in Self.forms {
            for asked in Self.forms {
                let folder = stored.convert("Music/Café Crème")
                let song = stored.convert(Self.names[0])
                card.makeFolder(folder)
                card.makeFile(song)
                #expect(card.exists(song))
                try card.fileSystem.removeFile(asked.convert(Self.names[0]))
                #expect(!card.exists(song), "stored \(stored.label), removed by \(asked.label) path")
                card.fileSystem.removeEmptyFolders(above: asked.convert(Self.names[0]))
                #expect(!card.exists(folder), "folder stored \(stored.label), removed by \(asked.label) path")
            }
        }
    }

    @Test("A song's ._ companion is deleted, whichever form either name is stored in")
    func removesCompanion() throws {
        guard let card = try ExFATImage.make() else { return }
        defer { card.cleanUp() }
        for stored in Self.forms {
            for asked in Self.forms {
                card.makeFolder(stored.convert("Music/Café Crème"))
                let companion = stored.convert("Music/Café Crème/._01 Señor Müller.m4a")
                card.makeFile(companion, bytes: ExFATImage.appleDouble)
                #expect(card.fileSystem.removeAppleDoubleCompanion(of: asked.convert(Self.names[0])) == .removed)
                #expect(!card.exists(companion), "stored \(stored.label), removed by \(asked.label) path")
                card.fileSystem.removeEmptyFolders(above: asked.convert(Self.names[0]))
            }
        }
    }

    @Test("The end-of-sync ._ sweep deletes accented ._ files stored in either form")
    func sweepRemovesAccented() throws {
        guard let card = try ExFATImage.make() else { return }
        defer { card.cleanUp() }
        card.makeFolder(ExFATImage.composed("Music/Café Crème"))
        card.makeFile(ExFATImage.composed("Music/Café Crème/._01 Señor Müller.m4a"), bytes: ExFATImage.appleDouble)
        card.makeFile(ExFATImage.decomposed("Music/Café Crème/._02 Noël à Zürich.m4a"), bytes: ExFATImage.appleDouble)
        let sweep = card.fileSystem.removeStrayAppleDoubleFiles()
        #expect(sweep.failures.isEmpty, "\(sweep.failures)")
        // macOS may also have made a `._` for the folder itself.
        #expect(sweep.removed >= 2)
        let left = CardFileSystem.rawEntries(of: card.rawPath(ExFATImage.composed("Music/Café Crème")))
        #expect(!left.contains { $0.name.hasPrefix("._") }, "\(left.map(\.name))")
    }

    @Test("A song stored in either form can be moved, whichever form the path uses")
    func movesEitherForm() throws {
        guard let card = try ExFATImage.make() else { return }
        defer { card.cleanUp() }
        for stored in Self.forms {
            for asked in Self.forms {
                card.makeFolder(stored.convert("Music/Café Crème"))
                let song = stored.convert(Self.names[0])
                card.makeFile(song)
                try card.fileSystem.move(asked.convert(Self.names[0]), to: "Music/Moved/01 Song.m4a")
                #expect(card.exists("Music/Moved/01 Song.m4a"), "stored \(stored.label), moved by \(asked.label) path")
                #expect(!card.exists(song))
                try card.fileSystem.removeFile("Music/Moved/01 Song.m4a")
                card.fileSystem.removeEmptyFolders(above: "Music/Moved/01 Song.m4a")
                card.fileSystem.removeEmptyFolders(above: asked.convert(Self.names[0]))
            }
        }
    }
}

@Suite("Sync log error details")
struct ErrorChainTests {
    @Test("The log names each error's domain and code, down the underlying-error chain")
    func chain() {
        let posix = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT))
        let cocoa = NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError,
                            userInfo: [NSUnderlyingErrorKey: posix])
        #expect(SyncExecutor.errorChain(cocoa) == "NSCocoaErrorDomain 4 ← NSPOSIXErrorDomain 2")
    }
}
