//
//  AppUpdateTests.swift
//  Q2-Sync › Tests
//
//  PURPOSE
//  Tests for reading GitHub's answer about the latest QueueSync release
//  (#182) and deciding whether it's newer than the running app. No network
//  is used.
//

import Foundation
import Testing
@testable import Q2SyncCore

@Suite("App updates")
struct AppUpdateTests {

    @Test("Reads the tag from GitHub's answer")
    func parses() throws {
        let release = try AppRelease.parseGitHub(Data(#"""
        {"tag_name": "v0.3.0", "name": "Q2 Sync 0.3.0", "draft": false, "prerelease": false}
        """#.utf8))
        #expect(release.tag == "v0.3.0")
        #expect(release.version == "0.3.0")
    }

    @Test("Refuses drafts, pre-releases, tags with no version and other answers", arguments: [
        #"{"tag_name": "v0.3.0", "draft": true}"#,
        #"{"tag_name": "v0.3.0", "prerelease": true}"#,
        #"{"tag_name": "nightly"}"#,
        #"{"message": "Not Found"}"#,
        "<html></html>",
    ])
    func refuses(json: String) {
        #expect(throws: FirmwareCheckError.unexpectedResponse) {
            try AppRelease.parseGitHub(Data(json.utf8))
        }
    }

    @Test("A newer release is offered", arguments: [
        ("v0.3.0", "0.2"), ("v0.2.1", "0.2"), ("v1.0.0", "0.9"), ("v0.10.0", "0.9"),
    ])
    func newer(tag: String, current: String) {
        #expect(AppRelease(tag: tag).isNewer(than: current))
    }

    @Test("The same or an older release isn't", arguments: [
        ("v0.2.0", "0.2"), ("v0.2", "0.2.0"), ("v0.1.0", "0.2"), ("v0.2.0", "0.3"), ("v0.3.0", ""),
    ])
    func notNewer(tag: String, current: String) {
        #expect(!AppRelease(tag: tag).isNewer(than: current))
    }

    @Test("Asks for QueueSync's releases, which replace Q2 Sync")
    func asksForQueueSync() {
        #expect(AppUpdateChecker.latestReleaseURL.absoluteString
                == "https://api.github.com/repos/PaleoLabs/QueueSync/releases/latest")
        #expect(AppUpdateChecker.downloadPage.absoluteString
                == "https://github.com/PaleoLabs/QueueSync/releases/latest")
    }

    @Test("Every QueueSync release from 1.0.0 is newer than Q2 Sync's last version", arguments: [
        "v1.0.0", "v1.0.1", "v1.2.0", "v2.0.0",
    ])
    func queueSyncReleasesAreNewer(tag: String) {
        #expect(AppRelease(tag: tag).isNewer(than: "0.6.0"))
    }
}
