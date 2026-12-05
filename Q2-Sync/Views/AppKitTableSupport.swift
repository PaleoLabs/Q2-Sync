//
//  AppKitTableSupport.swift
//  Q2-Sync › Views
//
//  PURPOSE
//  Shared pieces for the library browser's two AppKit tables (the group
//  list and the song table): plain text and icon cells, and the icons
//  for where songs and groups stand with the Q2.
//
//  WHY APPKIT
//  SwiftUI's `Table` hosts a SwiftUI view in every cell. Scrolling long
//  lists built thousands of them, and removing them from the window took
//  seconds (each unhooks observers from a shared list), which hung the
//  app. `NSTableView` with plain AppKit cells reuses a screenful of cells
//  however long the list is.
//

import AppKit

/// An icon for a table cell: symbol, colour and tooltip.
struct TableIcon: Equatable {
    let symbol: String
    let color: NSColor
    let help: String

    /// The image, tinted by the image view that shows it.
    var image: NSImage? {
        NSImage(systemSymbolName: symbol, accessibilityDescription: help)
    }
}

extension TableIcon {

    private static let asOf = " (from Q2 Sync's record of the card when it was last connected)"

    /// A song's On Q2 icon: on the Q2 (green check), next sync (grey
    /// arrow), not chosen (none: the cell shows a dash), or can't be
    /// synced (orange, with the reason).
    static func song(_ track: Track, placement: TrackPlacement?) -> TableIcon? {
        if !track.isCopyable {
            return TableIcon(symbol: track.availability.symbolName, color: .systemOrange,
                             help: "Can't be synced: \(track.unavailableReason.lowercased()). Select it and open Song Info for more.")
        }
        switch placement {
        case .onQ2:
            return TableIcon(symbol: "checkmark.circle.fill", color: .systemGreen,
                             help: "On your Q2, as of Q2 Sync's record of the card.")
        case .nextSync:
            return TableIcon(symbol: "arrow.down.circle", color: .secondaryLabelColor,
                             help: "Chosen for your Q2 but not copied yet. It goes over at the next sync.")
        case .notChosen, .cantSync, nil:
            return nil
        }
    }

    /// A book's or episode's On Q2 icon, as for songs: on the Q2 (green
    /// check), next sync (grey arrow), not chosen (none: the cell shows a
    /// dash), or `cantSync` (orange, with the reason) when it can't sync.
    static func item(_ placement: TrackPlacement?, cantSync: TableIcon?) -> TableIcon? {
        switch placement {
        case .onQ2:
            return TableIcon(symbol: "checkmark.circle.fill", color: .systemGreen,
                             help: "On your Q2, as of Q2 Sync's record of the card.")
        case .nextSync:
            return TableIcon(symbol: "arrow.down.circle", color: .secondaryLabelColor,
                             help: "Chosen for your Q2 but not copied yet. It goes over at the next sync.")
        case .cantSync:
            return cantSync
        case .notChosen, nil:
            return nil
        }
    }

    /// A group's Q2 state: on the Q2 (green check), partly (teal half
    /// circle), coming at the next sync (grey arrow), or none when not
    /// chosen. Each state has its own shape and color; orange is only for
    /// songs that can't be synced.
    static func groupQ2(_ marks: GroupMarks) -> TableIcon? {
        if marks.syncable == 0 && marks.onQ2 == 0 { return nil }
        if marks.onQ2 >= marks.syncable {
            return TableIcon(symbol: "checkmark.circle.fill", color: .systemGreen,
                             help: "On your Q2" + asOf + ".")
        }
        if marks.onQ2 > 0 {
            let next = marks.nextSync > 0 ? "; \(marks.nextSync) more at the next sync" : ""
            return TableIcon(symbol: "circle.lefthalf.filled", color: .systemTeal,
                             help: "\(marks.onQ2) of \(marks.syncable) on your Q2\(next)" + asOf + ".")
        }
        if marks.nextSync > 0 {
            return TableIcon(symbol: "arrow.down.circle.fill", color: .secondaryLabelColor,
                             help: "\(marks.nextSync) chosen for your Q2 but not copied yet. They go over at the next sync.")
        }
        return nil
    }
}

