//
//  FirmwareNeededView.swift
//  Q2-Sync › Views
//
//  PURPOSE
//  The Audiobooks, Podcasts and Photos tabs' message on a firmware that
//  can't use that kind ("Audiobook Sync Needs Q2 Pod"). When the card
//  still has that kind from the other firmware, it also says how much and
//  in which folder, with Show in Finder (#149). Q2 Sync never deletes it:
//  the user does that in Finder, or keeps it for switching back.
//
//  HOW IT FITS
//  Used by `DeviceAudiobooksView`, `DevicePodcastsView` and
//  `DevicePhotosView`. What's left comes from
//  `DeviceMonitor.cardLeftovers`.
//

import AppKit
import SwiftUI

struct FirmwareNeededView: View {

    let title: String
    let systemImage: String
    let message: String
    let kind: FirmwareContentKind
    let connected: ConnectedDevice
    let devices: DeviceMonitor

    private var leftover: LeftoverContent? {
        devices.cardLeftovers.first { $0.kind == kind }
    }

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
            if let leftover {
                Text(LeftoverContentFinder.tabMessage(leftover, current: connected.device.firmware))
            }
        } actions: {
            if let leftover, let root = connected.accessURL {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting(
                        [root.appending(path: leftover.folder, directoryHint: .isDirectory)])
                }
            }
        }
    }
}
