//
//  CapacityBarView.swift
//  Q2-Sync › Views
//
//  PURPOSE
//  The Finder-style capacity bar at the bottom of the Music tab: one bar
//  split into coloured parts (files not from Q2 Sync, your synced music,
//  audiobooks, podcast episodes and photos, what's no longer selected, what the
//  sync would add, what it would free by making files smaller, free space),
//  a legend with sizes (hover an item for what it means), and a warning
//  when the selection won't fit. When the card can't be read it shows only
//  used and free space, with a short note to grant access (their tooltips
//  say more). The same while Q2 Sync's record of the card is still read
//  ("Calculating…") or if it couldn't be read (a note), #175.
//
//  HOW IT FITS
//  `DeviceMusicView` builds a `CapacityEstimate` (Core) from the card's
//  manifest, free space and the current selection, and passes it here.
//  This view only draws it.
//

import SwiftUI

/// Draws a `CapacityEstimate` as a segmented bar with a legend.
struct CapacityBarView: View {

    let estimate: CapacityEstimate

    /// One coloured part of the bar.
    private struct Segment: Identifiable {
        let id: String
        let label: String
        let bytes: Int64
        let color: Color
        /// Shown when hovering over the legend item, if set.
        var help: String? = nil
    }

    /// The parts, in Finder's left-to-right order. Empty parts are dropped.
    private var segments: [Segment] {
        // Q2 Sync's record isn't read yet, or is damaged (#175): only used
        // and free space are known.
        if estimate.isCardReadable && estimate.record != .known {
            let help = estimate.record == .reading
                ? "Q2 Sync is still reading its record of this card. What a sync would add shows once it's read."
                : Self.recordUnreadableHelp
            return [
                Segment(id: "used", label: "Used", bytes: estimate.otherBytes, color: .gray, help: help),
                Segment(id: "free", label: "Free", bytes: estimate.freeBytes, color: .secondary.opacity(0.15), help: help),
            ].filter { $0.bytes > 0 }
        }
        guard estimate.isCardReadable else {
            let unreadable = "Q2 Sync can't read this card, so it can't show what's on it or what a sync would add. Grant access in the General tab."
            return [
                Segment(id: "used", label: "Used", bytes: estimate.otherBytes, color: .gray, help: unreadable),
                Segment(id: "free", label: "Free", bytes: estimate.freeBytes, color: .secondary.opacity(0.15), help: unreadable),
            ].filter { $0.bytes > 0 }
        }
        var otherHelp = "Everything else on the card: the Q2's own data (library, Cover Flow images, settings), playlists and album covers, and any music copied there another way."
        if estimate.mayIncludeOwnMusic {
            otherHelp += " Songs copied another way that match your library are kept at the next sync, not copied again, so less may be added; the sync preview checks exactly."
        }
        return [
            Segment(id: "music", label: "Music", bytes: estimate.selectedMusicBytes, color: .blue,
                    help: "The music you've selected, on the card or still to be copied."),
            Segment(id: "audiobooks", label: "Audiobooks", bytes: estimate.audiobookBytes, color: .purple,
                    help: "Audiobooks Q2 Sync copied to the card."),
            Segment(id: "podcasts", label: "Podcasts", bytes: estimate.podcastBytes, color: .teal,
                    help: "Podcast episodes Q2 Sync copied to the card."),
            Segment(id: "photos", label: "Photos", bytes: estimate.photoBytes, color: .orange,
                    help: "Photos Q2 Sync copied to the card."),
            Segment(id: "deselected", label: "Not selected", bytes: estimate.deselectedMusicBytes, color: .blue.opacity(0.4),
                    help: "Songs on the card you've since deselected. The sync preview lets you remove them."),
            Segment(id: "add", label: "To add", bytes: estimate.toAddBytes, color: .green,
                    help: "Selected music the next sync will copy to the card."),
            // Space a sync frees by making files smaller (#126), next to
            // what it adds.
            Segment(id: "free-up", label: "To free", bytes: estimate.toFreeBytes, color: .orange.opacity(0.35),
                    help: "Space the next sync frees: photos copied at full size by an earlier version are redone at screen size."),
            // "Other", as in Finder: everything that isn't a song in Q2
            // Sync's record. Not all of it is from elsewhere (playlists,
            // covers and Q2 Sync's own record count here too).
            Segment(id: "other", label: "Other", bytes: estimate.otherBytes, color: .yellow, help: otherHelp),
            // Without To free, which has its own part, so the parts add
            // up to the card, as Not selected does.
            Segment(id: "free", label: "Free", bytes: max(0, estimate.freeAfterBytes - estimate.toFreeBytes),
                    color: .secondary.opacity(0.15),
                    help: estimate.toFreeBytes > 0
                        ? "Space left on the card after the next sync, besides what it frees (To free)."
                        : "Space left on the card after the next sync."),
        ].filter { $0.bytes > 0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            bar
            legend
            status
        }
        .accessibilityElement(children: .combine)
    }