/// Builds and fills reusable table cells.
@MainActor
enum TableCells {

    /// A one-line text cell, reused by identifier.
    static func text(_ tableView: NSTableView, id: String, _ string: String, secondary: Bool = false,
                     monospacedDigits: Bool = false, alignment: NSTextAlignment = .natural,
                     truncation: NSLineBreakMode = .byTruncatingTail, toolTip: String? = nil) -> NSView {
        let identifier = NSUserInterfaceItemIdentifier("text." + id)
        let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView ?? {
            let cell = NSTableCellView()
            cell.identifier = identifier
            let field = NSTextField(labelWithString: "")
            field.translatesAutoresizingMaskIntoConstraints = false
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            cell.addSubview(field)
            cell.textField = field
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }()
        let field = cell.textField!
        field.stringValue = string
        field.textColor = secondary ? .secondaryLabelColor : .labelColor
        let size = NSFont.systemFontSize
        field.font = monospacedDigits ? .monospacedDigitSystemFont(ofSize: size, weight: .regular) : .systemFont(ofSize: size)
        field.alignment = alignment
        field.lineBreakMode = truncation
        cell.toolTip = toolTip
        return cell
    }

    /// A one-line text cell with an optional grey icon after the text (a
    /// photo's favourite heart), reused by identifier.
    static func text(_ tableView: NSTableView, id: String, _ string: String, trailing symbol: String?,
                     trailingHelp: String?, toolTip: String? = nil) -> NSView {
        let identifier = NSUserInterfaceItemIdentifier("textIcon." + id)
        let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView ?? {
            let cell = NSTableCellView()
            cell.identifier = identifier
            let field = NSTextField(labelWithString: "")
            field.lineBreakMode = .byTruncatingTail
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let icon = NSImageView()
            icon.symbolConfiguration = .init(pointSize: NSFont.systemFontSize, weight: .regular)
            icon.contentTintColor = .secondaryLabelColor
            icon.setContentHuggingPriority(.required, for: .horizontal)
            let stack = NSStackView(views: [field, icon])
            stack.spacing = 4
            stack.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(stack)
            cell.textField = field
            cell.imageView = icon
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                stack.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -2),
                stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }()
        cell.textField?.stringValue = string
        cell.imageView?.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: trailingHelp) }
        cell.imageView?.toolTip = trailingHelp
        cell.imageView?.isHidden = symbol == nil
        cell.toolTip = toolTip
        return cell
    }

    /// A section heading row ("My Albums") in a group list: small, bold
    /// and grey, like a source list's headings.
    static func heading(_ tableView: NSTableView, _ title: String) -> NSView {
        let identifier = NSUserInterfaceItemIdentifier("heading")
        let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView ?? {
            let cell = NSTableCellView()
            cell.identifier = identifier
            let field = NSTextField(labelWithString: "")
            field.font = .boldSystemFont(ofSize: NSFont.smallSystemFontSize)
            field.textColor = .secondaryLabelColor
            field.lineBreakMode = .byTruncatingTail
            field.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(field)
            cell.textField = field
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                field.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -3),
            ])
            return cell
        }()
        cell.textField?.stringValue = title
        return cell
    }

    /// A two-line cell (title, and a smaller grey subtitle when there is one).
    ///
    /// - Parameter symbol: With `iconSlot`, an SF Symbol before the text
    ///   for the row's kind (smart playlist, folder, Hidden album). The slot
    ///   keeps its width when `nil`, so titles line up down the list. Lists
    ///   whose rows are all one kind (artists, authors) pass no slot.
    /// - Parameter symbolHelp: The kind in words, shown when hovering over
    ///   the symbol ("Smart Playlist").
    static func twoLine(_ tableView: NSTableView, title: String, subtitle: String?,
                        iconSlot: Bool = false, symbol: String? = nil, symbolHelp: String? = nil) -> NSView {
        let identifier = NSUserInterfaceItemIdentifier(iconSlot ? "twoLine.icon" : "twoLine")
        let cell: NSTableCellView
        if let reused = tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView()
            cell.identifier = identifier
            let titleField = NSTextField(labelWithString: "")
            titleField.lineBreakMode = .byTruncatingTail
            let subtitleField = NSTextField(labelWithString: "")
            subtitleField.lineBreakMode = .byTruncatingTail
            subtitleField.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            subtitleField.textColor = .secondaryLabelColor
            for field in [titleField, subtitleField] {
                field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            }
            let text = NSStackView(views: [titleField, subtitleField])
            text.orientation = .vertical
            text.alignment = .leading
            text.spacing = 1
            var views: [NSView] = [text]
            if iconSlot {
                let icon = NSImageView()
                icon.symbolConfiguration = .init(pointSize: NSFont.systemFontSize, weight: .regular)
                icon.contentTintColor = .secondaryLabelColor
                icon.translatesAutoresizingMaskIntoConstraints = false
                icon.widthAnchor.constraint(equalToConstant: 16).isActive = true
                cell.imageView = icon
                views.insert(icon, at: 0)
            }
            let stack = NSStackView(views: views)
            stack.spacing = 6
            stack.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(stack)
            cell.textField = titleField
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                stack.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }
        cell.textField?.stringValue = title
        let subtitleField = (cell.textField?.superview as? NSStackView)?.arrangedSubviews.last as? NSTextField
        subtitleField?.stringValue = subtitle ?? ""
        subtitleField?.isHidden = subtitle == nil
        cell.imageView?.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: symbolHelp) }
        cell.imageView?.toolTip = symbolHelp
        cell.toolTip = title
        return cell
    }

    /// A cell with up to two icons side by side, each in a fixed 16-point
    /// slot so icons line up down the column. `nil` leaves a slot empty;
    /// `placeholder` shows a grey dash when both are empty.
    /// `placeholderHelp` is the dash's tooltip.
    static func icons(_ tableView: NSTableView, id: String, _ icons: [TableIcon?], placeholder: Bool = false,
                      placeholderHelp: String = "Not chosen for your Q2. Choose it on the Q2's Music tab.") -> NSView {
        let identifier = NSUserInterfaceItemIdentifier("icons." + id)
        let cell: NSTableCellView
        if let reused = tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView()
            cell.identifier = identifier
            let views: [NSView] = icons.indices.map { _ in
                let view = NSImageView()
                view.symbolConfiguration = .init(pointSize: NSFont.systemFontSize, weight: .regular)
                view.translatesAutoresizingMaskIntoConstraints = false
                view.widthAnchor.constraint(equalToConstant: 16).isActive = true
                return view
            }
            let dash = NSTextField(labelWithString: "—")
            dash.textColor = .tertiaryLabelColor
            let stack = NSStackView(views: views + [dash])
            stack.spacing = 4
            stack.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }
        let stack = cell.subviews.first as? NSStackView
        let imageViews = stack?.arrangedSubviews.compactMap { $0 as? NSImageView } ?? []
        var tips: [String] = []
        for (view, icon) in zip(imageViews, icons) {
            view.image = icon?.image
            view.contentTintColor = icon?.color
            view.toolTip = icon?.help
            if let help = icon?.help { tips.append(help) }
        }
        let showDash = placeholder && icons.allSatisfy { $0 == nil }
        stack?.arrangedSubviews.last?.isHidden = !showDash
        imageViews.forEach { $0.isHidden = showDash }
        cell.toolTip = tips.isEmpty ? (showDash ? placeholderHelp : nil) : tips.joined(separator: "\n")
        return cell
    }
}

/// Keeps a browser table's columns within its pane.
@MainActor
enum TableColumnFit {

    /// Shrinks the shown columns to fit if they're wider than the pane, so
    /// the last column shows without scrolling sideways (#102, #110) and
    /// an inset table keeps its rounded rows: wider than its pane, it
    /// draws them square, edge to edge (#164). Never widens them, so the
    /// user's widths otherwise stand.
    static func shrinkToPane(_ tableView: NSTableView) {
        guard let width = tableView.enclosingScrollView?.contentView.bounds.width, width > 0 else { return }
        let shown = tableView.tableColumns.filter { !$0.isHidden }
        let total = shown.reduce(0) { $0 + $1.width + tableView.intercellSpacing.width }
        if total > width { tableView.sizeToFit() }
    }
}
