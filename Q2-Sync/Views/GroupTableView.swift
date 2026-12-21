//
//  GroupTableView.swift
//  Q2-Sync › Views
//
//  PURPOSE
//  A browser's list on the left (artists, albums, genres, playlists,
//  authors, shows), with where each stands with the Q2 (on the Q2 /
//  partly / next sync) and its item count. Items that can't be copied are
//  marked on the right, in the item table, not here. Every column sorts
//  by its header (#163); the list opens in name order.
//
//  HOW IT FITS
//  The left pane of `LibraryCategoryView`, `AudiobookBrowserView`,
//  `PodcastBrowserView` and `PhotoBrowserView` (whose album list adds
//  section heading rows, "Media Types" and "My Albums"). An `NSTableView` wrapped for
//  SwiftUI, like `TrackTableView` (see `AppKitTableSupport.swift` for
//  why): plain reused cells however long the list is.
//

import AppKit
import SwiftUI

/// One row of the group list: the group plus its marks.
struct GroupRow: Identifiable, Equatable {
    let group: TrackGroup
    let marks: GroupMarks?
    let hasQ2: Bool
    /// An SF Symbol for the row's kind, only in lists whose rows are of
    /// different kinds (Playlists: regular, smart, folder). `nil` in lists
    /// of one kind (artists, authors, shows), which show no icons.
    var symbol: String? = nil
    /// The kind in words, shown when hovering over `symbol`.
    var symbolHelp: String? = nil
    var id: String { group.id }

    /// What the row shows, without comparing every song ID in the group
    /// (a big genre holds thousands). A group's songs only change with a
    /// new library read, which rebuilds the marks too.
    static func == (a: GroupRow, b: GroupRow) -> Bool {
        a.group.id == b.group.id && a.group.title == b.group.title && a.group.subtitle == b.group.subtitle
            && a.group.trackIDs.count == b.group.trackIDs.count && a.marks == b.marks && a.hasQ2 == b.hasQ2 && a.symbol == b.symbol && a.symbolHelp == b.symbolHelp
    }
}

/// The list of groups, with single selection.
struct GroupTableView: NSViewRepresentable {

