//
//  FirmwareInstallSheet.swift
//  Q2-Sync › Views
//
//  PURPOSE
//  The "Install Firmware" sheet, in three steps:
//    1. Choose Q2 Pod (the latest GitHub release) or Shanling stock (the
//       copy saved on the Mac, or a file you downloaded from Shanling).
//    2. Progress: downloading, checking, copying to the card.
//    3. What to do on the Q2: eject, TF card update, wait for the restart.
//  Before Q2 Pod with no stock copy saved, a "stock first" step offers to
//  get Shanling's file so there's a way back (it can be skipped, and
//  turned off for this Q2 with "Don't ask again").
//  "Choose File…" (or dropping the zip / update.tar onto the sheet) always
//  works, with a link to the download page.
//
//  HOW IT FITS
//  Presented by `RootView` when `FirmwareInstaller.isPresentingSheet`.
//  Opened from the General tab and the Device menu.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Installs firmware onto the Q2's card.
struct FirmwareInstallSheet: View {

    let installer: FirmwareInstaller
    let devices: DeviceMonitor

    /// The stock-first step's "Don't ask again for this Q2" (applies on Skip).
    @State private var dontAskAgain = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "cpu")
                    .font(.system(size: 32))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Install Firmware").font(.title2.bold())
                    if let connected = devices.connected {
                        Text("“\(connected.device.name)” runs \(connected.device.firmware.displayName) now.")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            switch installer.step {
            case .choosing: choosing
            case .stockFirst: stockFirst
            case .working(let title, let fraction): working(title, fraction: fraction)
            case .placed(let image): placed(image)
            case .failed(let message): failed(message)
            }
        }
        .padding(24)
        .frame(width: 520)
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, !installer.isBusy, devices.connected != nil else { return false }
            if case .stockFirst = installer.step {
                installer.saveStock(file: url)
            } else {
                installer.install(file: url)
            }
            return true
        }
        .interactiveDismissDisabled(installer.isBusy)
    }

    // MARK: Step 1

    @ViewBuilder
    private var choosing: some View {
        Picker("Firmware", selection: Binding(get: { installer.target }, set: { installer.target = $0 })) {
            ForEach(FirmwareKind.allCases) { Text($0.displayName).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()

        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                offerSummary
                Text(description(of: installer.target))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }

        Label(installer.target == .q2Pod
              ? "Q2 Sync downloads the firmware, checks it's genuine Q2 firmware, and copies it to the card as update.tar. Your Q2 then installs it when you choose TF card update. Your music isn't touched."
              : "Q2 Sync checks it's genuine Q2 stock firmware and copies it to the card as update.tar. Your Q2 then installs it when you choose TF card update. Your music isn't touched.",
              systemImage: "info.circle")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

        HStack {
            Button("Choose File…") { chooseFile() }
                .help("Use a firmware zip or update.tar you downloaded yourself")
            Spacer()
            Button("Cancel") { installer.close() }
                .keyboardShortcut(.cancelAction)
            Button(installer.target == .q2Pod ? "Download and Copy to Card" : "Copy to Card") {
                installer.installSelected()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!canInstall)
        }
    }

    /// The version line for the selected firmware.
    @ViewBuilder
    private var offerSummary: some View {
        if installer.target == .stock {
            stockSummary
        } else {
            switch installer.q2PodOffer {
            case .ready(let offer):
                HStack {
                    Text(offer.displayName).font(.headline)
                    Spacer()
                    Link("Release Notes", destination: offer.infoPage)
                }
            case .unavailable(let message):
                VStack(alignment: .leading, spacing: 6) {
                    Label("Couldn't find the download. \(message)", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    manualHelp
                }
            case .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Looking up the latest version…").foregroundStyle(.secondary)
                }
            }
        }
    }

    /// The saved stock copy, or how to get one.
    @ViewBuilder
    private var stockSummary: some View {
        if let saved = installer.savedStock {
            HStack {
                Text(saved.image.displayName).font(.headline)
                Text("saved on your Mac \(saved.savedAt.formatted(date: .abbreviated, time: .omitted))")
                    .foregroundStyle(.secondary)
                Spacer()
                Link("Shanling's Page", destination: FirmwareSources.stockDownloadPage)
            }
            Text("For a newer version, download it from Shanling's page and click Choose File….")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("No stock firmware saved on your Mac yet.").font(.headline)
                manualHelp
            }
        }
    }

    private func description(of kind: FirmwareKind) -> String {
        switch kind {
        case .q2Pod:
            return "DiamondBond's custom firmware: an iPod-style interface, Cover Flow, Rockbox and more. From GitHub; the download must match GitHub's checksum."
        case .stock:
            return "Shanling's own firmware. Use it to go back to stock. Q2 Sync keeps a copy of the latest stock firmware you've used on your Mac, so you can always go back."
        }
    }

    private var canInstall: Bool {
        switch installer.target {
        case .q2Pod: guard case .ready = installer.q2PodOffer else { return false }
        case .stock: guard installer.savedStock != nil else { return false }
        }
        return devices.connected?.accessURL != nil
    }

    // MARK: Stock first

    @ViewBuilder
    private var stockFirst: some View {
        if let saved = installer.savedStock {
            Label("\(saved.image.displayName) is saved on your Mac. You can go back to stock any time from Install Firmware….",
                  systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { installer.close() }
                    .keyboardShortcut(.cancelAction)
                Button("Continue to Q2 Pod") { installer.continueAfterStockFirst() }
                    .keyboardShortcut(.defaultAction)
            }
        } else {
            Text("First, Save Shanling's Firmware").font(.headline)
            Text("To go back to Shanling's firmware later, you need its file. Q2 Sync can't copy it off the Q2, and Shanling's page may change or remove it. Download it now and choose it here: Q2 Sync checks it and keeps a copy on your Mac. Nothing goes on the card yet.")
                .fixedSize(horizontal: false, vertical: true)
            if installer.isSavingStock {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Checking and saving…").foregroundStyle(.secondary)
                }
            } else if let error = installer.stockSaveError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Link("Open Shanling's Download Page", destination: FirmwareSources.stockDownloadPage)
            Label("If you skip this, you may not be able to go back to Shanling's firmware.",
                  systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Toggle("Don't ask again for this Q2", isOn: $dontAskAgain)
                .help("Skip this step for this Q2 from now on. You can turn it back on in the Q2 page's General tab.")
            HStack {
                Button("Skip") { installer.continueAfterStockFirst(dontAskAgain: dontAskAgain) }
                    .help("Install Q2 Pod without saving Shanling's firmware first")
                    .disabled(installer.isSavingStock)
                Spacer()
                Button("Cancel") { installer.close() }
                    .keyboardShortcut(.cancelAction)
                Button("Choose Stock File…") { chooseStockFile() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(installer.isSavingStock)
            }
        }
    }

    // MARK: Step 2

    @ViewBuilder
    private func working(_ title: String, fraction: Double?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
            if let fraction {
                ProgressView(value: fraction)
            } else {
                ProgressView().progressViewStyle(.linear)
            }
            Text("Keep the card connected.").font(.callout).foregroundStyle(.secondary)
        }
        HStack {
            Spacer()
            Button("Cancel") { installer.cancel() }
                .keyboardShortcut(.cancelAction)
        }
    }

    // MARK: Step 3

    @ViewBuilder
    private func placed(_ image: FirmwareImageInfo) -> some View {
        let connection = devices.connected?.connection ?? .unknown
        let menu = devices.connected?.device.profile.tfCardUpdateMenuPath
            ?? DeviceProfile.q2Pod.tfCardUpdateMenuPath

        Label("\(image.displayName) is on the card, ready to install.", systemImage: "checkmark.circle.fill")
            .foregroundStyle(.green)
            .font(.headline)

        NumberedSteps(steps: [
            connection.ejectStep,
            "Make sure the Q2 is well charged (the update checks the battery first).",
            "On the Q2, choose \(menu), and confirm.",
            "Leave the card in and don't turn the Q2 off until it restarts by itself.",
            "Next time you connect the Q2, Q2 Sync will ask whether the update finished, and switch its settings to \(image.kind.displayName).",
        ])

        Link("If the Q2 won't start up afterwards…", destination: FirmwareSources.recoveryHelpPage)
            .font(.callout)

        HStack {
            Spacer()
            Button("Done") { installer.close() }
            Button("Eject Now") {
                installer.close()
                Task { await devices.eject() }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(devices.connected == nil || devices.isEjecting)
        }
    }

    // MARK: Failure

    @ViewBuilder
    private func failed(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
        Text("Nothing was put on the card.").font(.callout).foregroundStyle(.secondary)
        manualHelp
        HStack {
            Button("Choose File…") { chooseFile() }
            Spacer()
            Button("Close") { installer.close() }
                .keyboardShortcut(.cancelAction)
            Button("Try Again") { installer.startOver() }
                .keyboardShortcut(.defaultAction)
        }
    }

    /// How to fetch the file yourself.
    private var manualHelp: some View {
        let page = installer.target == .q2Pod ? FirmwareSources.q2PodReleasesPage : FirmwareSources.stockDownloadPage
        return VStack(alignment: .leading, spacing: 4) {
            Text(installer.target == .q2Pod
                 ? "You can download it yourself, then click Choose File… or drop the zip or update.tar here. Q2 Sync checks it the same way."
                 : "Download the firmware zip from Shanling's page, then click Choose File… or drop the zip or update.tar here. Q2 Sync checks it's genuine Q2 stock firmware.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Link(installer.target == .q2Pod ? "Open Q2 Pod's Releases on GitHub" : "Open Shanling's Download Page",
                 destination: page)
                .font(.callout)
        }
    }

    /// Lets the user pick a firmware zip or update.tar.
    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.message = "Choose \(installer.target.displayName) firmware: the zip you downloaded, or update.tar."
        panel.prompt = "Use This File"
        panel.allowedContentTypes = [.zip, UTType(filenameExtension: "tar") ?? .data]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        installer.install(file: url)
    }

    /// Lets the user pick Shanling's zip or update.tar to save on the Mac.
    private func chooseStockFile() {
        guard let url = Self.pickStockFile() else { return }
        installer.saveStock(file: url)
    }

    /// The Open panel for Shanling's zip or update.tar (also used at setup).
    static func pickStockFile() -> URL? {
        let panel = NSOpenPanel()
        panel.message = "Choose Shanling's stock firmware: the zip you downloaded, or update.tar."
        panel.prompt = "Save This Firmware"
        panel.allowedContentTypes = [.zip, UTType(filenameExtension: "tar") ?? .data]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }
}

