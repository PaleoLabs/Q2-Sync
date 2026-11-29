//
//  ChecklistTableView.swift
//  Q2-Sync › Views
//
//  PURPOSE
//  The Q2 tabs' tick-box lists: each row has a checkbox (ticked = synced
//  to this Q2) and a title, then columns under a header (an album's
//  artist, a book's length, a song count), and a note at the end. Item
//  lists sort by clicking a column header, like the sidebar's browsers;
//  under section headings each section sorts on its
//  own. The sort isn't remembered, as in the browsers.
//
//  HOW IT FITS
//  Each tab maps its own items into `ChecklistRow`s (Music maps its
//  `TrackGroup`s) and decides what a ⌘-click covers. An `NSTableView` with
//  plain reused cells, like the library browser's lists (see
//  `AppKitTableSupport.swift` for why): SwiftUI's `List` hosted a view per
//  row, which made long lists slow to scroll and to switch.
//

import AppKit
import SwiftUI

/// One row of a `ChecklistTableView`.
struct ChecklistRow: Identifiable, Equatable {

    /// A coloured icon, with optional words, after the title ("May be too
    /// long", or a warning triangle alone).
    struct Note: Equatable {
        let icon: TableIcon
        var text: String? = nil
    }

    /// Unique in the list; what the tick state and `onToggle` use.
    let id: String
    let title: String
    /// A smaller grey line under the title. Makes the row taller. Only the
    /// Photos tab's albums use it (their folder), as the Photos browser's
    /// album list does; other lists put such details in a column.
    var subtitle: String? = nil
    /// A grey SF Symbol before the title (a Photos album's kind).
    var symbol: String? = nil
    /// The symbol in words, shown when hovering over it.
    var symbolHelp: String? = nil
    /// The texts of the right-hand columns, in `ChecklistColumn` order.
    var columns: [String] = []
    /// Numbers to sort by, by column ID, where the text doesn't sort
    /// right ("1,234", "2.1 GB", a date). Other columns sort by their text.
    var sortValues: [String: Double] = [:]
    /// Column IDs whose text stands in for nothing (a book's "Unknown
    /// Author"): shown grey, and sorted after every other row whichever
    /// way the column sorts, like the Authors list.
    var placeholderColumns: Set<String> = []
    var note: Note? = nil
    /// `false` greys the row out and its checkbox can't be clicked.
    var isEnabled = true
    /// Shown when hovering over the row; the title if `nil`.
    var toolTip: String? = nil
}

/// A right-hand column: grey, right-aligned figures, or plain text (an
/// author) with `isText`.
struct ChecklistColumn: Equatable {
    let id: String
    /// The header's title.
    var title: String
    var width: CGFloat = 56
    var minWidth: CGFloat = 40
    var maxWidth: CGFloat = 80
    /// Left-aligned text in the normal colour, not grey figures.
    var isText = false

    /// A count column, e.g. "Songs" or "Books".
    static func count(_ title: String) -> ChecklistColumn {
        ChecklistColumn(id: "count", title: title, width: 64, minWidth: 48, maxWidth: 90)
    }

    /// A text column (an author or a folder).
    static func text(_ id: String, _ title: String) -> ChecklistColumn {
        ChecklistColumn(id: id, title: title, width: 160, minWidth: 80, maxWidth: 400, isText: true)
    }
}

/// A list of rows with a checkbox each.
struct ChecklistTableView: NSViewRepresentable {