    let rows: [GroupRow]
    /// The first column's title, e.g. "Artist".
    let title: String
    /// The selected group's ID.
    @Binding var selection: String?
    /// Section headings, by the ID of the row each comes before. Only the
    /// Photos album list has them; other lists pass none.
    var headings: [String: String] = [:]
    /// A group's files, for the right-click menu's "Show in Finder"; `nil`
    /// where groups have no files (Photos albums): then there's no menu.
    var files: ((TrackGroup) -> [URL])? = { _ in [] }
    /// The count column's title, e.g. "Songs" or "Books".
    var countTitle = "Songs"

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeNSView(context: Context) -> NSScrollView {
        let tableView = NSTableView()
        tableView.style = .inset
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = false
        tableView.allowsEmptySelection = true
        tableView.allowsColumnReordering = false
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        // Headings scroll with the list, as in the Photos sidebar.
        tableView.floatsGroupRows = false

        let name = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        name.title = title
        // Narrow enough that the "On Q2" and count columns still fit when
        // the browser squeezes this list (Song Info open, a narrow window)
        // and an always-shown scroll bar takes its width (#179).
        name.minWidth = 80
        name.sortDescriptorPrototype = NSSortDescriptor(key: "name", ascending: true)
        tableView.addTableColumn(name)
        let q2 = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("q2"))
        q2.title = "On Q2"
        q2.width = 48
        q2.minWidth = 48
        q2.maxWidth = 48
        // On Q2 first, as in the tables on the right.
        q2.sortDescriptorPrototype = NSSortDescriptor(key: "q2", ascending: true)
        tableView.addTableColumn(q2)
        let songs = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("songs"))
        songs.title = countTitle
        // Wide enough for its title ("Episodes") with room for a sort
        // arrow, so the header isn't cut to "Episo…" (#102).
        let titleWidth = ceil(songs.headerCell.cellSize.width) + 12
        songs.width = max(48, titleWidth)
        songs.minWidth = max(40, titleWidth)
        songs.maxWidth = max(80, titleWidth)
        songs.headerCell.alignment = .right
        songs.sortDescriptorPrototype = NSSortDescriptor(key: "songs", ascending: true)
        tableView.addTableColumn(songs)
        tableView.sortDescriptors = [NSSortDescriptor(key: "name", ascending: true)]

        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator
        context.coordinator.tableView = tableView
        let rowMenu = NSMenu()
        rowMenu.delegate = context.coordinator
        tableView.menu = files == nil ? nil : rowMenu

        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        context.coordinator.fitColumnsWhenResized(in: scrollView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.selection = $selection
        coordinator.files = files
        coordinator.tableView?.tableColumns.first?.title = title
        coordinator.tableView?.tableColumns.last?.title = countTitle
        coordinator.update(rows: rows, headings: headings, selection: selection)
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {

        weak var tableView: NSTableView?
        var selection: Binding<String?>
        var files: ((TrackGroup) -> [URL])? = { _ in [] }

        /// Fits the columns to the pane whenever it changes size, as the
        /// songs table does. With System Settings › Appearance › Show scroll
        /// bars on Always, the scroll bar takes its own width and covered
        /// the count column (#179); the name column now narrows instead.
        /// Selector-based, so the observer goes away with the coordinator.
        func fitColumnsWhenResized(in scrollView: NSScrollView) {
            let clip = scrollView.contentView
            clip.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(paneResized),
                                                   name: NSView.frameDidChangeNotification, object: clip)
        }

        @objc private func paneResized(_ notification: Notification) {
            if let tableView { TableColumnFit.shrinkToPane(tableView) }
        }

        /// A table row: a group, or a section heading above groups.
        enum Entry: Equatable {
            case group(GroupRow)
            case heading(String)

            var id: String {
                switch self {
                case .group(let row): row.id
                case .heading(let title): "heading:" + title
                }
            }

            var group: GroupRow? {
                if case .group(let row) = self { row } else { nil }
            }
        }

        private var rows: [Entry] = []
        /// The groups and headings as SwiftUI last gave them, in name order.
        private var groups: [GroupRow] = []
        private var headings: [String: String] = [:]
        private var rowIDs: [String] = []
        /// `true` when any row has a kind icon: then every row gets the
        /// slot, so titles line up.
        private var hasIcons = false
        /// `true` while applying an update from SwiftUI (see
        /// `TrackTableView.Coordinator.isUpdating`).
        private var isUpdating = false

        init(selection: Binding<String?>) { self.selection = selection }

        func update(rows groups: [GroupRow], headings: [String: String], selection selected: String?) {
            guard let tableView else { return }
            isUpdating = true
            defer { isUpdating = false }
            self.groups = groups
            self.headings = headings
            let newRows = sortedEntries()
            let newIDs = newRows.map(\.id)
            hasIcons = groups.contains { $0.symbol != nil }
            if newIDs != rowIDs {
                rows = newRows
                rowIDs = newIDs
                tableView.reloadData()
            } else if newRows != rows {
                rows = newRows
                // Marks changed: redraw rows in place (keeps the selection).
                tableView.reloadData(forRowIndexes: IndexSet(integersIn: 0..<rows.count),
                                     columnIndexes: IndexSet(integersIn: 0..<tableView.numberOfColumns))
            }
            // Follow the selection SwiftUI holds (cleared when the
            // category changes, say).
            let wanted = selected.flatMap { rowIDs.firstIndex(of: $0) }
            if tableView.selectedRow != (wanted ?? -1) {
                if let wanted {
                    tableView.selectRowIndexes([wanted], byExtendingSelection: false)
                    tableView.scrollRowToVisible(wanted)
                } else {
                    tableView.deselectAll(nil)
                }
            }
        }

        /// The rows in the header's sort, each heading kept above its
        /// section.
        private func sortedEntries() -> [Entry] {
            let descriptor = tableView?.sortDescriptors.first
            let compare: ((GroupRow, GroupRow) -> ComparisonResult)?
            switch descriptor?.key {
            case "q2":
                compare = { GroupMarks.order($0.hasQ2 ? $0.marks : nil, $1.hasQ2 ? $1.marks : nil) }
            case "songs":
                compare = { a, b in
                    let x = a.marks?.total ?? a.group.trackIDs.count, y = b.marks?.total ?? b.group.trackIDs.count
                    return x < y ? .orderedAscending : x > y ? .orderedDescending : .orderedSame
                }
            default:
                compare = nil
            }
            let ascending = descriptor?.ascending ?? true
            // Each heading starts a section, sorted on its own under it.
            var sections: [(heading: String?, rows: [GroupRow])] = []
            for row in groups {
                if let heading = headings[row.id] {
                    sections.append((heading, [row]))
                } else if sections.isEmpty {
                    sections.append((nil, [row]))
                } else {
                    sections[sections.count - 1].rows.append(row)
                }
            }
            return sections.flatMap { section -> [Entry] in
                let sorted = GroupListSort.sorted(section.rows, ascending: ascending, by: compare).map(Entry.group)
                return section.heading.map { [.heading($0)] + sorted } ?? sorted
            }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            let selected = selection.wrappedValue
            isUpdating = true
            defer { isUpdating = false }
            rows = sortedEntries()
            rowIDs = rows.map(\.id)
            tableView.reloadData()
            // The selected row stays selected, wherever it moved to.
            if let selected, let index = rowIDs.firstIndex(of: selected) {
                tableView.selectRowIndexes([index], byExtendingSelection: false)
                tableView.scrollRowToVisible(index)
            }
        }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            guard rows.indices.contains(row) else { return 22 }
            guard let group = rows[row].group else { return 26 }
            return group.group.subtitle != nil ? 34 : 22
        }

        func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
            rows.indices.contains(row) && rows[row].group == nil
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            rows.indices.contains(row) && rows[row].group != nil
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard rows.indices.contains(row) else { return nil }
            // A heading spans the row (AppKit asks with no column).
            if case .heading(let title) = rows[row] { return TableCells.heading(tableView, title) }
            guard let id = tableColumn?.identifier.rawValue, let item = rows[row].group else { return nil }
            switch id {
            case "name":
                return TableCells.twoLine(tableView, title: item.group.title, subtitle: item.group.subtitle,
                                          iconSlot: hasIcons, symbol: item.symbol, symbolHelp: item.symbolHelp)
            case "q2":
                // The Q2 state alone; can't-copy locks are on the items.
                let q2 = item.hasQ2 ? item.marks.flatMap(TableIcon.groupQ2) : nil
                // Nothing on the Q2 or coming: a dash, as for an item not
                // chosen in the table on the right (#108).
                let isNotChosen = item.hasQ2 && (item.marks?.syncable ?? 0) > 0
                return TableCells.icons(tableView, id: id, [q2], placeholder: isNotChosen,
                                        placeholderHelp: "Nothing here is on your Q2 or chosen for it.")
            case "songs":
                return TableCells.text(tableView, id: id, (item.marks?.total ?? item.group.trackIDs.count).formatted(),
                                       secondary: true, monospacedDigits: true, alignment: .right)
            default:
                return nil
            }
        }

        /// The right-click menu for a row. It acts on that row without
        /// changing the selection.
        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let files, let row = tableView?.clickedRow, rows.indices.contains(row),
                  let group = rows[row].group?.group else { return }
            // Dimmed when one Finder window can't show the whole group.
            let items = FinderReveal.items(for: files(group))
            let finder = NSMenuItem(title: "Show in Finder", action: items == nil ? nil : #selector(showInFinder(_:)),
                                    keyEquivalent: "")
            finder.target = self
            finder.representedObject = items
            menu.addItem(finder)
        }

        @objc private func showInFinder(_ item: NSMenuItem) {
            guard let urls = item.representedObject as? [URL] else { return }
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isUpdating, let tableView else { return }
            let row = tableView.selectedRow
            let id = rows.indices.contains(row) ? rows[row].group?.id : nil
            if selection.wrappedValue != id { selection.wrappedValue = id }
        }
    }
}