/// "Did the firmware update finish?", asked the next time the card
/// connects after firmware was put on it.
struct FirmwareFinishedSheet: View {

    let installer: FirmwareInstaller
    let devices: DeviceMonitor

    /// Whether to remove the leftover update.tar.
    @State private var removeFile = true

    var body: some View {
        if let connected = devices.connected, let pending = connected.device.pendingFirmwareInstall {
            let image = pending.image
            let fileSize = installer.firmwareFileOnCard()
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: "cpu").font(.system(size: 32)).foregroundStyle(.tint)
                    Text("Did the Firmware Update Finish?").font(.title2.bold())
                }
                Text("Q2 Sync put \(image.displayName) on “\(connected.device.name)” on \(pending.placedAt.formatted(date: .abbreviated, time: .shortened)). If you ran TF card update and the Q2 restarted, it now runs \(image.displayName).")
                    .fixedSize(horizontal: false, vertical: true)
                Text("Not sure? \(image.kind.profile.versionLocationHint)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let fileSize {
                    Toggle("Remove update.tar from the card (\(Int64(fileSize).formatted(.byteCount(style: .file))))",
                           isOn: $removeFile)
                }
                HStack {
                    Button("Don't Install It", role: .destructive) { installer.answerPendingQuestion(.cancelUpdate) }
                        .help("Removes update.tar from the card and forgets about it")
                    Spacer()
                    Button("Not Yet") { installer.answerPendingQuestion(.notYet) }
                        .keyboardShortcut(.cancelAction)
                    Button("Yes, It's Updated") {
                        installer.answerPendingQuestion(.finished(removeFile: fileSize != nil && removeFile))
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(24)
            .frame(width: 480)
        } else {
            // The card went away while asking.
            VStack(spacing: 12) {
                Text("The Q2 was disconnected.")
                Button("OK") { installer.isAskingAboutPending = false }.keyboardShortcut(.defaultAction)
            }
            .padding(24)
        }
    }
}
