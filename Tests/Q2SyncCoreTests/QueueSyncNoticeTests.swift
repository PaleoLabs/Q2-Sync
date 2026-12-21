//
//  QueueSyncNoticeTests.swift
//  Q2-Sync › Tests
//
//  When the "Q2 Sync is replaced by QueueSync" banner shows (#181).
//

import Foundation
import Testing
@testable import Q2SyncCore

@Suite("QueueSync notice")
struct QueueSyncNoticeTests {

    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let day: TimeInterval = 24 * 60 * 60

    @Test("Shows until it's closed")
    func showsByDefault() {
        #expect(QueueSyncNotice.shows(closedAt: nil, queueSyncFound: false, now: now))
    }

    @Test("Closing hides it for 14 days, then it comes back")
    func closingHidesFor14Days() {
        func shows(closedDaysAgo days: Double) -> Bool {
            QueueSyncNotice.shows(closedAt: now.addingTimeInterval(-days * day), queueSyncFound: false, now: now)
        }
        #expect(!shows(closedDaysAgo: 0))
        #expect(!shows(closedDaysAgo: 13.9))
        #expect(shows(closedDaysAgo: 14))
        #expect(shows(closedDaysAgo: 60))
    }

    @Test("Never shows once QueueSync is found")
    func hiddenOnceQueueSyncFound() {
        #expect(!QueueSyncNotice.shows(closedAt: nil, queueSyncFound: true, now: now))
        #expect(!QueueSyncNotice.shows(closedAt: now.addingTimeInterval(-60 * day), queueSyncFound: true, now: now))
    }

    @Test("A closing time in the future doesn't hide it")
    func futureClosingTime() {
        #expect(QueueSyncNotice.shows(closedAt: now.addingTimeInterval(day), queueSyncFound: false, now: now))
    }

    @Test("Points to QueueSync's releases")
    func addresses() {
        #expect(QueueSyncNotice.releasesPage.absoluteString == "https://github.com/PaleoLabs/QueueSync/releases")
        #expect(QueueSyncNotice.hideInterval == 14 * day)
    }
}
