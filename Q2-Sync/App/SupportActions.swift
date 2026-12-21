//
//  SupportActions.swift
//  Q2-Sync › App
//
//  PURPOSE
//  The small "open something elsewhere" actions used by menus and buttons:
//  the sync logs, the release notes, QueueSync's download page, reporting a
//  problem, and showing the card in Finder. Also whether QueueSync is
//  installed on this Mac.
//
//  PRIVACY
//  The web links are fixed addresses. Nothing about you, your Mac, your
//  library or your Q2 is put in them.
//

import AppKit

/// Actions that hand something to Finder or the web browser.
@MainActor
enum SupportActions {

    /// The About panel's link to the project.
    static let project = URL(string: "https://github.com/PaleoLabs/Q2-Sync")!

    /// The About panel's link to the license.
    static let license = URL(string: "https://github.com/PaleoLabs/Q2-Sync/blob/main/LICENSE")!

    /// Help › Release Notes.
    static let releaseNotes = URL(string: "https://github.com/PaleoLabs/Q2-Sync/releases")!

    /// Help › Report a Problem…: a new issue from the bug report form (`.github/ISSUE_TEMPLATE/bug_report.yml`).
    static let newIssue = URL(string: "https://github.com/PaleoLabs/Q2-Sync/issues/new?template=bug_report.yml")!

    /// Opens QueueSync's latest release's page, to download it.
    static func showLatestRelease() {
        NSWorkspace.shared.open(AppUpdateChecker.downloadPage)
    }

    /// Whether QueueSync is, or has ever been seen, installed on this Mac
    /// (asked of macOS by bundle ID; nothing is sent anywhere). The first
    /// find is saved, so the banner and automatic update notices stay off
    /// even if QueueSync is later deleted.
    static func queueSyncFound() -> Bool {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: QueueSyncNotice.foundKey) { return true }
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: QueueSyncNotice.bundleIdentifier) != nil
        else { return false }
        defaults.set(true, forKey: QueueSyncNotice.foundKey)
        return true
    }

    /// Opens the folder of sync logs in Finder, creating it if needed.
    static func showSyncLogs() {
        let folder = SyncLog.logsDirectory
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    /// Opens the card in a Finder window.
    static func showCardInFinder(_ connected: ConnectedDevice) {
        let url = connected.accessURL ?? connected.volume.url
        // If macOS won't open the folder, select it in Finder instead.
        if !NSWorkspace.shared.open(url) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
