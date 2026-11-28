//
//  PhotoTableView.swift
//  Q2-Sync › Views
//
//  PURPOSE
//  The Albums browser's sortable table of photos: name (with a heart for
//  favourites), date, size in pixels, and where each photo stands with
//  the Q2 (On Q2 / Next sync / Not chosen). Oldest first, like Photos.
//
//  HOW IT FITS
//  Shown on the right of `PhotoBrowserView`. An `NSTableView` wrapped for
//  SwiftUI, like `TrackTableView` (see `AppKitTableSupport.swift` for why
//  AppKit): All Photos is thousands of rows, and SwiftUI's `Table` built
//  a view per cell, so choosing it hung the app. Column widths are saved
//  by AppKit ("PhotoTable" autosave).
//

import AppKit
import SwiftUI

/// A table of photos.
struct PhotoTableView: NSViewRepresentable {

    /// The photos to show, in any order (the table sorts them).
    let photos: [PhotoAsset]

    /// Q2 marks for the photos.
    let marks: PhotoMarks

    /// Called with the selected photos' IDs whenever the selection changes.
    var onSelect: (Set<PhotoAsset.ID>) -> Void = { _ in }

    /// Called by the right-click menu's "Show Info".
    var onShowInfo: () -> Void = {}

    /// Called by double-clicking a photo.
    var onDoubleClick: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let tableView = NSTableView()
        tableView.style = .inset
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        tableView.allowsColumnReordering = false
        tableView.allowsColumnResizing = true
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.rowHeight = 22

