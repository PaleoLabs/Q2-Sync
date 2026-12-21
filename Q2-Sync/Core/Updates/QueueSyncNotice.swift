//
//  QueueSyncNotice.swift
//  Q2-Sync › Core › Updates
//
//  PURPOSE
//  Q2 Sync is no longer developed: QueueSync, its free successor, replaces
//  it (#181). This decides when the main window's banner saying so shows,
//  and holds the fixed addresses it uses.
//
//  HOW IT FITS
//  `QueueSyncBanner` (Views) shows the banner and saves when it was closed;
//  Help › Get QueueSync… opens `releasesPage` at any time. Q2 Sync keeps
//  working either way. The update check tells you about new QueueSync
//  releases (`AppUpdateChecker`, #182).
//
//  PRIVACY
//  The address is fixed. Whether QueueSync is installed is asked of macOS
//  on this Mac only; nothing is sent anywhere.
//

import Foundation

/// When the "Q2 Sync is replaced by QueueSync" banner shows.
enum QueueSyncNotice {

    /// QueueSync's releases page, where it's downloaded.
    static let releasesPage = URL(string: "https://github.com/PaleoLabs/QueueSync/releases")!

    /// QueueSync's bundle identifier, to tell whether it's installed.
    static let bundleIdentifier = "com.emediadesigns.QueueSync"

    /// UserDefaults key: `true` once QueueSync has been seen installed on
    /// this Mac. The banner and the automatic update notices then stop.
    static let foundKey = "queueSyncFound"

    /// How long closing the banner hides it: 14 days.
    static let hideInterval: TimeInterval = 14 * 24 * 60 * 60

    /// Whether the banner shows.
    ///
    /// - Parameters:
    ///   - closedAt: When the banner was last closed, or `nil` if never.
    ///   - queueSyncFound: Whether QueueSync is, or has ever been seen,
    ///     installed on this Mac. Once it has, the banner never shows again.
    ///   - now: The current time.
    /// - Returns: `true` unless QueueSync was found, or the banner was
    ///   closed less than `hideInterval` ago. A closing time in the future
    ///   (the Mac's clock was wrong then) counts as long ago, so a wrong
    ///   clock can't hide the banner for good.
    static func shows(closedAt: Date?, queueSyncFound: Bool, now: Date) -> Bool {
        if queueSyncFound { return false }
        guard let closedAt else { return true }
        let elapsed = now.timeIntervalSince(closedAt)
        return elapsed < 0 || elapsed >= hideInterval
    }
}
