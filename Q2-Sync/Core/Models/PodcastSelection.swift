//
//  PodcastSelection.swift
//  Q2-Sync › Core › Models
//
//  PURPOSE
//  What a Q2's Podcasts tab is set to (issues #20, #90): "Sync podcasts
//  onto [Q2]" on or off, Finder's "Automatically copy [rule] episodes of
//  [all podcasts / selected podcasts]", and episodes ticked by hand.
//
//  HOW IT FITS
//  Saved per Q2 in `KnownDevice.podcasts` and part of `DeviceSyncSettings`,
//  so Revert and Apply cover it. Shows are remembered by `PodcastShow.id`,
//  episodes by `PodcastEpisode.id` (the Podcasts app's UUID, stable across
//  reads). Copied: the episodes the rule covers in each chosen show (when
//  "Automatically copy" is on), plus every hand-ticked episode. Video and
//  protected episodes are never copied. The rule only counts episodes
//  that can be copied, so "3 most recent" puts 3 on the Q2.
//
//  A rule like "3 most recent" needs a show's other episodes, so what's
//  chosen is worked out per show (`chosenIDs(in:)`), never one episode
//  alone.
//

import Foundation

/// Finder's "Automatically copy" choices: which of a show's episodes go.
struct PodcastRule: Codable, Hashable, Sendable {

    /// Which episodes count.
    enum Kind: String, Codable, Sendable {
        /// Every episode.
        case all
        /// Not played yet (an episode in progress counts).
        case unplayed
        /// Not played and not started.
        case new
    }

    var kind: Kind

    /// How many, or `nil` for all of them.
    var count: Int?

    /// `true`: the most recent ones. `false`: the least recent.
    var mostRecent: Bool

    init(_ kind: Kind, count: Int? = nil, mostRecent: Bool = true) {
        self.kind = kind
        self.count = count
        self.mostRecent = count == nil ? true : mostRecent
    }

    static let all = PodcastRule(.all)
    static let allUnplayed = PodcastRule(.unplayed)
    static let allNew = PodcastRule(.new)

    /// Finder's menu, in its order.
    static let menu: [PodcastRule] = {
        let counts = [1, 3, 5, 10]
        var rules: [PodcastRule] = [.all]
        rules += counts.map { PodcastRule(.all, count: $0) }
        for kind in [Kind.unplayed, .new] {
            rules.append(PodcastRule(kind))
            rules += counts.map { PodcastRule(kind, count: $0) }
            rules += counts.map { PodcastRule(kind, count: $0, mostRecent: false) }
        }
        return rules
    }()

    /// The menu wording: "all", "3 most recent", "all unplayed",
    /// "5 least recent new".
    var title: String {
        let what = kind == .all ? "" : " \(kind.rawValue)"
        guard let count else { return "all" + what }
        return "\(count) \(mostRecent ? "most" : "least") recent" + what
    }

    /// `true` if the episode's play state fits `kind`.
    func fits(_ episode: PodcastEpisode) -> Bool {
        switch kind {
        case .all: true
        case .unplayed: episode.playState != .played
        case .new: episode.playState == .unplayed
        }
    }

    /// The episodes of one show the rule covers, from those that can be
    /// copied.
    func episodes(of episodes: [PodcastEpisode]) -> [PodcastEpisode] {
        let fitting = episodes.filter { $0.canSync && fits($0) }
        guard let count else { return fitting }
        let newestFirst = fitting.sorted(by: Self.isNewer)
        return Array((mostRecent ? newestFirst : newestFirst.reversed()).prefix(count))
    }

    /// Newest first; undated episodes count as oldest; ties by ID.
    private static func isNewer(_ a: PodcastEpisode, _ b: PodcastEpisode) -> Bool {
        switch (a.published, b.published) {
        case let (x?, y?) where x != y: return x > y
        case (_?, nil): return true
        case (nil, _?): return false
        default: return a.id < b.id
        }
    }
}

/// The Podcasts tab's settings for one Q2.
struct PodcastSelection: Codable, Hashable, Sendable {

    /// "Sync podcasts onto [Q2]". Off by default.
    var isEnabled = false

    /// "Automatically copy": the rule picks episodes from chosen shows.
    var autoCopy = true

    /// Which episodes "Automatically copy" picks in each chosen show.
    var rule = PodcastRule.all

    /// `true`: all podcasts (shows added later come too).
    /// `false`: only the shows in `showIDs`.
    var includesAll = true

    /// The ticked shows under "selected podcasts". Kept while "all
    /// podcasts" is on, so switching back brings the ticks back.
    var showIDs: Set<String> = []

    /// Episodes ticked by hand. Copied whatever the rule says, in any
    /// show. Kept after an episode leaves the Mac, so it comes back
    /// ticked if downloaded again.
    var episodeIDs: Set<String> = []

