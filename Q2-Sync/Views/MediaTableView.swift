//
//  MediaTableView.swift
//  Q2-Sync › Views
//
//  PURPOSE
//  The right-hand table of the Books, Episodes and Photos browsers: one
//  row per book, episode or photo, sortable columns, and the On Q2 icon. The columns are
//  given by the caller (`MediaColumn`), so each media type keeps its own
//  columns on one shared table.
//
//  HOW IT FITS
//  Shown on the right of `AudiobookBrowserView`, `PodcastBrowserView` and
//  `PhotoBrowserView`. An `NSTableView` wrapped for SwiftUI, like
//  `TrackTableView` (see `AppKitTableSupport.swift` for why AppKit):
//  plain reused cells however long the list is. Column widths are saved
//  by AppKit under the caller's autosave name.
//

import AppKit
import SwiftUI

/// One column of a `MediaTableView`.
struct MediaColumn<Item> {
    let id: String
    let title: String
    let width: CGFloat
    let minWidth: CGFloat
    var maxWidth: CGFloat? = nil
    /// Right-aligned header (numbers).
    var alignRight = false
    /// How the column sorts, or `nil` for a column that doesn't.
    var compare: ((Item, Item) -> ComparisonResult)? = nil
    /// Sorts by where each item stands with the Q2 (the On Q2 column), on
    /// the Q2 first; `compare` is then unused.
    var sortsByPlacement = false
    /// Builds the cell for an item and its Q2 placement.
    let cell: @MainActor (NSTableView, Item, TrackPlacement?) -> NSView
}

/// A sortable table of books, episodes or photos.
struct MediaTableView<Item: Identifiable & Equatable>: NSViewRepresentable where Item.ID == String {

    /// The items to show, in any order (the table sorts them).
    let items: [Item]

    /// The columns, in order.
    let columns: [MediaColumn<Item>]

    /// Columns hidden just now (the Show column under one show, say).
    var hiddenColumns: Set<String> = []

    /// The sort to start with, by column ID.
    let initialSort: (column: String, ascending: Bool)

    /// AppKit's name for saving the column widths.
    let autosaveName: String

    /// Where each item stands with the Q2.
    let placement: (Item) -> TrackPlacement?

    /// The files "Show in Finder" reveals for an item; `nil` where items
    /// have no files (photos): then the menu has no Show in Finder.
    var files: ((Item) -> [URL])? = { _ in [] }

    /// Called with the selected IDs whenever the selection changes.
    var onSelect: (Set<String>) -> Void = { _ in }

    /// Called by the right-click menu's "Show Info".
    var onShowInfo: () -> Void = {}

