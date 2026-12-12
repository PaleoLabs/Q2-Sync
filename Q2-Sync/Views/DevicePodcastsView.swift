//
//  DevicePodcastsView.swift
//  Q2-Sync › Views
//
//  PURPOSE
//  The Q2's Podcasts tab, like Finder's (#90): "Sync podcasts onto <Q2>",
//  "Automatically copy [rule] episodes of [all podcasts / selected
//  podcasts]", then a Shows | Episodes bar over one tick-box list, like
//  the Audiobooks tab's Authors | Books bar, with a search field.
//
//  HOW IT FITS
//  Shown by `DeviceView`. Changes are edits until Apply (the Sync bar
//  below every tab). Shows come from `PodcastLibraryModel`. Video and
//  protected episodes are listed dimmed with the reason. Episodes the rule
//  copies are ticked and dimmed; others can be ticked by hand (kept in
//  `PodcastSelection.episodeIDs`). Both lists are `ChecklistTableView`s.
//  The bar only shows when show ticks matter (selected podcasts, with
//  Automatically copy on); otherwise Episodes shows alone. Q2 Sync only
//  reads the Podcasts app, so episodes played on the Q2 stay unplayed on
//  the Mac: the tab says so. Podcasts need Q2 Pod (its Library › Podcasts browses and
//  resumes them); on stock firmware the tab says so.
//

import SwiftUI

struct DevicePodcastsView: View {

    let connected: ConnectedDevice
    let devices: DeviceMonitor

    @Environment(AutoSyncController.self) private var autoSync

    @State private var accessProblem: String?
    @State private var showingSkipped = false
    @State private var searchText = ""
    @State private var section: PodcastList = .shows

    /// The Shows | Episodes bar's sections.
    private enum PodcastList: String, CaseIterable, Identifiable {
        case shows = "Shows"
        case episodes = "Episodes"
        var id: Self { self }
    }

    private var model: PodcastLibraryModel { autoSync.podcasts }

    private var settings: PodcastSelection {
        devices.shownSyncSettings?.podcasts ?? connected.device.effectivePodcasts
    }

