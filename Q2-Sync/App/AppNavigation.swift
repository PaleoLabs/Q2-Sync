//
//  AppNavigation.swift
//  Q2-Sync › App
//
//  PURPOSE
//  Where you are in the main window, kept outside the views so the menus can
//  read and change it: the selected sidebar row, the Q2 page's tab, the
//  songs selected in the library browser, and the search or filter field
//  Edit › Find would focus.
//
//  HOW IT FITS
//  Owned by `AutoSyncController`. `RootView` and `DeviceView` show what it
//  says; the commands in `AppCommands.swift` use it.
//

import AppKit
import Observation

/// A search or filter field that Edit › Find can put the cursor in.
enum FilterField: Equatable {
    /// The toolbar's search field in the library or Books browser.
    case library
    /// "Filter" on the Q2's Music tab.
    case musicTab
    /// "Search" on the Q2's Audiobooks tab.
    case audiobooksTab
    /// "Search" on the Q2's Podcasts tab.
    case podcastsTab
    /// "Search" on the Q2's Photos tab.
    case photosTab
    /// The filter above the lists in the sync preview.
    case syncPreview
}

/// A part of the Q2's General tab that a menu item can scroll to.
enum GeneralTabSection: Hashable {
    case firmwareUpdates
    case podData
}

/// The main window's selection, shared by its views and the menu bar.
@MainActor
@Observable
final class AppNavigation {

    /// The selected sidebar row. Starts on "Connect Your Q2" until a Q2
    /// has been set up on this Mac, then on Artists, or on the Q2's page
    /// if it's connected when the window first appears.
    var selection: SidebarItem? {
        didSet {
            // The tab is kept when you leave the Q2's page and come back
            // (#123), like the browsers keep their selection. A Q2 that
            // connects opens on General (`deviceChanged`).
            if case .device = selection { return }
            // Edits not applied are thrown away when you leave, like Finder.
            if case .device = oldValue { onLeaveDevicePage?() }
        }
    }

    /// `false` until the main window has appeared once since launch. Q2
    /// Sync can run in the menu bar with no window, so this isn't launch.
    @ObservationIgnored private var hasWindowAppeared = false

    /// Called when the sidebar leaves the Q2's page. Set by
    /// `AutoSyncController` to throw away unapplied edits.
    @ObservationIgnored var onLeaveDevicePage: (() -> Void)?

    /// Which tab of the Q2's page is showing. Kept while you visit the
    /// sidebar's browsers; back to General when a Q2 connects or goes.
    var deviceTab: DeviceTab = .general

    /// The part of the General tab to scroll into view, set by a menu
    /// item whose result appears there. The tab clears it once there.
    var sectionToReveal: GeneralTabSection?

    /// Files of the songs selected in the library browser, for File › Show
    /// in Finder.
    var selectedSongFiles: [URL] = []

    /// `true` while the main window (or a sheet on it) is the one in use.
    /// `false` while it's closed or the help or Settings window is in front.
    private(set) var isMainWindowFront = false

    /// The filter fields on screen.
    private var filterFields: [FilterField] = []

    /// Goes up each time Find is chosen; the filter field on top watches it.
    private(set) var findRequests = 0

    /// The filter field Edit › Find would focus, if any is on screen. The
    /// sync preview's comes first: it opens over the Music tab.
    var filterField: FilterField? {
        filterFields.contains(.syncPreview) ? .syncPreview : filterFields.first
    }

    /// Creates the state and starts watching which window is in front.
    ///
    /// - Parameter hasKnownDevices: Whether a Q2 has been set up before.
    init(hasKnownDevices: Bool) {
        selection = hasKnownDevices ? .library(.artists) : .connectQ2
        let center = NotificationCenter.default
        // A sheet never becomes the "main" window; its parent stays main.
        center.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main) { [weak self] note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                self?.isMainWindowFront = DockIconController.isMainWindow(window)
            }
        }
        center.addObserver(forName: NSWindow.didResignMainNotification, object: nil, queue: .main) { [weak self] note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                if DockIconController.isMainWindow(window) { self?.isMainWindowFront = false }
            }
        }
    }

    /// Selects the Q2 when it connects, like Finder, and leaves its page
    /// when it goes.
    ///
    /// - Parameter uuid: The connected card, or `nil` if none is.
    func deviceChanged(to uuid: String?) {
        if let uuid {
            // A Q2 that connects opens on General, like Finder; coming
            // back to its page later keeps the tab you left it on.
            if selection != .device(uuid: uuid) { deviceTab = .general }
            selection = .device(uuid: uuid)
        } else if case .device = selection {
            selection = .connectQ2
            deviceTab = .general
        }
    }

    /// Puts the sidebar right when the window appears: a Q2 may have come
    /// or gone while it was closed. A library row stays selected, except
    /// the first time the window appears: a Q2 already connected then is
    /// shown, like Finder shows a connected iPod when it opens (#95).
    func reconcile(connected uuid: String?) {
        defer { hasWindowAppeared = true }
        if !hasWindowAppeared, let uuid {
            deviceChanged(to: uuid)
            return
        }
        switch selection {
        case .device(let shown) where shown != uuid: deviceChanged(to: uuid)
        case .connectQ2 where uuid != nil: deviceChanged(to: uuid)
        default: break
        }
    }

    /// A filter field came on screen.
    func filterAppeared(_ field: FilterField) {
        filterDisappeared(field)
        filterFields.append(field)
    }

    /// A filter field left the screen.
    func filterDisappeared(_ field: FilterField) {
        filterFields.removeAll { $0 == field }
    }

    /// Asks the filter field on top to take the cursor.
    func find() {
        findRequests += 1
    }
}