    init(isEnabled: Bool = false, autoCopy: Bool = true, rule: PodcastRule = .all,
         includesAll: Bool = true, showIDs: Set<String> = [], episodeIDs: Set<String> = []) {
        self.isEnabled = isEnabled
        self.autoCopy = autoCopy
        self.rule = rule
        self.includesAll = includesAll
        self.showIDs = showIDs
        self.episodeIDs = episodeIDs
    }

    /// `true` if the show's tick box shows ticked.
    func isTicked(_ show: PodcastShow) -> Bool {
        includesAll || showIDs.contains(show.id)
    }

    /// `true` if the rule picks episodes from this show.
    func ruleApplies(toShow showID: String) -> Bool {
        isEnabled && autoCopy && (includesAll || showIDs.contains(showID))
    }

    /// The episodes of one show the rule covers (none when the rule
    /// doesn't apply to it).
    func ruleEpisodes(in show: PodcastShow) -> [PodcastEpisode] {
        ruleApplies(toShow: show.id) ? rule.episodes(of: show.episodes) : []
    }

    /// The IDs of the episodes copied to the Q2: rule-covered plus
    /// hand-ticked ones that can be copied.
    func chosenIDs(in shows: [PodcastShow]) -> Set<String> {
        guard isEnabled else { return [] }
        var ids = Set<String>()
        for show in shows {
            ids.formUnion(ruleEpisodes(in: show).map(\.id))
            ids.formUnion(show.episodes.filter { $0.canSync && episodeIDs.contains($0.id) }.map(\.id))
        }
        return ids
    }

    /// The episodes to copy, from every show, in the order given.
    func episodes(from shows: [PodcastShow]) -> [PodcastEpisode] {
        let ids = chosenIDs(in: shows)
        return shows.flatMap(\.episodes).filter { ids.contains($0.id) }
    }

    /// `true` if the episode would be copied if it could be: in a show the
    /// rule applies to, or ticked by hand. Used for skipped (video,
    /// protected) episodes, which never go.
    func reaches(_ episode: PodcastEpisode) -> Bool {
        isEnabled && (ruleApplies(toShow: episode.showID) || episodeIDs.contains(episode.id))
    }

    /// Episodes that reach the Q2's choice but can't be copied.
    func skipped(from shows: [PodcastShow]) -> [PodcastEpisode] {
        shows.flatMap(\.episodes).filter { !$0.canSync && reaches($0) }
    }

    /// Ticks or unticks shows under "selected podcasts". Ignored under
    /// "all podcasts".
    mutating func setTicked(_ ticked: Bool, ids: Set<String>) {
        guard !includesAll else { return }
        if ticked { showIDs.formUnion(ids) } else { showIDs.subtract(ids) }
    }

    /// Ticks or unticks episodes by hand.
    mutating func setTicked(_ ticked: Bool, episodes ids: Set<String>) {
        if ticked { episodeIDs.formUnion(ids) } else { episodeIDs.subtract(ids) }
    }

    // Missing keys decode to their defaults, so later additions don't
    // break settings saved by this version. `unplayedOnly` is only read:
    // settings from before the rule become "all unplayed" or "all".
    private enum CodingKeys: String, CodingKey {
        case isEnabled, autoCopy, rule, includesAll, showIDs, episodeIDs, unplayedOnly
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        autoCopy = try c.decodeIfPresent(Bool.self, forKey: .autoCopy) ?? true
        if let rule = try c.decodeIfPresent(PodcastRule.self, forKey: .rule) {
            self.rule = rule
        } else {
            let unplayedOnly = try c.decodeIfPresent(Bool.self, forKey: .unplayedOnly) ?? false
            rule = unplayedOnly ? .allUnplayed : .all
        }
        includesAll = try c.decodeIfPresent(Bool.self, forKey: .includesAll) ?? true
        showIDs = try c.decodeIfPresent(Set<String>.self, forKey: .showIDs) ?? []
        episodeIDs = try c.decodeIfPresent(Set<String>.self, forKey: .episodeIDs) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(isEnabled, forKey: .isEnabled)
        try c.encode(autoCopy, forKey: .autoCopy)
        try c.encode(rule, forKey: .rule)
        try c.encode(includesAll, forKey: .includesAll)
        try c.encode(showIDs, forKey: .showIDs)
        try c.encode(episodeIDs, forKey: .episodeIDs)
    }
}

extension PodcastSelection: ContentSyncChoice {

    /// `true` if podcasts are off, or the rule picks no shows and nothing
    /// is ticked by hand.
    var choosesNothing: Bool {
        !isEnabled || ((!autoCopy || (!includesAll && showIDs.isEmpty)) && episodeIDs.isEmpty)
    }
}