    var body: some View {
        Group {
            if connected.device.profile.podcastsFolderName == nil {
                FirmwareNeededView(title: "Podcast Sync Needs Q2 Pod", systemImage: "mic",
                                   message: "Stock firmware treats podcast episodes as songs and doesn't remember your place, so Q2 Sync only syncs podcasts to a Q2 running Q2 Pod.",
                                   kind: .podcasts, connected: connected, devices: devices)
            } else {
                switch model.access.status {
                case .notAllowed:
                    allowView(message: "Q2 Sync syncs the episodes the Podcasts app has downloaded. To list them, allow Q2 Sync to read the Podcasts app's folder. It only reads it, and never changes your podcasts.")
                case .unavailable(let message):
                    allowView(message: message)
                case .allowed:
                    showsView
                }
            }
        }
        // Fill the space below the tabs, so a message centers both ways
        // like Music Is Off; lists fill it anyway (#174).
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await model.load() }
        .alert("Couldn't Allow Access", isPresented: Binding(get: { accessProblem != nil },
                                                             set: { if !$0 { accessProblem = nil } })) {
            Button("OK") { accessProblem = nil }
        } message: {
            Text(accessProblem ?? "")
        }
    }

    // MARK: - Access

    private func allowView(message: String) -> some View {
        ContentUnavailableView {
            Label("Podcasts from the Podcasts App", systemImage: "mic")
        } description: {
            Text(message)
        } actions: {
            Button("Allow Access to Podcasts…") {
                Task { accessProblem = await model.allowAccess() }
            }
            .buttonStyle(.borderedProminent)
        }
    }

    // MARK: - Shows

    @ViewBuilder
    private var showsView: some View {
        switch model.state {
        case .idle, .loading:
            ProgressView("Reading the Podcasts app…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView {
                Label("The Podcasts App Couldn't Be Read", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { Task { await model.load() } }
            }
        case .loaded(let shows) where shows.isEmpty:
            ContentUnavailableView {
                Label("No Downloaded Episodes", systemImage: "mic")
            } description: {
                Text("Q2 Sync syncs the episodes the Podcasts app has downloaded to this Mac. Download some episodes in the Podcasts app, then come back here.")
            } actions: {
                Button("Check Again") { Task { await model.load() } }
            }
        case .loaded(let shows):
            VStack(spacing: 0) {
                header
                VStack(spacing: 0) {
                    HStack {
                        if showsBar {
                            sectionPicker(shows)
                        }
                        Spacer()
                        FilterTextField(text: $searchText, prompt: "Search \(shownSection.rawValue)",
                                        field: .podcastsTab)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                    Divider()
                    if shownSection == .shows {
                        showsList(shows)
                    } else {
                        episodesList(shows)
                    }
                }
                // Like Finder: podcasts off dims everything below the box.
                .disabled(!settings.isEnabled)
                Divider()
                footer(shows)
            }
            .onChange(of: section) { searchText = "" }
        }
    }

    /// `true` when show ticks mean something: "selected podcasts" with
    /// Automatically copy on. Otherwise only Episodes shows, like the
    /// Audiobooks tab shows only Books under "All audiobooks".
    private var showsBar: Bool {
        settings.autoCopy && !settings.includesAll
    }

    /// The list that shows.
    private var shownSection: PodcastList {
        showsBar ? section : .episodes
    }

    /// The Shows | Episodes bar, with the number ticked in each, like the
    /// Audiobooks tab's Authors | Books bar. Episodes counts every box the
    /// list shows ticked: the rule's grey ticks and the hand ticks, so it
    /// agrees with the footer (#116); not ticks for episodes no longer
    /// downloaded.
    private func sectionPicker(_ shows: [PodcastShow]) -> some View {
        let ruleIDs = Set(shows.flatMap { settings.ruleEpisodes(in: $0) }.map(\.id))
        let tickedEpisodes = shows.flatMap(\.episodes).filter {
            ruleIDs.contains($0.id) || ($0.canSync && settings.episodeIDs.contains($0.id))
        }.count
        let tickedShows = settings.showIDs.intersection(shows.map(\.id)).count
        return Picker("Section", selection: $section) {
            ForEach(PodcastList.allCases) { choice in
                let count = choice == .shows ? tickedShows : tickedEpisodes
                Text(count > 0 ? "\(choice.rawValue) (\(count))" : choice.rawValue).tag(choice)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    /// "Sync podcasts onto [Q2]", then Finder's "Automatically copy [rule]
    /// episodes of [all podcasts / selected podcasts]".
    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Sync podcasts onto \(connected.device.name)", isOn: Binding(
                get: { settings.isEnabled },
                set: { on in devices.editSyncSettings { $0.podcasts.isEnabled = on } }))
                .toggleStyle(.checkbox)

            HStack(spacing: 6) {
                Toggle("Automatically copy", isOn: Binding(
                    get: { settings.autoCopy },
                    set: { on in devices.editSyncSettings { $0.podcasts.autoCopy = on } }))
                    .toggleStyle(.checkbox)
                    .help("Copies episodes by this rule, newest or oldest by release date. Episodes you tick by hand are copied too.")
                Picker("Episodes", selection: Binding(
                    get: { settings.rule },
                    set: { rule in devices.editSyncSettings { $0.podcasts.rule = rule } })) {
                    ForEach(Array(PodcastRule.menu.enumerated()), id: \.offset) { index, rule in
                        // Finder's menu: a line before unplayed and before new.
                        if index > 0 && rule.count == nil { Divider() }
                        Text(rule.title).tag(rule)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .help("Unplayed includes episodes you're partway through. New means not started.")
                Text("episodes of")
                Picker("Shows", selection: Binding(
                    get: { settings.includesAll },
                    set: { all in devices.editSyncSettings { $0.podcasts.includesAll = all } })) {
                    Text("all podcasts").tag(true)
                    Text("selected podcasts").tag(false)
                }
                .labelsHidden()
                .fixedSize()
            }
            .padding(.leading, 22)
            .disabled(!settings.isEnabled)

            if !settings.isEnabled && hasQ2SyncEpisodes {
                SyncSectionNote(text: "Podcasts are off. When you sync, the review lets you remove the episodes Q2 Sync put on this card.",
                                systemImage: "exclamationmark.triangle", color: .orange)
            } else {
                Text("Only episodes downloaded in the Podcasts app are listed. Episodes you play on the Q2 aren't marked played on this Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help("Q2 Sync only reads the Podcasts app, never changes it. Mark an episode played on this Mac or your iPhone: once the Podcasts app removes its download, the next sync can remove it from the Q2.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    /// Each show with a tick box and its episode count. Ticking one lets
    /// the rule copy from it, including episodes downloaded later.
    @ViewBuilder
    private func showsList(_ shows: [PodcastShow]) -> some View {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        // By name with a leading "The" ignored, like the Episodes browser.
        let shown = shows.filter { query.isEmpty || $0.title.localizedStandardContains(query) }
            .sorted { SortKey.compare($0.title, $1.title) }
        if shown.isEmpty {
            ContentUnavailableView.search(text: searchText)
                // Fill the list's space so the footer stays at the bottom (#120).
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ChecklistTableView(
                rows: shown.map { show in
                    ChecklistRow(id: show.id, title: show.title, subtitle: nil,
                                 columns: [show.episodes.count.formatted()],
                                 sortValues: ["count": Double(show.episodes.count)],
                                 toolTip: show.author.map { "\(show.title), by \($0)" })
                },
                title: "Show",
                ticked: settings.showIDs.intersection(shown.map(\.id)),
                columns: [.count("Episodes")],
                isSortable: true) { id, isOn, isForAll in
                // ⌘-click: every show listed takes this box's new state.
                let ids = isForAll ? Set(shown.map(\.id)) : [id]
                devices.editSyncSettings { $0.podcasts.setTicked(isOn, ids: ids) }
            }
            // Rebuilt when the bar switches: the lists have different columns.
            .id(PodcastList.shows)
        }
    }

    /// Every episode with its show in a column, newest first across all
    /// shows (like the Books list's Author column; clicking the Show header
    /// groups them by show, newest first within each). Ones the rule copies
    /// are ticked and dimmed; the rest can be ticked by hand. Video
    /// and protected ones are dimmed with the reason.
    @ViewBuilder
    private func episodesList(_ shows: [PodcastShow]) -> some View {
        let shown = PodcastSearch.filter(shows, matching: searchText)
        if shown.isEmpty {
            ContentUnavailableView.search(text: searchText)
                // Fill the list's space so the footer stays at the bottom (#120).
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            // The rule counts whole shows, not only episodes the search finds.
            let ruleIDs = Set(shows.flatMap { settings.ruleEpisodes(in: $0) }.map(\.id))
            let episodes = shown.flatMap(\.episodes)
                .sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
            let handTickable = episodes.filter { $0.canSync && !ruleIDs.contains($0.id) }.map(\.id)
            ChecklistTableView(
                rows: episodes.map { episodeRow($0, byRule: ruleIDs.contains($0.id)) },
                title: "Title",
                ticked: ruleIDs.union(episodes.map(\.id).filter(settings.episodeIDs.contains)),
                columns: [.text("show", "Show"),
                          ChecklistColumn(id: "date", title: "Date", width: 105, minWidth: 95, maxWidth: 125),
                          ChecklistColumn(id: "length", title: "Length", width: 70, maxWidth: 90),
                          ChecklistColumn(id: "size", title: "Size", width: 70, maxWidth: 90)],
                isSortable: true,
                isEnabled: settings.isEnabled) { id, isOn, isForAll in
                // ⌘-click: every episode listed that can be ticked.
                let ids = isForAll ? Set(handTickable) : [id]
                devices.editSyncSettings { $0.podcasts.setTicked(isOn, episodes: ids) }
            }
            .id(PodcastList.episodes)
        }
    }

    private func episodeRow(_ episode: PodcastEpisode, byRule: Bool) -> ChecklistRow {
        let date = episode.published?.formatted(date: .abbreviated, time: .omitted) ?? ""
        let size = Int64(episode.fileSize).formatted(ByteCountFormatStyle(style: .file))
        var note: ChecklistRow.Note?
        if let reason = episode.unsyncableReason {
            note = .init(icon: TableIcon(symbol: episode.isProtected ? "lock.fill" : "film", color: .systemOrange,
                                         help: reason),
                         text: episode.isProtected ? "Protected" : "Video")
        } else if episode.playState == .played {
            note = .init(icon: TableIcon(symbol: "checkmark.circle", color: .secondaryLabelColor,
                                         help: "Played in the Podcasts app."),
                         text: "Played")
        } else if episode.playState == .inProgress {
            note = .init(icon: TableIcon(symbol: "circle.lefthalf.filled", color: .secondaryLabelColor,
                                         help: "Partway through in the Podcasts app."),
                         text: "In progress")
        }
        return ChecklistRow(id: episode.id, title: episode.title,
                            columns: [episode.showTitle, date, episode.lengthText, size],
                            sortValues: ["date": episode.published?.timeIntervalSinceReferenceDate ?? -.infinity,
                                         "length": episode.durationSeconds,
                                         "size": Double(episode.fileSize)],
                            note: note,
                            isEnabled: episode.canSync && !byRule,
                            toolTip: byRule ? "\(episode.title): copied by the Automatically copy rule" : nil)
    }

    /// `true` if the card holds episodes Q2 Sync copied there.
    private var hasQ2SyncEpisodes: Bool {
        !(devices.cardManifest?.podcasts?.isEmpty ?? true)
    }

    private func footer(_ shows: [PodcastShow]) -> some View {
        let chosen = settings.episodes(from: shows)
        // Episodes in chosen shows that can't be copied (video, protected).
        let skipped = settings.skipped(from: shows)
        let bytes = chosen.reduce(UInt64(0)) { $0 + $1.fileSize }
        // Like the Audiobooks tab's footer (#110).
        let seconds = chosen.reduce(0) { $0 + $1.durationSeconds }
        return HStack(spacing: 12) {
            Image(systemName: "mic").foregroundStyle(.secondary)
            Text(pluralized(chosen.count, "episode")).fontWeight(.medium)
            if seconds >= 60 {
                Text(Duration.seconds(seconds)
                        .formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2)))
                    .foregroundStyle(.secondary)
            }
            Text(Int64(bytes).formatted(ByteCountFormatStyle(style: .file))).foregroundStyle(.secondary)
            if !skipped.isEmpty {
                Button {
                    showingSkipped = true
                } label: {
                    Label("\(skipped.count.formatted()) can't be synced", systemImage: "exclamationmark.circle")
                }
                .buttonStyle(.link)
                .popover(isPresented: $showingSkipped, arrowEdge: .top) {
                    SkippedPodcastEpisodesView(episodes: skipped)
                }
            }
            Spacer()
            // Like the Music tab's (#128): the ticks the tab shows, so
            // shows ticked under "selected podcasts" stay while "all
            // podcasts" is on.
            // Only ticks with a row count: not shows or episodes no
            // longer downloaded (#176). It still clears those too.
            let clearsShows = !settings.includesAll && !settings.showIDs.isDisjoint(with: shows.map(\.id))
            let clearsEpisodes = !settings.episodeIDs.isDisjoint(with: shows.flatMap(\.episodes).map(\.id))
            if settings.isEnabled && (clearsShows || clearsEpisodes) {
                Button("Deselect All") {
                    devices.editSyncSettings {
                        if !$0.podcasts.includesAll { $0.podcasts.showIDs = [] }
                        $0.podcasts.episodeIDs = []
                    }
                }
                .help("Untick everything on this tab: shows and episodes. Episodes the Automatically copy rule picks stay. To untick only one list, ⌘-click a checkbox.")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

/// Popover listing downloaded episodes that can't be synced, and why.
struct SkippedPodcastEpisodesView: View {

    let episodes: [PodcastEpisode]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Some episodes can't be synced").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(episodes) { episode in
                        Label("\(episode.showTitle): \(episode.title)",
                              systemImage: episode.isProtected ? "lock.fill" : "film")
                            .help(episode.unsyncableReason ?? "")
                    }
                }
            }
            .frame(maxHeight: 240)
            Text("Video podcasts aren't synced yet. Protected episodes, such as some from paid subscriptions, only play in Apple's apps.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding()
        .frame(width: 380)
    }
}