    /// Called by double-clicking a row.
    var onDoubleClick: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(columns: columns) }

    func makeNSView(context: Context) -> NSScrollView {
        let tableView = NSTableView()
        tableView.style = .inset
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        tableView.allowsColumnReordering = false
        tableView.allowsColumnResizing = true
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.rowHeight = 22

        for spec in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(spec.id))
            column.title = spec.title
            column.width = spec.width
            column.minWidth = spec.minWidth
            if let maxWidth = spec.maxWidth { column.maxWidth = maxWidth }
            if spec.compare != nil || spec.sortsByPlacement {
                column.sortDescriptorPrototype = NSSortDescriptor(key: spec.id, ascending: true)
            }
            if spec.alignRight { column.headerCell.alignment = .right }
            tableView.addTableColumn(column)
        }
        tableView.sortDescriptors = [NSSortDescriptor(key: initialSort.column, ascending: initialSort.ascending)]
        tableView.autosaveName = autosaveName
        tableView.autosaveTableColumns = true
        // Saved columns come back in their saved order, and a column added
        // since then (Length, #110) comes back last. Columns can't be
        // dragged, so put them back in the order given.
        for (index, spec) in columns.enumerated() {
            let current = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier(spec.id))
            if current >= 0, current != index { tableView.moveColumn(current, toColumn: index) }
        }

        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator
        context.coordinator.tableView = tableView
        tableView.target = context.coordinator
        tableView.doubleAction = #selector(Coordinator.rowDoubleClicked)

        let rowMenu = NSMenu()
        rowMenu.delegate = context.coordinator
        tableView.menu = rowMenu

        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        context.coordinator.fitColumnsWhenNarrowed(in: scrollView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.columns = columns
        coordinator.files = files
        coordinator.onSelect = onSelect
        coordinator.onShowInfo = onShowInfo
        coordinator.onDoubleClick = onDoubleClick
        var shownChanged = false
        for column in coordinator.tableView?.tableColumns ?? [] {
            let hidden = hiddenColumns.contains(column.identifier.rawValue)
            if column.isHidden != hidden {
                column.isHidden = hidden
                shownChanged = true
            }
        }
        // A column shown again (Show under All Episodes) can push the
        // last ones out of the pane.
        if shownChanged { coordinator.fitColumns() }
        coordinator.update(items: items, placements: items.map(placement))
    }

    // MARK: - Coordinator

    /// Data source, delegate and menu.
    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {

        weak var tableView: NSTableView?
        var columns: [MediaColumn<Item>]
        var files: ((Item) -> [URL])? = { _ in [] }
        var onSelect: (Set<String>) -> Void = { _ in }
        var onShowInfo: () -> Void = {}
        var onDoubleClick: () -> Void = {}

        /// The items as given, their marks, and the order shown (indexes
        /// into `items`, after sorting).
        private var items: [Item] = []
        private var itemIDs: [String] = []
        private var placements: [TrackPlacement?] = []
        private var order: [Int] = []

        /// `true` while applying an update from SwiftUI (see
        /// `TrackTableView.Coordinator.isUpdating`).
        private var isUpdating = false

        init(columns: [MediaColumn<Item>]) { self.columns = columns }

        /// Fits the columns whenever the pane changes size: when it first
        /// gets a width, and when it narrows (the info panel opening).
        /// Selector-based, so the observer goes away with the coordinator.
        func fitColumnsWhenNarrowed(in scrollView: NSScrollView) {
            let clip = scrollView.contentView
            clip.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(paneResized),
                                                   name: NSView.frameDidChangeNotification, object: clip)
        }

        @objc private func paneResized(_ notification: Notification) { fitColumns() }

        /// Shrinks the shown columns to fit if they're wider than the pane
        /// (the defaults or saved widths in a narrow pane, the info panel
        /// opening, a column shown again), so the last column shows without
        /// scrolling sideways (#102, #110). Never widens them: otherwise the
        /// user's widths stand.
        func fitColumns() {
            if let tableView { TableColumnFit.shrinkToPane(tableView) }
        }

        /// Takes new items or marks. A different list reloads and clears
        /// the selection (and says so); the same items with new details
        /// re-sort and reload, keeping the selection; changed marks only
        /// redraw.
        func update(items newItems: [Item], placements newPlacements: [TrackPlacement?]) {
            guard let tableView else { return }
            isUpdating = true
            defer { isUpdating = false }
            let newIDs = newItems.map(\.id)
            if newIDs != itemIDs {
                let hadSelection = !tableView.selectedRowIndexes.isEmpty
                items = newItems
                itemIDs = newIDs
                placements = newPlacements
                sortRows()
                tableView.reloadData()
                tableView.deselectAll(nil)
                if !order.isEmpty { tableView.scrollRowToVisible(0) }
                // Reported after this update: changing SwiftUI state during
                // one isn't allowed.
                if hadSelection {
                    let onSelect = onSelect
                    DispatchQueue.main.async { onSelect([]) }
                }
            } else if newItems != items || newPlacements != placements {
                let itemsChanged = newItems != items
                items = newItems
                placements = newPlacements
                // Same IDs, new details (a book re-added with its title and
                // author, #171) or sorted by On Q2: the rows can move, so
                // sort again and reload (keeping the selection) instead of
                // redrawing in place.
                if itemsChanged || isSortedByPlacement {
                    let selected = selectedIDs()
                    sortRows()
                    tableView.reloadData()
                    let rows = IndexSet(order.indices.filter { selected.contains(items[order[$0]].id) })
                    tableView.selectRowIndexes(rows, byExtendingSelection: false)
                    return
                }
                tableView.reloadData(forRowIndexes: IndexSet(integersIn: 0..<order.count),
                                     columnIndexes: IndexSet(integersIn: 0..<tableView.numberOfColumns))
            }
        }

        /// Applies the table's sort to `order`.
        private func sortRows() {
            order = Array(items.indices)
            guard let descriptor = tableView?.sortDescriptors.first, let key = descriptor.key,
                  let column = columns.first(where: { $0.id == key }) else { return }
            let ascending = descriptor.ascending
            let items = items, placements = placements
            let compare: (Int, Int) -> ComparisonResult
            if column.sortsByPlacement {
                compare = { TrackPlacement.order(placements[$0], placements[$1]) }
            } else if let byItem = column.compare {
                compare = { byItem(items[$0], items[$1]) }
            } else {
                return
            }
            order.sort { i, j in
                let result = compare(i, j)
                if result == .orderedSame { return i < j }
                return (result == .orderedAscending) == ascending
            }
        }

        /// Whether the table is sorted by the On Q2 column.
        private var isSortedByPlacement: Bool {
            guard let key = tableView?.sortDescriptors.first?.key else { return false }
            return columns.first { $0.id == key }?.sortsByPlacement == true
        }

        // MARK: Data source and delegate

        func numberOfRows(in tableView: NSTableView) -> Int { order.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let id = tableColumn?.identifier.rawValue, order.indices.contains(row),
                  let column = columns.first(where: { $0.id == id }) else { return nil }
            let index = order[row]
            return column.cell(tableView, items[index], placements[index])
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            let selected = selectedIDs()
            sortRows()
            tableView.reloadData()
            // Keep the same items selected after re-sorting.
            let rows = IndexSet(order.indices.filter { selected.contains(items[order[$0]].id) })
            tableView.selectRowIndexes(rows, byExtendingSelection: false)
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            if !isUpdating { onSelect(selectedIDs()) }
        }

        private func selectedIDs() -> Set<String> { Set(selectedItems().map(\.id)) }

        private func selectedItems() -> [Item] {
            guard let tableView else { return [] }
            return tableView.selectedRowIndexes.compactMap { order.indices.contains($0) ? items[order[$0]] : nil }
        }

        /// Double-clicking a row opens or closes the Info panel. Double-
        /// clicks on the header or empty space report no row and are ignored.
        @objc func rowDoubleClicked() {
            guard let tableView, tableView.clickedRow >= 0 else { return }
            onDoubleClick()
        }

        // MARK: Menu

        func menuNeedsUpdate(_ menu: NSMenu) {
            guard let tableView else { return }
            menu.removeAllItems()
            // Right-clicking an unselected row acts on that row.
            let clicked = tableView.clickedRow
            if clicked >= 0, !tableView.selectedRowIndexes.contains(clicked) {
                tableView.selectRowIndexes([clicked], byExtendingSelection: false)
            }
            let selected = selectedItems()
            let info = NSMenuItem(title: "Show Info", action: selected.isEmpty ? nil : #selector(showInfo),
                                  keyEquivalent: "")
            info.target = self
            menu.addItem(info)
            guard let files else { return }
            menu.addItem(.separator())
            let urls = selected.flatMap(files)
            let finder = NSMenuItem(title: "Show in Finder", action: urls.isEmpty ? nil : #selector(showInFinder(_:)),
                                    keyEquivalent: "")
            finder.target = self
            finder.representedObject = urls
            menu.addItem(finder)
        }

        @objc private func showInfo() { onShowInfo() }

        @objc private func showInFinder(_ item: NSMenuItem) {
            guard let urls = item.representedObject as? [URL], !urls.isEmpty else { return }
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }
}

/// Compares two values with `<`, for a `MediaColumn`'s number and date
/// sorting.
func valueOrder<Value: Comparable>(_ a: Value, _ b: Value) -> ComparisonResult {
    a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
}
