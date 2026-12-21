//
//  QueueSyncBanner.swift
//  Q2-Sync › Views
//
//  PURPOSE
//  The banner across the top of the main window saying Q2 Sync is no
//  longer developed and QueueSync replaces it (#181):
//
//      Q2 Sync is no longer developed. QueueSync replaces it …  [Get QueueSync]  ×
//
//  Get QueueSync opens QueueSync's releases page. × hides the banner for 14
//  days; then it comes back. Once QueueSync is installed on this Mac, the
//  banner never shows again, even if QueueSync is later deleted.
//
//  HOW IT FITS
//  Shown by `RootView` above the detail area. When it shows is
//  `QueueSyncNotice.shows` (Core); this view only saves when it was closed
//  and whether QueueSync was found, and checks again whenever Q2 Sync
//  becomes the active app (so installing QueueSync, or 14 days passing,
//  takes effect without a restart). Help › Get QueueSync… opens the same page.
//

import AppKit
import SwiftUI

/// "Q2 Sync is no longer developed. QueueSync replaces it."
struct QueueSyncBanner: View {

    /// When the banner was last closed (seconds since 2001), 0 if never.
    @AppStorage("queueSyncNoticeClosedAt") private var closedAt: Double = 0

    /// `true` once QueueSync has been seen installed on this Mac.
    @AppStorage("queueSyncFound") private var queueSyncFound = false

    /// Debug builds only: Help › Show QueueSync Banner (Debug) sets this, so
    /// the banner can be seen on a Mac with QueueSync installed. Closing the
    /// banner clears it.
    static let debugAlwaysShowKey = "debugAlwaysShowQueueSyncBanner"

    #if DEBUG
    @AppStorage(debugAlwaysShowKey) private var debugAlwaysShow = false
    #endif

    /// The time the banner was last checked against.
    @State private var now = Date()

    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if isShown {
                VStack(spacing: 0) {
                    banner
                    Divider()
                }
            }
        }
        .onAppear(perform: recheck)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            recheck()
        }
    }

    private var banner: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.forward.circle.fill")
                .font(.title2)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text("\(Text("Q2 Sync is no longer developed.").bold()) QueueSync replaces it: free, open source, and for more players. Q2 Sync keeps working.")
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Get QueueSync") { openURL(QueueSyncNotice.releasesPage) }
                .help("Open QueueSync's download page on GitHub")
            Button {
                closedAt = Date().timeIntervalSinceReferenceDate
                now = Date()
                #if DEBUG
                debugAlwaysShow = false
                #endif
            } label: {
                Label("Hide for 14 Days", systemImage: "xmark")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .help("Hide for 14 days")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var isShown: Bool {
        #if DEBUG
        if debugAlwaysShow { return true }
        #endif
        return QueueSyncNotice.shows(closedAt: closedAt == 0 ? nil : Date(timeIntervalSinceReferenceDate: closedAt),
                              queueSyncFound: queueSyncFound, now: now)
    }

    /// Looks again for QueueSync and at the time.
    private func recheck() {
        now = Date()
        if !queueSyncFound,
           NSWorkspace.shared.urlForApplication(withBundleIdentifier: QueueSyncNotice.bundleIdentifier) != nil {
            queueSyncFound = true
        }
    }
}