        for spec in Coordinator.columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(spec.id))
            column.title = spec.title
            column.width = spec.width
            column.minWidth = spec.minWidth
            if let maxWidth = spec.maxWidth { column.maxWidth = maxWidth }
            if let key = spec.sortKey {
                column.sortDescriptorPrototype = NSSortDescriptor(key: key, ascending: true)
            }
            if spec.id == "size" { column.headerCell.alignment = .right }
            tableView.addTableColumn(column)
        }
        // Oldest first, like Photos.
        tableView.sortDescriptors = [NSSortDescriptor(key: "date", ascending: true)]
        tableView.autosaveName = "PhotoTable"
        tableView.autosaveTableColumns = true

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
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.onSelect = onSelect
        context.coordinator.onShowInfo = onShowInfo
        context.coordinator.onDoubleClick = onDoubleClick
        context.coordinator.update(photos: photos, marks: marks)
    }

    // MARK: - Coordinator

    /// Data source, delegate and menu.
    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {

        struct ColumnSpec {
            let id: String
            let title: String
            let width: CGFloat
            let minWidth: CGFloat
            var maxWidth: CGFloat? = nil
            var sortKey: String? = nil
        }

        static let columns: [ColumnSpec] = [
            ColumnSpec(id: "name", title: "Name", width: 220, minWidth: 140, sortKey: "name"),
            ColumnSpec(id: "date", title: "Date", width: 150, minWidth: 120, maxWidth: 180, sortKey: "date"),
            ColumnSpec(id: "size", title: "Size", width: 100, minWidth: 80, maxWidth: 120, sortKey: "size"),
            ColumnSpec(id: "q2", title: "Q2", width: 130, minWidth: 100),
        ]

        weak var tableView: NSTableView?
        var onSelect: (Set<PhotoAsset.ID>) -> Void = { _ in }
        var onShowInfo: () -> Void = {}
        var onDoubleClick: () -> Void = {}

        /// The photos as given, their marks, and the order shown (indexes
        /// into `photos`, after sorting).
        private var photos: [PhotoAsset] = []
        private var photoIDs: [PhotoAsset.ID] = []
        private var placements: [TrackPlacement?] = []
        private var order: [Int] = []

        /// `true` while applying an update from SwiftUI (see
        /// `TrackTableView.Coordinator.isUpdating`).
        private var isUpdating = false

        /// Takes new photos or marks. A different list reloads and clears
        /// the selection; changed marks only redraw.
        func update(photos newPhotos: [PhotoAsset], marks: PhotoMarks) {
            guard let tableView else { return }
            isUpdating = true
            defer { isUpdating = false }
            let newIDs = newPhotos.map(\.id)
            let newPlacements = newPhotos.map { marks.placement(of: $0) }
            if newIDs != photoIDs {
                photos = newPhotos
                photoIDs = newIDs
                placements = newPlacements
                sortRows()
                tableView.reloadData()
                tableView.deselectAll(nil)
                if !order.isEmpty { tableView.scrollRowToVisible(0) }
            } else if newPlacements != placements {
                placements = newPlacements
                tableView.reloadData(forRowIndexes: IndexSet(integersIn: 0..<order.count),
                                     columnIndexes: IndexSet(integersIn: 0..<tableView.numberOfColumns))
            }
        }

        /// Applies the table's sort to `order`.
        private func sortRows() {
            order = Array(photos.indices)
            guard let descriptor = tableView?.sortDescriptors.first, let key = descriptor.key else { return }
            let ascending = descriptor.ascending
            let photos = photos
            order.sort { i, j in
                let a = photos[i], b = photos[j]
                let result: ComparisonResult
                switch key {
                case "name": result = a.displayName.localizedStandardCompare(b.displayName)
                case "date": result = a.created < b.created ? .orderedAscending
                                 : a.created > b.created ? .orderedDescending : .orderedSame
                case "size": result = a.pixelCount < b.pixelCount ? .orderedAscending
                                 : a.pixelCount > b.pixelCount ? .orderedDescending : .orderedSame
                default:     result = .orderedSame
                }
                if result == .orderedSame { return i < j }
                return (result == .orderedAscending) == ascending
            }
        }

        // MARK: Data source and delegate

        func numberOfRows(in tableView: NSTableView) -> Int { order.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let id = tableColumn?.identifier.rawValue, order.indices.contains(row) else { return nil }
            let index = order[row]
            let photo = photos[index]
            switch id {
            case "name":
                return Self.labelCell(tableView, id: id, photo.displayName, secondary: false,
                                      trailing: photo.isFavorite ? "heart.fill" : nil,
                                      trailingHelp: "A favourite in Photos", toolTip: photo.displayName)
            case "date":
                return TableCells.text(tableView, id: id,
                                       photo.created.formatted(date: .abbreviated, time: .shortened),
                                       secondary: true, monospacedDigits: true)
            case "size":
                return TableCells.text(tableView, id: id, "\(photo.pixelWidth) × \(photo.pixelHeight)",
                                       secondary: true, monospacedDigits: true, alignment: .right)
            case "q2":
                switch placements[index] {
                case .onQ2:
                    return Self.labelCell(tableView, id: id, "On Q2", secondary: false,
                                          leading: "checkmark.circle.fill", leadingColor: .systemGreen, toolTip: nil)
                case .nextSync:
                    return Self.labelCell(tableView, id: id, "Next sync", secondary: true,
                                          leading: "arrow.down.circle", leadingColor: .secondaryLabelColor,
                                          toolTip: "Copied to the Q2 at the next sync.")
                case .notChosen:
                    return Self.labelCell(tableView, id: id, "Not chosen", secondary: true,
                                          leading: "minus.circle", leadingColor: .secondaryLabelColor,
                                          toolTip: "Not chosen on the Q2's Photos tab.")
                case .cantSync, nil:
                    return Self.labelCell(tableView, id: id, "", secondary: true, toolTip: nil)
                }
            default:
                return nil
            }
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            let selected = selectedIDs()
            sortRows()
            tableView.reloadData()
            // Keep the same photos selected after re-sorting.
            let rows = IndexSet(order.indices.filter { selected.contains(photos[order[$0]].id) })
            tableView.selectRowIndexes(rows, byExtendingSelection: false)
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            if !isUpdating { onSelect(selectedIDs()) }
        }

        private func selectedIDs() -> Set<PhotoAsset.ID> {
            guard let tableView else { return [] }
            return Set(tableView.selectedRowIndexes.compactMap {
                order.indices.contains($0) ? photos[order[$0]].id : nil
            })
        }

        /// Double-clicking a photo opens or closes Photo Info. Double-clicks
        /// on the header or empty space report no row and are ignored.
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
            let info = NSMenuItem(title: "Show Info", action: tableView.selectedRowIndexes.isEmpty ? nil : #selector(showInfo),
                                  keyEquivalent: "")
            info.target = self
            menu.addItem(info)
        }

        @objc private func showInfo() { onShowInfo() }

        // MARK: Cells

        /// A symbol-sized image view that keeps its width.
        private static func iconView() -> NSImageView {
            let view = NSImageView()
            view.symbolConfiguration = .init(pointSize: NSFont.systemFontSize, weight: .regular)
            view.setContentHuggingPriority(.required, for: .horizontal)
            return view
        }

        /// Text with an optional icon before it (the Q2 column) or after it
        /// (the favourite heart), reused by identifier.
        private static func labelCell(_ tableView: NSTableView, id: String, _ string: String, secondary: Bool,
                                      leading: String? = nil, leadingColor: NSColor = .labelColor,
                                      trailing: String? = nil, trailingHelp: String? = nil,
                                      toolTip: String?) -> NSView {
            let identifier = NSUserInterfaceItemIdentifier("label." + id)
            let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView ?? {
                let cell = NSTableCellView()
                cell.identifier = identifier
                let before = iconView()
                let field = NSTextField(labelWithString: "")
                field.lineBreakMode = .byTruncatingTail
                field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                let after = iconView()
                after.contentTintColor = .secondaryLabelColor
                let stack = NSStackView(views: [before, field, after])
                stack.spacing = 4
                stack.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(stack)
                cell.imageView = before
                cell.textField = field
                NSLayoutConstraint.activate([
                    stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                    stack.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -2),
                    stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                ])
                return cell
            }()
            let views = (cell.subviews.first as? NSStackView)?.arrangedSubviews ?? []
            if let before = views.first as? NSImageView {
                before.image = leading.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
                before.contentTintColor = leadingColor
                before.isHidden = leading == nil
            }
            if let field = cell.textField {
                field.stringValue = string
                field.textColor = secondary ? .secondaryLabelColor : .labelColor
                field.font = .systemFont(ofSize: NSFont.systemFontSize)
            }
            if let after = views.last as? NSImageView {
                after.image = trailing.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: trailingHelp) }
                after.toolTip = trailingHelp
                after.isHidden = trailing == nil
            }
            cell.toolTip = toolTip
            return cell
        }
    }
}