    /// The bar itself. `GeometryReader` gives us the available width so
    /// each part can be sized in proportion to its bytes.
    private var bar: some View {
        GeometryReader { geometry in
            let parts = segments
            let widths = CapacityBarLayout.widths(of: parts.map(\.bytes), in: geometry.size.width, spacing: 1)
                .map { CGFloat($0) }
            HStack(spacing: 1) {
                ForEach(Array(parts.enumerated()), id: \.element.id) { index, segment in
                    Rectangle()
                        .fill(segment.color)
                        .frame(width: widths[index])
                }
            }
            .frame(width: geometry.size.width, alignment: .leading)
        }
        .frame(height: 18)
        // Clipped here, at the bar's own size: clipping only the parts let
        // them run past the border when they added up to more than it.
        .clipShape(.rect(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.separator))
        // Lets a button beside this view line up with the bar, not with
        // the middle of the bar, legend and notes together.
        .alignmentGuide(.capacityBarCenter) { $0[VerticalAlignment.center] }
    }

    /// Coloured dots with labels and sizes, e.g. "● Music 266.6 MB".
    /// While the record is read, "Calculating…" ends the row, in the
    /// legend's own line so nothing moves when it goes (#175).
    private var legend: some View {
        HStack(spacing: 14) {
            ForEach(segments) { segment in
                HStack(spacing: 4) {
                    Circle().fill(segment.color).frame(width: 8, height: 8)
                    Text(segment.label).foregroundStyle(.primary)
                    Text(Self.format(segment.bytes)).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
                .modifier(OptionalHelp(text: segment.help))
            }
            if estimate.isCardReadable && estimate.record == .reading {
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini)
                    Text("Calculating…").foregroundStyle(.secondary)
                }
            }
        }
        .font(.caption)
    }

    /// Why the bar shows only used and free space when the record is damaged.
    private static let recordUnreadableHelp =
        "Q2 Sync couldn't read its record of what it put on this card, so it can't show what's on it or what a sync would add."


    /// Things to act on: the card can't be read, or the selection doesn't
    /// fit. Explanations of what each part means are tooltips on the
    /// legend, so they don't add a row.
    @ViewBuilder
    private var status: some View {
        // Stays visible (it's something to fix); the longer why is the
        // Used / Free tooltip.
        if !estimate.isCardReadable {
            Label("Q2 Sync can't read this card. Grant access in the General tab.",
                  systemImage: "lock")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if estimate.record == .unreadable {
            Label("Q2 Sync couldn't read its record of this card.", systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .help(Self.recordUnreadableHelp)
        }
        switch estimate.fit {
        case .fits:
            EmptyView()
        case .fitsIfRemovingDeselected:
            Label("This only fits if you remove the songs you deselected (you can choose that in the sync preview).",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
        case .doesNotFit(let shortBy):
            Label("Your selection doesn't fit on the card. Deselect about \(Self.format(shortBy)) of music.",
                  systemImage: "xmark.octagon.fill")
                .font(.caption)
                .foregroundStyle(.red)
        }
    }

    private static func format(_ bytes: Int64) -> String {
        bytes.formatted(ByteCountFormatStyle(style: .file))
    }
}

#Preview {
    CapacityBarView(estimate: CapacityEstimate(
        totalBytes: 256_000_000_000, freeBytes: 230_000_000_000,
        selectedMusicBytes: 20_000_000_000, deselectedMusicBytes: 2_000_000_000,
        otherBytes: 4_000_000_000, toAddBytes: 8_000_000_000, fit: .fits))
        .padding()
        .frame(width: 600)
}

/// A tooltip only when there's text (an empty `.help("")` can still show
/// an empty tooltip).
private struct OptionalHelp: ViewModifier {
    let text: String?

    func body(content: Content) -> some View {
        if let text { content.help(text) } else { content }
    }
}

extension VerticalAlignment {

    /// The middle of `CapacityBarView`'s bar (not its legend or notes).
    private enum CapacityBarCenter: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat {
            context[VerticalAlignment.center]
        }
    }

    /// Lines things up with the middle of the capacity bar, as Finder's
    /// Sync button is (use in an `HStack` beside a `CapacityBarView`).
    static let capacityBarCenter = VerticalAlignment(CapacityBarCenter.self)
}