    /// The rows to show (already filtered), in the order shown until a
    /// header is clicked.
    let rows: [ChecklistRow]
    /// The title column's header, e.g. "Album".
    let title: String
    /// The IDs of ticked rows.
    let ticked: Set<String>
    /// Section headings ("My Albums"), by the ID of the row each comes
    /// before.
    var headings: [String: String] = [:]
    /// The right-hand columns, set when the table is made.
    var columns: [ChecklistColumn] = [.count("Songs")]
    /// `true` lets a header click sort the list (every list but one);
    /// `false` keeps the given order (Photos albums in Photos' order, under
    /// their headings, like the Photos browser's album list).
    var isSortable = false
    /// `false` greys out the whole list (everything is copied anyway).
    var isEnabled = true
    /// Called when a checkbox is clicked: the row's ID, its new state, and
    /// whether ⌘ was held. The tab decides which rows a ⌘-click covers
    /// (every row shown, or the row's group).
    let onToggle: (_ id: String, _ isOn: Bool, _ isForAll: Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let tableView = NSTableView()
        tableView.style = .inset
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.selectionHighlightStyle = .none // The checkboxes are the choice.
        tableView.allowsColumnReordering = false
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle

        let name = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(Coordinator.nameColumn))
        name.title = title
        name.minWidth = 120
        tableView.addTableColumn(name)
        for spec in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(spec.id))
            column.title = spec.title
            column.width = spec.width
            column.minWidth = spec.minWidth
            column.maxWidth = spec.maxWidth
            if !spec.isText { column.headerCell.alignment = .right }
            tableView.addTableColumn(column)
        }
        // At the end, hidden until a row has a note.
        let note = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(Coordinator.noteColumn))
        note.isHidden = true
        tableView.addTableColumn(note)
        if isSortable {
            for column in tableView.tableColumns {
                column.sortDescriptorPrototype = NSSortDescriptor(key: column.identifier.rawValue, ascending: true)
            }
        }

        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator
        context.coordinator.tableView = tableView
        context.coordinator.columns = columns

        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.onToggle = onToggle
        context.coordinator.update(rows: rows, headings: headings, ticked: ticked, isEnabled: isEnabled)
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {

        static let nameColumn = "name"
        static let noteColumn = "note"

        /// A table row: a checklist row, or a heading above rows.
        private enum Entry: Equatable {
            case row(ChecklistRow)
            case heading(String)

            var id: String {
                switch self {
                case .row(let row): row.id
                case .heading(let title): "heading:" + title
                }
            }

            var row: ChecklistRow? {
                if case .row(let row) = self { row } else { nil }
            }
        }

        weak var tableView: NSTableView?
        var columns: [ChecklistColumn] = []
        var onToggle: (String, Bool, Bool) -> Void = { _, _, _ in }
        /// The rows and headings as given, before sorting.
        private var rows: [ChecklistRow] = []
        private var headings: [String: String] = [:]
        /// What the table shows, in order: headings and sorted rows.
        private var entries: [Entry] = []
        private var entryIDs: [String] = []
        private var ticked: Set<String> = []
        private var isEnabled = true
        /// Whether any row has a symbol: then every row keeps a slot for
        /// one, so titles line up.
        private var hasSymbols = false

        /// A different list (another section, or the filter) reloads and
        /// scrolls to the top; changed ticks or rows only redraw in place.
        func update(rows: [ChecklistRow], headings: [String: String], ticked newTicked: Set<String>,
                    isEnabled newEnabled: Bool) {
            guard let tableView else { return }
            self.rows = rows
            self.headings = headings
            let newEntries = sortedEntries()
            let newIDs = newEntries.map(\.id)
            let changed = newTicked != ticked || newEntries != entries || newEnabled != isEnabled
            entries = newEntries
            ticked = newTicked
            isEnabled = newEnabled
            hasSymbols = rows.contains { $0.symbol != nil }
            showNoteColumn(for: rows)
            if newIDs != entryIDs {
                entryIDs = newIDs
                tableView.reloadData()
                if !entries.isEmpty { tableView.scrollRowToVisible(0) }
            } else if changed {
                redrawRows()
            }
        }

        // MARK: Sorting

        /// The rows under their headings, each heading's rows sorted by the
        /// table's sort (or as given, before a header is clicked).
        private func sortedEntries() -> [Entry] {
            var sections: [(heading: String?, rows: [ChecklistRow])] = []
            for row in rows {
                if let heading = headings[row.id] {
                    sections.append((heading, [row]))
                } else if sections.isEmpty {
                    sections.append((nil, [row]))
                } else {
                    sections[sections.count - 1].rows.append(row)
                }
            }
            return sections.flatMap { section -> [Entry] in
                (section.heading.map { [Entry.heading($0)] } ?? []) + sorted(section.rows).map(Entry.row)
            }
        }

        /// The rows in the table's sort order; ties keep the given order.
        private func sorted(_ rows: [ChecklistRow]) -> [ChecklistRow] {
            guard let descriptor = tableView?.sortDescriptors.first, let key = descriptor.key else { return rows }
            let ascending = descriptor.ascending
            return rows.enumerated().sorted { a, b in
                let aLast = a.element.placeholderColumns.contains(key),
                    bLast = b.element.placeholderColumns.contains(key)
                if aLast != bLast { return bLast }
                let result = aLast ? .orderedSame : compare(a.element, b.element, by: key)
                if result == .orderedSame { return a.offset < b.offset }
                return (result == .orderedAscending) == ascending
            }.map(\.element)
        }

        /// Compares by the column's number if both rows have one, else by
        /// its text as the browsers do (`SortKey`: a leading "The" ignored,
        /// "Track 2" before "Track 10").
        private func compare(_ a: ChecklistRow, _ b: ChecklistRow, by key: String) -> ComparisonResult {
            if let x = a.sortValues[key], let y = b.sortValues[key] { return valueOrder(x, y) }
            return SortKey.order(text(of: a, in: key), text(of: b, in: key))
        }

        private func text(of row: ChecklistRow, in key: String) -> String {
            switch key {
            case Self.nameColumn: return row.title
            case Self.noteColumn: return row.note?.text ?? ""
            default:
                guard let index = columns.firstIndex(where: { $0.id == key }),
                      row.columns.indices.contains(index) else { return "" }
                return row.columns[index]
            }
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            entries = sortedEntries()
            entryIDs = entries.map(\.id)
            tableView.reloadData()
        }

        // MARK: Columns

        /// Shows the note column only when a row has a note, wide enough
        /// for words if any note has them (then titled "Note").
        private func showNoteColumn(for rows: [ChecklistRow]) {
            guard let column = tableView?.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(Self.noteColumn))
            else { return }
            let notes = rows.compactMap(\.note)
            let width: CGFloat = notes.contains { $0.text != nil } ? 150 : 22
            column.isHidden = notes.isEmpty
            column.title = width > 22 ? "Note" : ""
            if column.width != width {
                column.minWidth = 20
                column.maxWidth = 240
                column.width = width
            }
        }

        /// Redraws every row where it is, without scrolling.
        private func redrawRows() {
            guard let tableView else { return }
            tableView.reloadData(forRowIndexes: IndexSet(integersIn: 0..<entries.count),
                                 columnIndexes: IndexSet(integersIn: 0..<tableView.numberOfColumns))
        }

        func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            guard entries.indices.contains(row) else { return 24 }
            guard let item = entries[row].row else { return 26 }
            return item.subtitle != nil ? 36 : 24
        }

        func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
            entries.indices.contains(row) && entries[row].row == nil
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard entries.indices.contains(row) else { return nil }
            // A heading spans the row (AppKit asks with no column).
            if case .heading(let title) = entries[row] { return TableCells.heading(tableView, title) }
            guard let id = tableColumn?.identifier.rawValue, let item = entries[row].row else { return nil }
            let isOn = isEnabled && item.isEnabled
            let cell: NSView
            switch id {
            case Self.nameColumn:
                return checkboxCell(tableView, item: item, row: row, isOn: isOn)
            case Self.noteColumn:
                cell = noteCell(tableView, item.note)
            default:
                guard let index = columns.firstIndex(where: { $0.id == id }) else { return nil }
                let text = item.columns.indices.contains(index) ? item.columns[index] : ""
                let isText = columns[index].isText
                cell = TableCells.text(tableView, id: id, text,
                                       secondary: !isText || item.placeholderColumns.contains(id),
                                       monospacedDigits: !isText, alignment: isText ? .natural : .right,
                                       toolTip: isText ? text : item.toolTip)
            }
            cell.alphaValue = isOn ? 1 : 0.5
            return cell
        }

        // MARK: Cells

        /// The views of a checkbox cell, found again when it's reused.
        private final class CheckboxCell: NSTableCellView {
            let box = NSButton(checkboxWithTitle: "", target: nil, action: nil)
            /// The title beside the symbol, when the list has symbols (the
            /// checkbox's own title can't have an icon before it).
            let label = NSTextField(labelWithString: "")
            let icon = NSImageView()
            let subtitle = NSTextField(labelWithString: "")
            let subtitleRow = NSView()
        }

        /// A checkbox titled with the row's name, and its subtitle below.
        /// With symbols, the box is untitled and followed by the symbol and
        /// a label that clicks the box.
        private func checkboxCell(_ tableView: NSTableView, item: ChecklistRow, row: Int, isOn: Bool) -> NSView {
            let identifier = NSUserInterfaceItemIdentifier(hasSymbols ? "checkboxSymbol" : "checkbox")
            let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? CheckboxCell
                ?? makeCheckboxCell(identifier, withSymbol: hasSymbols)
            let title = item.toolTip ?? item.title
            if hasSymbols {
                cell.label.stringValue = item.title
                cell.label.textColor = isOn ? .labelColor : .disabledControlTextColor
                cell.label.toolTip = title
                cell.icon.image = item.symbol.flatMap {
                    NSImage(systemSymbolName: $0, accessibilityDescription: item.symbolHelp)
                }
                cell.icon.toolTip = item.symbolHelp
                cell.icon.alphaValue = isOn ? 1 : 0.5
            } else {
                cell.box.title = item.title
            }
            cell.box.state = ticked.contains(item.id) ? .on : .off
            cell.box.isEnabled = isOn
            cell.box.tag = row
            cell.box.toolTip = title
            // VoiceOver names the box after its row, also when the title
            // is a separate label beside a symbol (#109).
            cell.box.setAccessibilityLabel(item.title)
            cell.box.setAccessibilityHelp(item.toolTip)
            cell.subtitle.stringValue = item.subtitle ?? ""
            cell.subtitle.alphaValue = isOn ? 1 : 0.5
            cell.subtitleRow.isHidden = item.subtitle == nil
            return cell
        }

        private func makeCheckboxCell(_ identifier: NSUserInterfaceItemIdentifier, withSymbol: Bool) -> CheckboxCell {
            let cell = CheckboxCell()
            cell.identifier = identifier
            let box = cell.box
            box.target = self
            box.action = #selector(toggled(_:))
            box.lineBreakMode = .byTruncatingTail
            box.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let subtitle = cell.subtitle
            subtitle.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            subtitle.textColor = .secondaryLabelColor
            subtitle.lineBreakMode = .byTruncatingTail
            subtitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            subtitle.translatesAutoresizingMaskIntoConstraints = false

            let firstLine: NSView
            var subtitleIndent: CGFloat = 20 // Lines up with the checkbox's title.
            if withSymbol {
                let icon = cell.icon
                icon.symbolConfiguration = .init(pointSize: NSFont.systemFontSize, weight: .regular)
                icon.contentTintColor = .secondaryLabelColor
                icon.translatesAutoresizingMaskIntoConstraints = false
                icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
                let label = cell.label
                // The box carries the title for VoiceOver; the label would
                // say it twice.
                label.setAccessibilityElement(false)
                label.lineBreakMode = .byTruncatingTail
                label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                // Clicking the name ticks the box, as a checkbox's own
                // title does.
                label.addGestureRecognizer(NSClickGestureRecognizer(target: box,
                                                                    action: #selector(NSButton.performClick(_:))))
                let line = NSStackView(views: [box, icon, label])
                line.spacing = 4
                firstLine = line
                subtitleIndent = 20 + 18 + 4 + 4
            } else {
                firstLine = box
            }

            let subtitleRow = cell.subtitleRow
            subtitleRow.addSubview(subtitle)
            NSLayoutConstraint.activate([
                subtitle.leadingAnchor.constraint(equalTo: subtitleRow.leadingAnchor, constant: subtitleIndent),
                subtitle.trailingAnchor.constraint(equalTo: subtitleRow.trailingAnchor),
                subtitle.topAnchor.constraint(equalTo: subtitleRow.topAnchor),
                subtitle.bottomAnchor.constraint(equalTo: subtitleRow.bottomAnchor),
            ])
            let stack = NSStackView(views: [firstLine, subtitleRow])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 0
            stack.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                stack.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -2),
                stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }

        /// A note's coloured icon and words.
        private func noteCell(_ tableView: NSTableView, _ note: ChecklistRow.Note?) -> NSView {
            let identifier = NSUserInterfaceItemIdentifier("note")
            let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView ?? {
                let cell = NSTableCellView()
                cell.identifier = identifier
                let icon = NSImageView()
                icon.symbolConfiguration = .init(pointSize: NSFont.systemFontSize, weight: .regular)
                icon.setContentHuggingPriority(.required, for: .horizontal)
                let field = NSTextField(labelWithString: "")
                field.font = .preferredFont(forTextStyle: .callout)
                field.lineBreakMode = .byTruncatingTail
                field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                let stack = NSStackView(views: [icon, field])
                stack.spacing = 4
                stack.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(stack)
                cell.imageView = icon
                cell.textField = field
                NSLayoutConstraint.activate([
                    stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                    stack.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -2),
                    stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                ])
                return cell
            }()
            cell.imageView?.image = note?.icon.image
            cell.imageView?.contentTintColor = note?.icon.color
            cell.textField?.stringValue = note?.text ?? ""
            cell.textField?.textColor = note?.icon.color
            cell.textField?.isHidden = note?.text == nil
            cell.toolTip = note?.icon.help
            return cell
        }

        @objc private func toggled(_ sender: NSButton) {
            guard entries.indices.contains(sender.tag), let item = entries[sender.tag].row else { return }
            let isOn = sender.state == .on
            // ⌘-click: the tab ticks a set of rows, as in Finder's iPod
            // sync; `update` then redraws them.
            let isForAll = NSApp.currentEvent?.modifierFlags.contains(.command) == true
            // Keep our copy in step so a redraw before SwiftUI's update
            // doesn't flip the box back.
            if isOn { ticked.insert(item.id) } else { ticked.remove(item.id) }
            onToggle(item.id, isOn, isForAll)
        }
    }
}
