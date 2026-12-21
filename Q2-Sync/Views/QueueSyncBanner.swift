//
//  QueueSyncBanner.swift
//  Q2-Sync › Views
//
//  PURPOSE
//  The banner along the bottom of the main window's page saying Q2 Sync is
//  no longer developed and QueueSync replaces it (#181):
//
//      Q2 Sync is no longer developed. QueueSync replaces it …  [Get QueueSync]  ×
//
//  Get QueueSync opens QueueSync's releases page. × hides the banner for 14
//  days; then it comes back. Once QueueSync is installed on this Mac, the
//  banner never shows again, even if QueueSync is later deleted.
//
//  HOW IT FITS
//  `RootView` applies `QueueSyncBanner` to the detail area. When it shows is
//  `QueueSyncNotice.shows` (Core); this only saves when it was closed and
//  whether QueueSync was found, and checks again whenever Q2 Sync becomes
//  the active app (so installing QueueSync, or 14 days passing, takes effect
//  without a restart). Help › Get QueueSync… opens the same page.
//
//  LAYOUT (checked in the running app; the alternatives broke the window)
//  - The banner is stacked BELOW the page in a `VStack`. Above the page
//    (stacked, or in `safeAreaInset`), macOS 26's toolbar scroll edge
//    effect blurred the browsers' AppKit table headers just under it, and
//    `scrollEdgeEffectHidden` didn't help; a `safeAreaBar` let those
//    tables draw their headers under the banner.
//  - Its text has no `fixedSize(vertical:)`: measured at a narrow width it
//    asked for a huge height and pushed the whole window's content out of
//    view, sidebar too, so nothing could be scrolled or clicked.
//

import AppKit
import SwiftUI

/// Puts "Q2 Sync is no longer developed. QueueSync replaces it." below the
/// page it's applied to, while it should show.
struct QueueSyncBanner: ViewModifier {

    /// When the banner was last closed (seconds since 2001), 0 if never.
    @AppStorage("queueSyncNoticeClosedAt") private var closedAt: Double = 0

    /// `true` once QueueSync has been seen installed on this Mac.
    @AppStorage(QueueSyncNotice.foundKey) private var queueSyncFound = false

    /// Debug builds only: Help › Show QueueSync Banner (Debug) sets this, so
    /// the banner can be seen on a Mac with QueueSync installed. Closing the
    /// banner clears it.
    static let debugAlwaysShowKey = "debugAlwaysShowQueueSyncBanner"

    #if DEBUG
    @AppStorage(debugAlwaysShowKey) private var debugAlwaysShow = false
    #endif

    /// The time the banner was last checked against.
    @State private var now = Date()

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            content
            if isShown {
                Divider()
                QueueSyncBannerBar(close: close)
            }
        }
        .onAppear(perform: recheck)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            recheck()
        }
    }

    private var isShown: Bool {
        #if DEBUG
        if debugAlwaysShow { return true }
        #endif
        return QueueSyncNotice.shows(closedAt: closedAt == 0 ? nil : Date(timeIntervalSinceReferenceDate: closedAt),
                                     queueSyncFound: queueSyncFound, now: now)
    }

    /// × : hidden for 14 days.
    private func close() {
        closedAt = Date().timeIntervalSinceReferenceDate
        now = Date()
        #if DEBUG
        debugAlwaysShow = false
        #endif
    }

    /// Looks again for QueueSync and at the time.
    private func recheck() {
        now = Date()
        // Saves the find under `QueueSyncNotice.foundKey`, which updates
        // `queueSyncFound` above.
        if !queueSyncFound, SupportActions.queueSyncFound() {
            queueSyncFound = true
        }
    }
}

/// The banner itself: text, Get QueueSync, ×.
private struct QueueSyncBannerBar: View {
    let close: () -> Void

    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.forward.circle.fill")
                .font(.title2)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            // Two lines at most, then it's cut (see LAYOUT above).
            Text("\(Text("Q2 Sync is no longer developed.").bold()) QueueSync replaces it: free, open source, and for more players.")
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Get QueueSync") { openURL(QueueSyncNotice.releasesPage) }
                .fixedSize()
                .help("Open QueueSync's download page on GitHub")
            Button(action: close) {
                Label("Hide for 14 Days", systemImage: "xmark")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .help("Hide for 14 days")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        // Yellow so it stands out. Translucent over the window, so the
        // text keeps its normal colour and reads in light and dark mode.
        // Kept inside the safe area: by default a background colour spreads
        // into it, and on macOS 26 that reached behind the sidebar.
        .background(Color.yellow.opacity(0.3), ignoresSafeAreaEdges: [])
    }
}
