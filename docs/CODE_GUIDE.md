# Q2 Sync — Code Guide and Runbook

This guide explains how Q2 Sync is built: its architecture, how a sync flows,
what every major type does, how device profiles work, the safety design, and
how to build, test and troubleshoot it. It's written for someone new to Swift
and SwiftUI; each source file also starts with a header comment and every type
and function has a `///` doc comment.

> **The rule behind every design decision:** Q2 Sync is strictly **read-only**
> toward your Apple Music library and its media files. The worst acceptable
> failure is a bad sync to the card, which you can fix by syncing again.

---

## Contents

1. [Architecture overview](#1-architecture-overview)
2. [How a sync flows, step by step](#2-how-a-sync-flows-step-by-step)
3. [Major types and functions](#3-major-types-and-functions)
4. [Device profiles (and adding one)](#4-device-profiles-and-adding-one)
5. [Safety design](#5-safety-design)
6. [Build, run and test](#6-build-run-and-test)
7. [Where logs, settings and data live](#7-where-logs-settings-and-data-live)
8. [Troubleshooting](#8-troubleshooting)

---

## 1. Architecture overview

The project has two halves:

- **Core** (`Q2-Sync/Core`) holds all the logic and has **no UI code**. It's
  compiled into the app *and* into a Swift package (`Package.swift`) so it can
  be unit-tested with `swift test`.
- **App + Views** (`Q2-Sync/App`, `Q2-Sync/Views`) hold the SwiftUI interface
  and the glue that connects it to macOS: disk notifications, notifications,
  the menu bar, the Dock icon and the login item.

```mermaid
flowchart TB
    subgraph Mac["Your Mac (read-only)"]
        Music[(Apple Music library<br/>+ media folder)]
    end

    subgraph Core["Core (UI-free, unit-tested)"]
        direction TB
        Lib["Library<br/>ITunesLibrarySource · LibraryHealthCheck"]
        Models["Models<br/>Track · Playlist · LibrarySnapshot · SyncSelection"]
        Dev["Device<br/>DeviceProfile · ReservedItemRules · VolumeInfo<br/>DeviceStore · FirmwareUpdates"]
        Engine["SyncEngine<br/>SelectionResolver · SyncPlanner · SyncSafety<br/>SyncExecutor · PlaylistWriter · CardOnlyFiles<br/>RecoveryCopier · CapacityEstimate · AutoSyncPolicy"]
        Guard["PathGuard + CardFileSystem<br/>(the only code that changes the card)"]
    end

    subgraph App["App + Views (SwiftUI)"]
        Models2["LibraryModel · DeviceMonitor · SyncCoordinator<br/>AutoSyncController · FirmwareModel · NotificationManager"]
        UI["RootView · DeviceView · DeviceMusicView · SyncSheet<br/>CapacityBarView · MenuBarContent · Settings"]
    end

    Card[(Q2's microSD card)]
    Staging[(~/Downloads/Q2 Recovered)]

    Music -- "ITLibrary (read)" --> Lib
    Lib --> Models
    Models --> Engine
    Dev --> Engine
    Engine --> Guard
    Guard -- "approved writes only" --> Card
    Engine -- "copy-back (own guard)" --> Staging
    Models2 --> Engine
    UI --> Models2
```

### Folder structure

| Folder | What's in it |
| --- | --- |
| `Q2-Sync/Core/Models` | Plain values: `Track`, `Playlist`, `LibrarySnapshot`, `SyncSelection` |
| `Q2-Sync/Core/Library` | Reading Apple Music: `LibrarySource`, `ITunesLibrarySource` (also `LibraryArtworkReader`, which reads album artwork for covers, read-only), `FixtureLibrarySource`, `LibraryHealthCheck`, `OldTagCheck`; `ContentHealthCheck.swift` (`AudiobookHealthCheck`, `PodcastHealthCheck`, `PhotoHealthCheck`, `ReadTimeWording`) |
| `Q2-Sync/Core/Device` | Device facts: `DeviceProfile`, `ReservedItemRules`, `VolumeInfo`, `CardConnection`, `DeviceStore`, `FirmwareUpdates`, `FirmwareSources`, `FirmwareImage`, `ZipExtractor` |
| `Q2-Sync/Core/SyncEngine` | Planning, diffing, copying, playlists, path guard, safety |
| `Q2-Sync/Core/Help` | `UserGuide`: reading the user guide for the help window |
| `Q2-Sync/Core/Updates` | `AppUpdates`: asking GitHub for the latest Q2 Sync release |
| `Q2-Sync/App` | App entry point and UI-facing models (`@Observable` classes) |
| `Q2-Sync/Views` | SwiftUI views |
| `Tests/Q2SyncCoreTests` | Unit tests (Swift Testing) for Core |
| `Config/Q2Sync.entitlements` | App Sandbox permissions, each one explained |
| `Scripts/` | `install.sh` (build and install in /Applications), `release.sh` (signed, notarized release zip), `stamp-version.sh` (build number), app icon and README art generators |
| `docs/` | This guide, the user guide, and the on-device check list |
| `.github/` | The pull request template (a checklist from `CONTRIBUTING.md`: linked issue, device test, `swift test`, docs, sign-off); `ISSUE_TEMPLATE/`: the bug report and feature request forms, and `config.yml` (no blank issues; security reports go to private reporting) |

### Version and build number

`MARKETING_VERSION` (project build settings) is set by hand for releases.
Every build also runs the **Stamp build number** script phase
(`Scripts/stamp-version.sh`), which writes into the built Info.plist
`CFBundleVersion` = `git rev-list --count HEAD` and `Q2SyncBuildCommit` =
short hash (+ `-dirty` when `git status` isn't clean). Without git they fall
back to `0` and `unknown`. `AboutCommand` (`AppCommands.swift`) shows them in
the About panel, above its GitHub and license links. The phase needs `ENABLE_USER_SCRIPT_SANDBOXING = NO` (it
runs git and edits the Info.plist). The number goes up by one per commit, so
it "auto-increments as you push" without anyone editing a file.

### Swift features you'll meet

- **`struct` vs `class`:** almost all Core types are `struct`s (values that are
  copied). The UI models are `final class`es because the whole app shares one
  instance.
- **`@Observable`** (Observation framework): SwiftUI redraws any view that reads
  a property of an `@Observable` class when that property changes.
- **`@MainActor`:** code that touches UI state runs on the main thread; marking
  a class `@MainActor` makes the compiler enforce it.
- **`async`/`await` and `@concurrent`:** slow work (reading the library,
  scanning the card, copying) is `async`. Functions marked `@concurrent` run on
  a background thread, so the window never freezes.
- **`Sendable`:** a promise that a value is safe to pass between threads. Core
  values are `Sendable` so they can move between the UI and background work.
- **Security-scoped bookmarks:** how a sandboxed app keeps permission to a
  folder the user chose (here, the card) across launches. See `DeviceStore`.
- **`@AppStorage`:** a property wrapper that reads and writes a UserDefaults
  value and redraws the view when it changes.

---

## 2. How a sync flows, step by step

```mermaid
sequenceDiagram
    actor You
    participant UI as DeviceMusicView / SyncSheet
    participant C as SyncCoordinator
    participant L as LibraryModel
    participant E as Core engine
    participant G as PathGuard / CardFileSystem
    participant Card

    You->>UI: Click Sync (or auto-sync / notification)
    UI->>C: prepare()
    C->>L: load() — re-read Apple Music (read-only)
    C->>E: LibraryHealthCheck ("Mac looks empty"?) — stop if unsafe
    C->>E: SelectionResolver → tracks + playlists to sync
    C->>Card: read manifest + list files (read-only)
    C->>E: SyncPlanner → SyncPlan (adds, updates, moves, removals, playlists)
    C->>E: CardOnlyFinder + AudioTagReader → card-only music
    C->>UI: Preview
    You->>UI: Choose removals / card-only actions, click Sync
    UI->>C: apply()
    C->>E: SyncExecutor.run (background)
    E->>G: every write / move / delete
    G->>Card: approved changes only
    E->>Card: manifest saved every 30 s + at end
    C->>UI: Result — offer Eject, show "update your Q2" steps
```

1. **Start.** You click **Sync** (`DeviceMusicView`), use the menu bar, or
   auto-sync starts it (`AutoSyncController.startSync`).
2. **Re-read the library.** `SyncCoordinator.prepare` calls `LibraryModel.load`,
   which uses `ITunesLibrarySource` to take a fresh, read-only
   `LibrarySnapshot`. Song file locations (`ITLibMediaItem.location`, a slow
   round trip to the library service per song, which got far slower on each
   re-read in the same run) are remembered across reads by
   `SongLocationCache` while a song's size and date are unchanged. A read
   that takes longer than `LibraryModel.readTimeLimit` (30 s) fails with "isn't
   responding" (`TimeLimit.result` races it; `ITLibrary` can't be canceled),
   and the sync stops rather than using the previous snapshot. Try Again waits
   on that same read, and if it finishes on its own its result is used.
3. **"Mac looks empty" check.** `LibraryHealthCheck.evaluate` stops the sync if
   the library has no songs, the media folder is missing (e.g. an external drive
   is disconnected), or more than 10% of local files can't be found. Nothing on
   the card is looked at. Apple Books and the Podcasts app are read next
   ("Reading Apple Books…", "Reading the Podcasts app…" in the sheet) and get
   their own checks through `AudiobookSource.health(of:selection:)` and
   `PodcastSource.health()`: an unsafe result sets `books`/`shows` to `nil`
   with a note, so that kind is left as it is on the card (the sync goes on).
4. **Guard.** A `PathGuard` is created for the card. It verifies the card is the
   confirmed, removable, FAT/exFAT volume with the right UUID, and not inside
   `~/Music` or the media folder.
5. **Resolve the selection.** `SelectionResolver.resolve` turns what you ticked
   into tracks to sync, tracks to skip (cloud-only, DRM, missing) and
   playlists.
   **Music off** (`SyncSelection.isEnabled == false`, the Music tab's "Sync
   music onto" box): steps 2 and 3 are skipped, the selection resolves to
   nothing against an empty snapshot, and the planner gets `libraryIDs: nil`
   so every song in the manifest is a removal (Remove Them, and auto-sync
   stops for review) rather than an orphan. Each kind of content's selection
   has the same `isEnabled` switch (`ContentSyncChoice`); see
   `DeviceSyncSettings.swift` for adding one (podcasts…).
6. **Read the card.** `SyncManifest.load` reads `.q2sync/manifest.json`;
   `CardScanner.scan` lists the whole card once (reserved items are skipped)
   and `CardScanner.files(in:from:)` takes `Music/` and `_explaylist_data/`
   from that listing. A damaged manifest stops the sync instead of guessing.
7. **Plan.** `SyncPlanner.plan` diffs selection and card: add, update, move
   (rename), adopt (an identical file already there), remove (deselected songs
   Q2 Sync manages), orphaned (songs gone from the library), playlists.
   A song whose name is held by a card file gets a " (2)" name and keeps the
   plain one in `CopyOperation.preferred` / `MoveOperation.preferred`. The
   plan is made before the user chooses what to delete, so
   `SyncPlan.reclaimedNames(freed:)` hands the plain name back when this
   sync deletes that file (#152): the preview passes `pathsFreed(by:)` (the
   user's choices, nothing while removals are held back by the 20% limit),
   the executor the paths it actually deleted, and it checks
   `CardFileSystem.fileExists(at:)` again before each copy or rename.
   `PlaylistWriter.dropUnchangedWrites` skips playlists already up to date.
8. **Card-only music.** `CardOnlyFinder.find` lists audio files Q2 Sync doesn't
   manage plus orphaned songs. Files the plan adopts (library songs already on
   the card but not in the manifest, as after an interrupted sync) are not
   card-only and are never offered for moving or deleting. `AudioTagReader.fillTags` reads their tags;
   `CardOnlyFinder.adoptIdenticalCopies` then turns new-song copies into an
   adoption plus a move when an unmanaged file in `Music/` is the same song
   (title, artist, length within 2 s) with exactly the Mac file's size, for
   music copied to the card by hand;
   `CardOnlyFinder.markLibraryMatches` marks ones already in your library.
9. **First sync.** If nothing has been synced to the card yet, the preview
   says so and `AutoSyncPolicy` won't apply it automatically; a sync you
   start yourself can be applied straight from the preview. A sync that ran
   to the end (`SyncReport.ranToEnd`: not stopped, not cancelled) marks the
   first sync done, even with per-file errors; only full success
   (`succeeded`) clears a requested playlist re-import.
10. **Preview.** `SyncPreviewView` shows `SyncPlan.summary(applyRemovals:)`
    (one sentence) and free space, a box for choices (removals, one pop-up per
    `CardOnlyGroup`, and, with "only changed playlists" on and
    `PlaylistPlan.waitingForImport > 0`, an "I imported them on the Q2"
    checkbox), and a Details disclosure (`@AppStorage
    "syncPreviewShowsDetails"`, closed by default) with the counts in one box
    per topic (Songs, Not Copied, Playlists, Album Covers) and the lists in the same
    order after the sections that need a choice.
    Removals are **off** until you tick them; card-only files default to
    **Leave**. `SyncSafety.assess` lists blockers (unsafe library, doesn't fit)
    and whether more than 20% would be removed.
11. **Confirm.** Deleting card-only files asks once; removing more than 20% asks
    again.
12. **Apply.** `SyncExecutor.run` (background) works in this order: copy
    card-only files to the Mac → card-only deletes (and moves, once their copy
    worked) → removals → adoptions
    → moves → copies → playlists. Every change goes through `CardFileSystem`,
    which asks `PathGuard` first. The manifest (compact JSON) is saved at most
    every 30 seconds and always at the end, however the sync ends; after a
    crash, songs copied since the last save are adopted by the next sync. A
    log line is written for every change.
13. **Finish.** The result sheet shows the numbered steps for the Q2
    (`DeviceProfile.postSyncSteps`) *before* any eject, so they're seen
    however the card is ejected, and offers **Eject** (never automatic; closes
    the sheet if it works). On problems, the card stays mounted and errors are
    listed. While this or any other sheet but the first-launch notice is open,
    the sheet (not the window behind it) presents the
    `DeviceMonitor.errorMessage` alert (`deviceErrorAlert`, attached in
    `RootView`), so an error such as a failed eject shows at once. A new sheet
    needs the alert too, and a place in `isSheetShowingDeviceError`.

---

## 3. Major types and functions

Each entry: **purpose · inputs → outputs · options · side effects**.

### Models (`Core/Models`)

| Type | Purpose | Notes |
| --- | --- | --- |
| `Track` | One song, copied out of Apple Music into a plain value | `availability` says if it can be copied (`available`, `cloudOnly`, `drmProtected`, `fileMissing`, `unsupported`). `effectiveAlbumArtist` mirrors Q2 Pod's album grouping. `unavailableReason` words why it can't be copied; for `fileMissing` it checks the last known path (Trash, unmounted `/Volumes` drive, or moved). |
| `Playlist` | One playlist: name, kind (regular/smart/folder), ordered track IDs | Smart playlists are their current contents. |
| `LibrarySnapshot` | Immutable picture of the library | `artistGroups`, `albumGroups`, `genreGroups` build the selection lists, once per snapshot (`memoized`, shared by copies, lock-protected); `groupsByID` looks rows up. `SortKey` sorts like the Q2 (ignores leading The/A/An); every name and title column, list and table, sidebar browsers and Q2 tabs, sorts with `SortKey.order` (#103). |
| `LibraryMarks` | The library browser's marks: per song `TrackPlacement` (on Q2 / next sync / not chosen / can't sync), per group `GroupMarks` counts | Built once per library read, card record and selection (it resolves the selection); compares against `CardContentsRecord`. |
| `LibrarySearch` | The library browser's search (`results(in:of:includingSubtitles:)`): which groups stay listed, and the songs shown for each | Every word must be in the group's name, or in one song's title, artist, album artist or album (`localizedStandardContains`: case and accents ignored). Goes through every song, so the view runs it off the main thread. |
| `SongListCSV` | CSV text of the songs on the Q2 or chosen for it (`make(snapshot:marks:)`) | Pure text. File › Export Song List… (`SongListCommands` in `AppCommands`) builds the marks for `devices.referenceContents` and saves it with an `NSSavePanel`. |
| `PhotoSelection`, `PhotoAsset`, `PhotoAlbum` (#68) | The Photos tab's settings for one Q2 (source, All or Selected albums, Only favorites, the recent period; no full-resolution option since #129, and an old `fullResolution` key is ignored), and our read-only view of the Photos library | `PhotoSyncSource.folder` is stored but not built yet. `PhotoAlbumKind.isIncludedByAll`: only user albums come with "All"; Favorites, Recently Added, media types and Hidden must be ticked. A `PhotoSource` reads the library (`FixturePhotoSource` in tests). |
| `PhotoMarks` | The Albums browser's marks: per photo `TrackPlacement` (on Q2 / next sync / not chosen) and per-album "on Q2" counts; `anySyncsPhotos` decides whether the sidebar shows Photos | Marked per photo, not per copy: a photo in two albums is on the Q2 if either copy is (`CardContentsRecord.photoAssetIDs`). "Next sync" is `PhotoPlanner.wantedKeys` for the Q2's applied settings, so it matches what the sync copies. |
| `PodcastEpisode`, `PodcastShow`, `PodcastSearch` (`Podcast.swift`, #20) | The podcast episodes the Podcasts app has downloaded, grouped by show; `PodcastSearch` filters them | Read-only values; `ApplePodcastsSource` builds them. |
| `AudiobookMarks` | Where each audiobook stands against a Q2 for the sidebar's Books browser (on Q2, next sync, not chosen, can't sync); also when the Audiobooks section shows (#70) | The audiobook counterpart of `LibraryMarks`. |
| `pluralized(_:_:)` (`Pluralize.swift`) | "1 song" / "12 songs" in one place, so messages never say "1 songs" | Regular nouns that add an "s" only. |
| `SyncSelection` | What you ticked for a device | Stores *intent* (artist/album/genre/playlist IDs) so new albums by a ticked artist sync automatically. |

### Help (`Core/Help`)

| Type | Purpose | Notes |
| --- | --- | --- |
| `UserGuide` | `docs/USER_GUIDE.md` parsed into sections (one per `##` heading) and blocks | Foundation parses the Markdown. Link anchors are made the way GitHub makes them; links to other files open on GitHub at the build's commit (`main` for dirty or unknown builds). `problems` lists broken section links and content the window can't draw (images, HTML). `UserGuideTests` requires it to be empty for the real guide, so a new kind of content needs support here and in `HelpView` first. |

### Library (`Core/Library`)

- **`LibrarySource`** (protocol) · `loadSnapshot() async throws -> LibrarySnapshot`
  · read-only by design (there is no write method).
- **`ITunesLibrarySource`** · the real library via `ITLibrary`. Keeps songs only
  (no videos, podcasts, audiobooks), skips built-in playlists, checks file
  existence only. Side effects: none; may trigger macOS's "access Apple Music"
  prompt. This is the **only** file that imports `iTunesLibrary`.
- **`AppleBooksSource`** (`AppleBooksSource.swift`) · the audiobooks in Apple
  Books, read from `Books.plist` in its folder, through a read-only bookmark
  the user granted. A part outside that folder is never read. Also holds
  `AudiobookProtection` (checks each file for DRM), `EmbeddedArtwork` and
  `FixtureAudiobookSource` for tests.
- **`FixtureLibrarySource`** · fake library for tests and previews (in code or
  JSON).
- **`LibraryHealthCheck.evaluate(_:) -> LibraryHealth`** · the "Mac looks
  empty" guard. Threshold: `maximumMissingFraction = 0.10`.
- **`OldTagCheck.oldTagTrackIDs(in:)`** · syncable `.mp3` songs whose file
  starts with an ID3v2.2 header (reads 10 bytes each, never writes). The Q2
  lists them under Unknown Artist (#150). `LibraryModel` runs it detached
  after each read into `oldTagTrackIDs`; `LibraryStatusView` counts them and
  `SongInspectorView` flags one, both with the text of
  `DeviceMonitor.oldTagAdvice`.
- **`OldTagCheck.advice(for:) -> OldTagCheck.Advice`** · from the known
  cards (#155): `.none` when every card is known to run Q2 Pod ≥ 1.9.9
  (`installedFirmwareVersion`), which reads v2.2 tags; `.updateQ2Pod` when all
  run Q2 Pod but some are older or unversioned; `.convertTags` for any stock
  or in-doubt card, or none. `Advice.text` is the flag's wording (`nil` hides it).
- **`AudiobookHealthCheck.evaluate(_:selection:folder:)`** · Apple Books'
  folder is reachable, and no more than 10% of the chosen books (all books
  with `selection: nil`) have missing files; cloud-only and protected books
  don't count. **`PodcastHealthCheck.evaluate(folder:)`** · the database is
  readable and the downloads folder exists; no episodes is still healthy.
  **`PhotoHealthCheck.evaluate(isAllowed:)`** · Photos access is allowed
  (fully or limited); an empty library is still healthy.
  Fixture sources skip the folder rules (protocol extension defaults).
- **`ReadTimeWording.text(_:locale:)`** · "Read in 4s", or "Read in 0.4s"
  under a second.
- **`FinderReveal.items(for:)`** · what "Show in Finder" selects for a group of
  songs: the files if they share a folder, their folders if those share one,
  otherwise nothing.

### Updates (`Core/Updates`)

- **`AppUpdateChecker.fetchLatest() -> AppRelease`** · GitHub's latest
  QueueSync release (#182): Q2 Sync 0.6.0 is the last Q2 Sync release, so from
  0.6.0 on the update check tells you about QueueSync, which replaces it;
  versions before 0.6.0 ask for Q2 Sync's releases, which is how 0.6.0 reaches
  them. Only the tag is read; drafts and pre-releases are refused. The page
  opened is the fixed `downloadPage` (QueueSync's latest release), never a
  link from the answer.
- **`AppRelease.isNewer(than:) -> Bool`** · compares the tag with
  `MARKETING_VERSION` using `FirmwareVersion` (`v0.2.0` equals `0.2`).
  QueueSync's releases start at 1.0.0, so each is newer than Q2 Sync 0.6.0; a
  QueueSync release below that would never be offered.
- **`QueueSyncNotice.shows(closedAt:queueSyncFound:now:) -> Bool`** · whether
  the "Q2 Sync is no longer developed, QueueSync replaces it" banner shows
  (#181): never once QueueSync has been found on the Mac (bundle ID
  `bundleIdentifier`), otherwise unless it was closed less than `hideInterval`
  (14 days) ago; a closing time in the future counts as long ago.
  `releasesPage` is QueueSync's releases page, a fixed address. `foundKey`
  is the UserDefaults key that `SupportActions.queueSyncFound()` sets once
  QueueSync is seen installed; the banner and automatic update notices then
  stop.

### Device (`Core/Device`)

- **`DeviceProfile`** · everything firmware-specific (see section 4).
- **`ReservedItemRules.isReserved(components:) -> Bool`** · decides what the
  app must never touch.
- **`VolumeInfo.read(at:) -> VolumeInfo?`** · reads a volume's UUID, name,
  format, size, removable/internal flags. `bestAvailableCapacity` works around
  exFAT reporting 0 for "important usage". Always reads the disk (clears the
  URL's cached resource values first), so the path guard never trusts a stale
  reading of a card that was unplugged mid-sync (#162).
- **`VolumeEligibility.problem(with:) -> VolumeIneligibility?`** · which disks
  may ever be a Q2: never the startup disk or an internal fixed disk; must be
  removable/ejectable, have a UUID, and be exFAT/FAT.
- **`CardFormatAdvice.check(layout:)`** (`CardFormat.swift`, with
  `PartitionScheme` and `CardPartitions`) · warns (never blocks) when a card
  isn't one volume filling a Master Boot Record card, with Disk Utility
  steps: first a scheme that isn't MBR (`check(scheme:)`; erasing fixes the
  rest too), then any other partition of any format or size (a reused
  Raspberry Pi card: small `bootfs` plus a Linux partition; named in the
  message when the volume is `bootfs`/`boot`), then a volume under 97% of
  the card (unused space; a normal card loses only a 1–16 MB alignment gap).
  exFAT and FAT32 are both fine (Shanling supports both). `CardPartitions`
  (scheme, volume and card sizes, other partitions' sizes) comes from
  `DriveIdentityReader.cardLayout`: Disk Arbitration media content and sizes,
  plus every leaf `IOMedia` below the whole disk besides the volume. It's read
  once per mount by `DeviceMonitor`, except through the Q2's USB cable: its
  storage gadget exposes only the volume, as a whole disk, so nothing is read
  there. Unknown never warns. `NewDeviceSheet` shows the warning (Later
  becomes the default button, Continue Anyway stays) and the device page
  shows `CardFormatAdviceSection`.
- **`DeviceStore`** · saves `KnownDevice` records (UUID, name, firmware,
  security-scoped bookmark, selection, auto-sync mode, firmware version,
  first-sync state) and ignored drives to `devices.json` in the app container.
  New fields are optional so older files still load.
  `rememberAccess(uuid:name:firmware:bookmarkData:)` saves a newly granted
  bookmark: a new card gets a fresh record, a known one (**Grant Access…**)
  keeps its record and changes only the bookmark, name and firmware.
  `KnownDevice.followVolumeName(_:)` takes the mounted volume's name, so a
  renamed card shows its new name.
- **`CardContentsRecord` / `CardContentsStore`** · a Mac-side note of which
  songs, audiobooks, episodes and photos (IDs only; `photoAssetIDs` lists each
  photo once) Q2 Sync put on each card, saved whenever `DeviceMonitor`
  reads the card's manifest, so the browsers can mark "On Q2" while
  the Q2 is unplugged. Display only: syncing always uses the card's manifest.
  Deleted when the Q2 is forgotten.
- **`LeftoverContentFinder`** · audiobooks, podcasts and photos another
  firmware left on the card that the current one can't use (#149).
  `find(profile:manifest:listFolder:)` checks each `FirmwareContentKind` the
  profile has no folder for: if another firmware's profile has one and it's on
  the card, it adds up the `cardSize` of the manifest's records for that kind
  whose files are still there (`listFiles(in:cardRoot:)`, relative paths,
  hidden files skipped). `DeviceMonitor.cardLeftovers` holds the result,
  worked out in the background manifest read and again after a firmware
  switch. Shown by `FirmwareNeededView` (the three tabs, with Show in
  Finder) and one line in Ready to Sync. Never deletes anything: no
  `PathGuard` change.
- **`FirmwareUpdateChecker`** · `fetchLatest()` reads GitHub's latest Q2 Pod
  release; `status(latest:installed:dismissedTag:)` decides what to show.
  `FirmwareVersion` parses "1.8.5", "v1.8.5", "V1850". `FirmwareRelease`
  also carries the release's `update.tar` link and GitHub's SHA-256 of it.
- **`CardConnection.classify(_:)`** · from a `DriveIdentity` (USB IDs and
  names, disk vendor/model), tells a Q2 on a USB cable (Ingenic + Linux
  storage gadget) from a card reader. A hint for the UI only, never a safety
  check. Read by `DriveIdentityReader` (App, Disk Arbitration + I/O Kit).
  `ejectStep` words "eject, then go to your Q2" for a cable or a card reader.
- **`DeviceProfile.postSyncSteps(connection:includePlaylists:includeCovers:)`**
  · the numbered steps after a sync: eject, scan the library, then playlist
  import and cover refresh only when asked for. `SyncResultView` asks for
  the cover refresh only when `SyncReport.albumCoversChanged` > 0: music
  album covers written or removed, not book or show covers, which Cover
  Flow doesn't show (#114).
- **`FirmwareSources`** · builds a `FirmwareOffer` from the GitHub release
  (Q2 Pod). Stock has no offer: Q2 Sync never reads Shanling's page (it can
  change at any time); the user downloads the file and chooses it.
  `KnownDevice.knownFirmware` is `nil` while the other firmware waits on the
  card to be installed.
- **`SavedStockFirmware`** · the stock `update.tar` kept in
  `Application Support/Q2 Sync/Firmware` for going back to stock, with a
  record (version, SHA-256, date). `save` replaces an older copy (copied
  beside it, then swapped in); `verifiedFile()` inspects it and checks the
  SHA-256 again before use. Only stock is saved.
- **`FirmwareImage.inspect(_:)`** · checks an `update.tar`: GNU tar whose
  first entry `firmware_v20.info` says "Shanling Q2" and a version ("V1.36"
  = stock, "V1890" = Q2 Pod 1.8.9). Also `sha256(of:)`.
- **`ZipExtractor.extract(fileNamed:from:to:)`** · takes one file out of a
  zip (stored or deflate), checking size and CRC-32.
- **`PodDataBackup`** · backs up Q2 Pod's data on the card (`items`: ratings,
  scrobbler log, EQ/, …) to a backup folder (default
  `~/Downloads/Q2 Sync Backups`; `BackupFolderSetting` in App keeps a chosen
  one as a security-scoped bookmark, refusing ~/Music and the card), reads
  backups, and lists them. Restore goes through `CardFileSystem.restorePodData`,
  approved by `PathGuard.checkPodDataPath` (only those paths).

### Sync engine (`Core/SyncEngine`)

| Type / function | Inputs → outputs | Side effects |
| --- | --- | --- |
| `SelectionResolver.resolve(_:in:)` | selection + snapshot → `ResolvedSelection` (tracks to sync, skipped, playlists, missing count). Uses the snapshot's cached groups and `tracksInLibraryOrder` (sorted once), so it's cheap enough for every Music-tab redraw; `prepare(_:)` builds those off the main thread right after a library read | none |
| `FilenameSanitizer.sanitizeComponent(_:fallback:maximumBytes:)` / `sanitizeFileName` | text → FAT/exFAT-safe name (NFC, forbidden chars → `_`, trimmed, DOS names, ≤100 UTF-8 bytes); `sanitizeFileName` also drops one audio extension from the end of the base (`droppingAudioExtension`, "Custard Pie.mp3" → "Custard Pie", #165) | none |
| `CardLayout.preferredPath(for:)` | track → `Music/<Album Artist>/<Album>/<disc-track> <Title>.<ext>` | none |
| `CardLayout.variant(of:number:)`, `isSameOrVariant`, `caseKey` | name collisions (" (2)"), case-insensitive comparison | none |
| `PathGuard.check(_:for:)` | card path + operation → approved URL, or throws `Violation` | none (checks only) |
| `PathGuard.checkAppleDoubleCompanion(of:)` | managed file → its `._` companion URL | none |
| `PathGuard.checkStrayAppleDouble(_:)` | `._` file in Music/ or the playlist folder → approved URL (AppleDouble signature required) | none |
| `CardFileSystem.removeStrayAppleDoubleFiles()` | end-of-sync sweep of `._` files in Music/ and the playlist folder | deletes those files only |
| `CardFileSystem` | `copyFromMac`, `move`, `removeFile`, `writeAtomically`, `createDirectory`, `removeEmptyFolders`, `removeAppleDoubleCompanion`, `cleanTempFolder`; deletes and renames try both Unicode forms of a name (`inEitherNameForm`) | **the only card writes**, each guarded |
| `SyncManifest.load` / `save` | card ↔ record of managed songs, playlist files, playlist fingerprints and covers (newer fields are optional, so older manifests load) | `save` writes `.q2sync/manifest.json` atomically |
| `PlaylistNaming.disambiguate(_:folders:)` | selected playlists → same-named ones in a folder renamed "Folder - Name" | none |
| `PlaylistImportRule.needsImport(...)` / `digest` | a playlist's bytes + its last fingerprint → whether it goes up for the Q2's Import (with the setting on, only changed playlists are added to `_explaylist_data`; unchanged ones come out only when `SyncOptions.playlistsWereImported` is set from the sync window's checkbox) | none |
| `AlbumCovers.plan(tracks:finalPaths:manifest:cardFiles:)` | songs' final paths → `[CoverWrite]` (one `cover.jpg` per album folder; skips folders with the user's own cover/folder image; manifest `albumCovers` records Q2 Sync's, album, book and show covers alike; `AlbumCovers.write(in:…)` is the per-folder rule all three share; `CoverWrite.isUpdate` is set when it replaces a cover of Q2 Sync's whose picture changed, so the preview counts it as Update, #113) | none |
| `FolderCovers.plan(books:audiobooks:shows:podcasts:manifest:cardFiles:)` | the book and show folders after the sync (`bookFolders`, `showFolders`: kept, adopted and copied, minus removals) → `[CoverWrite]` for book and show folders (#81, #82). `CoverWrite.source` says where the picture comes from: `.track` (Apple Music), `.embedded` (`Audiobook.artworkFileURL`, read by `EmbeddedArtwork` at sync time) or `.imageFile` (`PodcastShow.artworkURL`). Planned in `SyncCoordinator.buildPlan` under the same **Add covers** switch, with `FolderCovers.cardFiles(audiobooks:podcasts:)` (the folders' own `CardFolderListing`s, which the book and episode planners use too) as `cardFiles`: the whole-card scan skips reserved root folders, so it never saw an existing `cover.jpg` (#101); the executor's cover step keeps a cover while its folder holds a managed song, book or episode | none |
| `CoverImage.makeJPEG(from:maxPixels:)` | artwork bytes → baseline RGB JPEG ≤ 1000 px (what the Q2 decodes cheaply) | none |
| `PhotoImage.makeJPEG(from:)` | a photo (bytes or `CGImage`) → upright baseline RGB JPEG fitting 750 × 580; no metadata kept | none |
| `TimeRemainingEstimator.update(bytesCopied:totalBytes:at:)` / `describe` (`TimeRemaining.swift`) | progress samples → seconds left, "About 12 minutes remaining". Counts bytes for music. Speed = average so far, nudged by the last minute's speed (held to ½–2× the average, weight 0.25) so large files' cache bursts and end-of-file flushes don't swing it (#172); `forCovers()` counts covers for the album-cover step (`SyncProgress.isAddingCovers`, `coversDone`/`coversTotal`), which has its own bar; the cover removals just before it (planned turned-off covers and covers whose folder has no synced item left) have their own step too (`isRemovingCovers`, `coverRemovalsDone`/`coverRemovalsTotal`, "Removing cover 12 of 180", an estimate from `forRemovals()`; #178) | none |
| `CardVerifier.verify(manifest:tracks:fileSystem:onProgress:)` / `repairPlan` | managed songs → byte-for-byte comparison with the Mac → `VerifyResult`; failed songs → a copies-only `SyncPlan` | none (reads only) |
| `CardScanner.scan(folder:on:)` / `files(in:from:)` | card folder → files keyed by case-insensitive path (reserved items skipped); `files(in:from:)` takes one top-level folder from a whole-card scan | none |
| `SyncPlanner.plan(...)` | selection + manifest + card listing → `SyncPlan` | none |
| `SyncPlan.pathsFreed(by:)` / `reclaimedNames(freed:)` / `removalsAllowed(options:)` | choices or deleted paths → plain names for songs planned with " (2)" (#152) | none |
| `PlaylistWriter.plan` / `render` / `dropUnchangedWrites` | playlists → file paths and M3U bytes | none |
| `CardOnlyFinder.find` / `markLibraryMatches`, `AudioTagReader.fillTags` | card listing → `[CardOnlyItem]` | reads tags only |
| `SyncSafety.assess(...)` | plan + choices → `SafetyAssessment` (blockers, first sync, >20% removal) | none |
| `SyncExecutor.run(plan:manifest:options:onProgress:)` | plan + choices → `SyncReport`; `SyncProgress.itemsTotal` counts only songs, books, episodes, photos and card-only files (not covers or playlists, which come last), so the sheet's "N of M items" matches the preview (#115), and `totalBytesIsEstimate` marks a total that includes photos' estimated sizes | changes the card (guarded), saves manifest, writes a log; copy-backs via `RecoveryCopier` |
| `RecoveryCopier.copyBack(source:cardPath:)` | card file → copy in `~/Downloads/Q2 Recovered` | writes only inside the staging folder; never overwrites |
| `CapacityEstimate.compute(...)` | sizes + manifest + selection → bar numbers and fit verdict; `cardReadable: false` (no access) → only used and free; a `nil` manifest with `record: .reading` or `.unreadable` (`DeviceMonitor.cardRecordState`: still being read, or damaged, `cardManifestReadFailed`) → only used and free, no fit warning, and the bar says **Calculating…** or that the record couldn't be read (#175; `MusicTabCache.Key` includes the state); `mayIncludeOwnMusic` flags ≥ 1 GB not from Q2 Sync while adding | none |
| `AutoSyncPolicy.decide(plan:assessment:)` | plan → apply / up to date / needs review | none |
| `SyncLog` | writes `Logs/Sync <date>.log` | writes in the app container |

**`SyncOptions`** (the preview's choices): `applyRemovals` (default off),
`largeRemovalConfirmed`, `playlistsWereImported` (default off: unchanged
playlists stay in the import folder; auto-sync never sets it), `cardOnlyActions`
(per file: leave, move to Mac, delete; what the executor
reads) and `cardOnlyChoices` (what the preview shows). `CardOnlyChoices` holds
one `GroupChoice` per `CardOnlyGroup` (on card only / not put there by
Q2 Sync / already in library): `.all(action)` or `.individually`, plus per-file
picks kept while a group covers everything. `setCardOnlyChoices(_:items:)`
stores them and recomputes `cardOnlyActions`. `CardOnlyAlbum.group` makes the
preview's album rows (by folder and album tag).

### App (`Q2-Sync/App`)

| Type | Purpose |
| --- | --- |
| `Q2SyncApp` | Entry point: main `Window`, `MenuBarExtra` (always shown; it's the way back while the Dock icon is hidden), `Settings`. `AppDelegate` keeps the app running when the window closes, asks before quitting while the card is in use, and adds Sync Now and Eject to the Dock menu (`applicationDockMenu`, with the menu bar item's enabled rules). |
| `AppCommands` (file) | The menu bar menus and their shortcuts. A changed shortcut also goes in the user guide's "Keyboard shortcuts". `RefreshTarget` picks what Refresh re-reads from the sidebar selection (Books, Episodes, Photo Albums, else the Music library), and on the Q2's page from `AppNavigation.deviceTab` (Audiobooks, Podcasts, Photos; General and Music, the Music library; #173); the toolbar button and File › Refresh (⌘R) both use it, so they share a name (#133). View has a Show Q2 item per `DeviceTab` (#132) and names the Photos browser **Photo Albums** (#131). |
| `AppNavigation` | The sidebar selection, the Q2 page's tab, the selected songs, whether the main window is in front, the search or filter field Edit › Find focuses, and the General tab section a menu item scrolls to. Owned by `AutoSyncController`. `deviceChanged(to:)` selects a Q2 when it connects and puts its page on General; leaving the page for a browser keeps `deviceTab` (#123); `reconcile(connected:)` runs when the window appears and selects a connected Q2 the first time (`hasWindowAppeared`, #95: not at launch, since the app can run in the menu bar without a window), later keeping a library row selected. |
| `SupportActions` | Show Sync Logs, Show Card in Finder, QueueSync's latest release's page (`showLatestRelease`), `queueSyncFound()` (whether QueueSync is or has been installed, by bundle ID through `NSWorkspace`; the first find is saved under `QueueSyncNotice.foundKey`), and the Help menu's and About panel's GitHub links (fixed addresses, no user data). Report a Problem… opens the bug report form (`newIssue`, `?template=bug_report.yml`). Help › Get QueueSync… opens `QueueSyncNotice.releasesPage` (#181). |
| `AppUpdateModel` | New QueueSync releases, since QueueSync replaces Q2 Sync (#182): checks at launch and every 24 hours (after a failure, in an hour) unless turned off or QueueSync is installed (`SupportActions.queueSyncFound()`), and Check for Updates…, which always answers. Both show `UpdateNoticeView`, worded as QueueSync replacing Q2 Sync, never as a Q2 Sync update; an automatic find is shown on every check until QueueSync is installed or the release is skipped (`skippedAppRelease`; the next release is offered again), after a 5 s settle delay and only once `AutoSyncController.isOccupied` is false (library or card in use, a modal panel, or a sheet in the visible main window), so it doesn't pile onto launch prompts and auto-sync. The menu bar item ("Get QueueSync …") offers it while `available` is set, which is only while QueueSync isn't installed. |
| `UpdateWindow` | The floating, non-modal AppKit window for that notice, centered over the main window (on screen without one), so it can appear with no other window open and never holds up a sync or quitting. Takes the keyboard only when you asked for the check. |
| `DockIconController` | Hides the Dock icon (`.accessory` activation policy) while the main window is closed and brings it back (`.regular`) in `showMainWindow()` or when the window becomes main. `keepBehind` orders a just-opened main window to the back without activating the app, and `bounce(untilActive:)` bounces the Dock icon (`requestUserAttention`: `.criticalRequest` until the app is active, or `.informationalRequest` once), both for `AutoSyncController.needsAttention`. Settings, the sync sheet and alerts don't count. The help window and About panel keep the icon until they close. `openSettings` (the menu bar's Settings…) brings the Dock icon back while Settings is open, since an app without one can't reliably bring Settings to the front; it hides again when Settings closes with the main window still closed. A `CloseProxy` stands in front of SwiftUI's window delegate to answer `windowShouldClose` and show the "Still in the Menu Bar" notice (Keep in Menu Bar / Quit Q2 Sync / Don't show again, saved as `showMenuBarCloseNotice`; Settings › Messages › "Show Menu Bar Tip Again" turns it back on); every other delegate call is forwarded to SwiftUI's. |
| `LibraryModel` | Loads the snapshot for the UI. Read when the window first shows and when the Q2 connects; never at app launch. |
| `DeviceMonitor` | Watches mounts (NSWorkspace), recognizes the Q2 by UUID + bookmark, first-connection flow (`confirm` with an Open panel; the waiting drive is matched by `id`, not `==`, since free space differs between reads), eject, per-device settings, card manifest for the capacity bar. A connected card that misses a volume read (busy mid-sync when another drive unmounts) stays connected while `statfs` still shows it mounted (`isStillMounted`). Connecting saves the volume's current name; a card renamed while connected is reconnected through its bookmark, because its mount point moves with the name (this doesn't count as a new connection, so auto-sync isn't run). |
| `SyncCoordinator` | Sync state machine (idle → planning → preview → running → finished/failed); automatic mode consults `AutoSyncPolicy`. `cardDisconnected(volumeUUID:)` (from `DeviceMonitor.onDeviceUnplugged`) fails planning or the preview, or stops a running sync and marks its report as disconnected; `finish` only updates the card's record while that card is still the connected one (#161). |
| `AutoSyncController` | When the Q2 connects: ask (notification), sync automatically, or nothing; turns outcomes into notifications; firmware checks; tells you about a new Q2 needing setup. Connect, setup and eject notifications are only posted while Q2 Sync isn't in front (`isInFront`, checked 1.5 s after the event so a launching window counts; for a successful eject, checked before ejecting, since another card taking over can bring the window forward), and notification permission is requested only when one is posted. Everything that needs your input (an auto-sync `.needsReview` stop, the pending firmware question, a new Q2 to set up, a finished sync with card-only files) goes through `needsAttention`, one rule for all (#76): in front, nothing extra; in the background, `prepareMainWindow()` (Dock icon back, a closed window reopened behind other windows via `DockIconController.keepBehind`) plus the notification, and a Dock bounce when `NotificationManager.canShowAlerts()` is false (notifications off or style None): until Q2 Sync is active for the blocking cases, once for card-only files (`blocking: false`). It never activates the app: since macOS 14 activation is cooperative, and taking focus isn't Mac behaviour. `showMainWindow()`, which does bring the app forward, is only for something you just did (menus, notification buttons, a manual Sync). |
| `NotificationManager` | Posts notifications; handles Sync Now / Eject / Verify Card / Open buttons (Sync Complete with card-only files gets Open as well, category `SYNC_FINISHED_REVIEW`). `canShowAlerts()` says whether a notification would actually appear. |
| `FirmwareModel` | Q2 Pod firmware check state (opt-in, at most daily, cached). Stock isn't checked. |
| `FirmwareInstaller` | Install sheet state and pipeline: find the Q2 Pod offer, download (`FileDownloader`) or use a chosen file or the saved stock copy, unzip, inspect, verify checksum, save stock to `SavedStockFirmware`, check free space, `CardFileSystem.placeFirmwareUpdate`, then remember `pendingFirmwareInstall` and ask on the next connection whether the Q2 installed it. Before Q2 Pod with no stock saved, the `.stockFirst` step saves a chosen stock file (or is skipped; "Don't ask again" sets the Q2's `stockFirmwareQuestionOff`, and `begin` skips the step while `KnownDevice.asksForStockFirmware` is false). `saveStock(file:)` doesn't depend on the step, so `NewDeviceSheet` uses it at setup for a Q2 that runs Q2 Pod (#157). |
| `CardVerifyModel` | Verify Card sheet state: check in the background, re-copy failures with `SyncExecutor`. |
| `PodDataModel` | Back Up Now, backups list, restore. |
| `DriveIdentityReader` | Reads a volume's USB/disk identity for `CardConnection`. |

### Views (`Q2-Sync/Views`)

> **Rule for every browser and every new media type: copy the Music
> browser, don't design a new one.** Same layout, same look, same parts,
> so nothing has to be redone later for speed or consistency:
>
> - **Layout:** list on the left, items on the right, Info panel on the
>   far right (Artists/Albums/Genres/Playlists › songs, Shows › episodes,
>   Authors › books, Albums › photos). White lists; only the app's
>   sidebar is gray. Both panes fill the height.
> - **Toolbar and title:** "<Category>" with "Compared with <Q2>" under
>   it, then Refresh <Library>, <Item> Info (⌘I) and Search (⌘F); double-
>   click or right-click › Show Info opens the Info panel.
> - **Marks:** the On Q2 column is the icon alone, as in Music: green
>   check, teal half circle, grey arrow, or a dash for not chosen
>   (`TableIcon`). No text labels in the column; words go in the Info panel.
>   The list on the left shows the Q2 state alone: no can't-copy lock
>   (that's on the items and in the footer).
> - **Icons in the list on the left: kinds only.** A row gets an SF Symbol
>   only when the list mixes kinds of row and the icon says which kind:
>   Playlists (list, gear for smart, folder), Photos albums (Favorites,
>   Hidden, Media Types, your albums). Lists of one kind (artists, albums,
>   genres, authors, shows) have no icons, not even a generic one. The icon
>   replaces a kind subtitle (no "Smart Playlist" line); name the kind in
>   `GroupRow.symbolHelp`, the icon's help tag. Pass
>   `GroupRow.symbol`; `GroupTableView` then gives every row the icon slot
>   so titles line up. Artwork, if ever, would replace the symbol, not add
>   to it.
> - **Sidebar footer:** "<count> · <size or groups>", read time, "<source>
>   looks healthy", like `LibraryStatusView`.
>
> **Build lists on the shared AppKit tables, never SwiftUI `Table` or
> `List`.** A library list
> can be thousands of rows, and SwiftUI hosts a view per cell; that hung
> the app twice (songs, then All Photos). So a browser is a list on the
> left in `GroupTableView` (an "All …" row first, then the groups, with the
> On Q2 check and a count), items on the right in an `NSTableView` built
> like `TrackTableView` (or `MediaTableView`, below), with cells from
> `AppKitTableSupport.swift` (`TableCells`, `TableIcon`), and derived marks
> and lookups kept in a cache keyed on the library read and the Q2 record
> (`MusicTabCache`, `PhotoBrowserCache`), not worked out on every redraw.
> The On Q2 column is the icon alone, as in Music: check, half circle,
> arrow, or a dash for not chosen. Extend these shared pieces rather than
> writing a new kind of list. Books, Episodes and Photos show their items
> in `MediaTableView`, one generic `NSTableView` whose columns
> (`MediaColumn`: title, widths, sort, cell) each browser supplies, so a new
> media type adds columns rather than another table. `MediaTableView` puts
> the columns back in the given order after AppKit restores the saved ones
> (a column added later would otherwise come back last), and shrinks them
> to fit whenever they're wider than the pane: on its first width, when the
> pane narrows (the info panel opening) and when a hidden column shows
> again. It never widens them. A list that needs
> grouping passes `GroupTableView.headings` (heading rows, keyed by the
> row each comes before: the Photos album list's "Media Types" and "My
> Albums"); headings are never folded away. Items without files (photos)
> pass `files: nil`, which drops Show in Finder from the menu. On Q2
> columns are 48 points wide at least, so the header never truncates.

`RootView` (sidebar + detail, sheets; other set-up cards and waiting drives share one always-present sidebar row, `OtherDrivesSidebarRow`, since adding a row while a sheet was open blanked the whole sidebar list), `PinnedSidebar` (keeps that sidebar from being collapsed, through the AppKit split view; there's also no toolbar button or menu item for hiding it), `DeviceView` (header, General/Music/Audiobooks/Podcasts/Photos tabs,
`DeviceGeneralView`; its rows with a button use `ButtonRow`: what it does in grey on the left, the button on the right, as in System Settings, #125; `DeviceHeaderView` hides its "Q2 Pod … is available" link while the General tab shows), `UpdateNoticeView` (a new version, up to date, or a failed check), `DeviceMusicView` (selection checkboxes in `ChecklistTableView`, an AppKit
table like the browser's, shared by the Q2 tabs: each tab maps its items into `ChecklistRow`s (title, a leading symbol, right-hand `ChecklistColumn` texts (grey figures, or `isText` for an author or folder), `sortValues` for columns whose text doesn't sort right (counts, sizes, dates), a coloured note in a last column shown only when a row has one, dimmed rows, headings by the row they come before; a subtitle only for Photos albums' folders, like the Photos browser) and names each column's header; with `isSortable` (every list but Photos albums) a header click sorts like the browsers' `MediaTableView`, text by `SortKey.order`, each heading's rows on their own, ties in the given order, not remembered; a row's `placeholderColumns` (Unknown Author, in the Authors list's name and the Books list's Author column) are grey and sort last both ways; the Photos album list keeps Photos' order like the Photos browser's `GroupTableView`; the tab decides what a ⌘-click covers, since the table only reports the clicked row and that ⌘ was held; Music maps its `TrackGroup`s with the song count (and an Artist column for albums, Folder for playlists; the table has an `.id` per section since their columns differ) and ⌘ covers every row shown; `DeviceAudiobooksView` has an Authors | Books segmented bar under "Selected audiobooks" (copying Music's section bar; hidden under "All", which shows the dimmed books); Authors maps `AudiobookAuthors.groups(for:)` (Core, shared with the Books browser: `"author:"` + `Audiobook.authorKey`, trimmed and lowercased, Unknown Author last with key `""`) with a book count, ticks saved in `AudiobookSelection.authors`, and `isChosen` (book ID or author key) is the one rule the planner, capacity, health check, footer and On Q2 marks use; a book chosen through a ticked author is ticked and dimmed in Books, with a tooltip naming the author, like a rule-picked episode, and ⌘-click leaves it (#127); the bar's Books count is `books(from:)`, the footer's count (#116); the Music section bar's counts and its Deselect All count only ticks with a row, `SyncSelection.ticksInLibrary` (Core; saved ticks for items no longer in the library stay saved, #176), and the Authors count only authors with a book; every tab's footer has a Deselect All like Music's, shown under Selected when something listed is ticked (a book or author, show or downloaded episode, or album still there; it still clears the rest, #176); Music's "Nothing is chosen" note uses the same rule (`choosesNothingListed`), falling back to `SyncSelection.isEmpty` before the library is read (Podcasts clears hand-ticked episodes always and ticked shows under selected podcasts, the rule's picks stay; Music's hover text now says "this tab", #128); the box's accessibility label is the row's title, the separate label beside a symbol isn't an element (#109); a no-results view fills the list's space so the footer stays down (#120); each list's table has its own `.id` since their columns differ; Books maps each book with Author (`Audiobook.displayAuthor`), Length and Size columns, a note for why it can't be synced (`TrackAvailability.nsTint`, the AppKit twin of `tint`), else "Too big to play" (`Audiobook.hasTooBigPart`, a part of `tooBigPartBytes`, 2³¹, or more) or "May be too long" (`hasLongPart`, a part over `longPartWarningSeconds`, 24 h; both Q2 Pod's limits, #144, also shown in Book Info; the book still syncs), rows that can't be synced dimmed, and ⌘ covers every book shown; `DevicePhotosView` maps albums in `PhotoBrowserCache.listOrder` (not sortable) with the kind's symbol, the folder path as subtitle, a plain count, an orange triangle past `PhotoPlanner.maximumPerGrid`, "Media Types" / "My Albums" headings and a tooltip on Hidden, and ⌘ covers that heading's group, or every album shown for Favorites, Recently Added and Hidden; summary bar; the "Choose what to put on your Q2" line wraps with `frame(maxWidth:)`, not `fixedSize(vertical:)`, which made the page overflow the window on a new card; the line stays laid out but goes invisible once something is ticked, so the list doesn't jump up),
`DevicePodcastsView` (the Podcasts tab, like Finder's (#90): "Automatically copy [`PodcastRule`] episodes of [all / selected podcasts]", then a Shows | Episodes bar over one `ChecklistTableView`, copied from the Audiobooks tab's Authors | Books; the bar only shows under selected podcasts with Automatically copy on, otherwise Episodes alone; Episodes is one flat list, newest first, with Show, Date, Length (`PodcastEpisode.durationSeconds`, from `ZDURATION`; 0 when the database has none, and the footer adds them up like the Audiobooks tab's, #110) and Size columns (like Books' Author column; sorting by Show groups them, ties keeping the newest-first order), rule-covered episodes ticked and dimmed, the rest hand-tickable into `PodcastSelection.episodeIDs`), `PodcastBrowserView` + `EpisodeInspectorView` (the sidebar's Podcasts › Episodes: shows in `GroupTableView` with All Episodes first, that show's episodes in `MediaTableView` ("EpisodeTable" autosave; the Show column only under All Episodes), and Episode Info, marked from the Q2's *applied* settings by `PodcastMarks` and kept in `PodcastBrowserCache` (keyed on `PodcastLibraryModel.loadCount` and the Q2's record and settings); `PodcastStatusView` is its sidebar footer), `AudiobookBrowserView` + `BookInspectorView` (Audiobooks › Books, built the same way: authors with All Books first and Unknown Author last, `AudiobookBrowserCache`, "BookTable" autosave, the Author column only under All Books; under a search both browsers list only the found books' authors or found episodes' shows, counted by `Values.groupMarks(for:)` from the found items, #118), `MediaTableView` (the shared item table for those two and Photos; an On Q2 column with `sortsByPlacement` sorts by `TrackPlacement.order` (on the Q2, next sync, not chosen, can't sync, no record), as does `TrackTableView`'s, and re-sorts when the marks change (#122), or when the same IDs come back with new details (a book re-added in Apple Books, so `Item` is `Equatable`), keeping the selection (#171); whenever its clip view changes size, columns wider than it are shrunk with `sizeToFit()` (`TableColumnFit.shrinkToPane`, #102), never widened, so saved widths otherwise stand; `TrackTableView` does the same, and also after its header menu shows a column, since an inset table wider than its pane draws square, edge-to-edge rows (#164); `GroupTableView` refits the same way when its clip view changes size, so an always-shown scroll bar (System Settings › Appearance › Show scroll bars › Always) narrows the name column instead of covering the count; its name column's minimum is 80, low enough that On Q2 and the count still fit when `LibraryCategoryView` squeezes the list toward `narrowestListWidth` with Song Info open (#179); its count column is as wide as its header title, and its three columns sort by their headers (#163): name keeps the list's own name order (reversed descending), On Q2 by `GroupMarks.order` (all on the Q2, partly, next sync, not chosen, nothing copyable, no record), the count by number, ties in name order (`GroupListSort`), each Photos heading's section sorted on its own; the Author column sorts by `Audiobook.authorOrder`, Unknown Author last (#106); `TableIcon.item` makes their On Q2 icons, and `GroupTableView`'s `countTitle` names its count column; the group list shows the Q2 state alone, no can't-copy lock: that's on the items and in the footer; a group with Q2 marks and nothing on the Q2 or coming shows the items' dash placeholder, #108),
`DevicePhotosView` (the Photos tab: source menu, All or Selected albums, the options, albums in `ChecklistTableView` in the Photos browser's order; loaded only when the profile has a Photos folder and photos are on, since a big library is slow to read), `PhotoBrowserView` (the sidebar's Photos › Albums: albums in `GroupTableView` (All Photos first, `PhotoBrowserCache.listOrder`, "Media Types" and "My Albums" headings, `PhotoAlbumKind.symbolName` / `kindName` for the icons, album marks from `PhotoMarks.groupMarks(of:)`) and that album's photos in `MediaTableView` (SwiftUI's `Table` hung on All Photos' thousands of rows; oldest first, "PhotoTable" autosave), marked by `PhotoMarks` (kept in `PhotoBrowserCache` with the lookups until the library is re-read or the Q2's record or settings change, like `MusicTabCache`: the marks plan the whole library, so working them out on every click made album clicks lag), with `PhotoInspectorView` for Photo Info (⌘I, the `offersPhotoInfo` focused value); reads the library only if it hasn't been read, Refresh Photos re-reads; `PhotoStatusView` is its sidebar footer),
`CapacityBarView` (its part widths come from `CapacityBarLayout.widths` in Core, which makes the parts and gaps add up to the bar's width exactly, taking the 2-point slivers off the widest part, and the bar is clipped at its own size; explanations are `.help` tooltips on the legend items, not rows under it; only things to act on, the can't-read note and the fit warnings, show below), `SyncSheet` (`SyncPreviewView`, `SyncProgressView`,
`SyncResultView`), `NumberedSteps` (the next-steps list in the sync result
and Install Firmware sheets), `NewDeviceSheet`, `FirstLaunchNoticeView`,
`QueueSyncBanner` (a `ViewModifier` on `RootView`'s detail area that stacks the banner below the page in a `VStack`; above the page, macOS 26's toolbar scroll edge effect blurred the browsers' AppKit table headers, and the banner's text must not use `fixedSize(vertical:)`, which pushed the whole window's content out of view; see the file's LAYOUT notes: Q2 Sync is no longer developed, Get QueueSync, × hides it for 14 days; saves `queueSyncNoticeClosedAt` and `queueSyncFound` in UserDefaults and looks for QueueSync with `NSWorkspace.urlForApplication(withBundleIdentifier:)` on appearing and whenever the app becomes active; the rule is `QueueSyncNotice` in Core, #181; Debug builds only: Help › Show QueueSync Banner (Debug) sets `debugAlwaysShowKey` so the banner shows even with QueueSync installed, and × clears it),
`FirmwareUpdateSection` (the release notes are in a `DisclosureGroup` that starts closed, with no scroll view of their own, #99),
`LibraryCategoryView` + `GroupTableView` +
`TrackTableView` (library browser with "can sync" and "On Q2 / next sync"
marks, compared with the connected Q2 or the one read most recently; the
two lists are AppKit `NSTableView`s with plain reused cells, built by
`AppKitTableSupport`, because SwiftUI `Table` hosted a view per cell and
removing thousands of them hung the app. The main window's minimum width in
`Q2SyncApp` must fit the widest sidebar and Song Info plus the two lists at
their narrowest, or SwiftUI centers the oversized content and clips both
sides; the toolbar's search field narrows both lists with `LibrarySearch`,
and the view clears the song selection when a search changes the songs listed,
because `TrackTableView` drops it without reporting it), `ConnectQ2View` (the sidebar's
"Connect Your Q2" page while no Q2 is connected; selected on first launch),
`OpenAtLoginPrompt` (one line under a Q2's Auto-Sync picker while auto-sync
is on and the app doesn't open at login; `LoginItem` wraps `SMAppService`
for it and `AppSettingsView`'s toggle, the real control),
`SongInspectorView` (the
browser's song inspector, opened or closed by double-clicking a song, View ›
Show Song Info (⌘I; `SongInfoCommands`, enabled by the `offersSongInfo`
focused value) or the toolbar button, opened by Show Info, and never closed
automatically; the square picture is `InspectorArtworkView`, shared with
Book Info (the picture in `Audiobook.artworkFileURL`, read by
`EmbeddedArtwork`) and Episode Info (the show's `artworkURL`); artwork via
`LibraryModel.artworkData(for:)`, one whole-library `LibraryArtworkReader`
opened on first use), `HelpView` (the Help › Q2 Sync Help window,
`HelpCommand`; draws `UserGuide` from the copy of the guide in the app's
resources, added to the target in the project file; the Dock icon stays while
it's open), `LibraryStatusView` (its playlist count leaves out playlist folders, as
`SelectionResolver` does, #105; also `AudiobookStatusView`,
`PodcastStatusView`, `PhotoStatusView`, and `DeviceSourcesStatusView`, the footer on a Q2's page:
one clickable line per source the Q2 syncs, named as in the capacity bar
(Music, Audiobooks, Podcasts, Photos, #111), from `LibraryModel`,
`AudiobookLibraryModel`/`PodcastLibraryModel`/`PhotoLibraryModel` `isReading` and `health`;
`RootView` picks the footer from the sidebar selection), `MenuBarContent`,
`AppSettingsView`.

Shared parts of the Q2's page and its sheets:

- `SyncSectionHeader` (`SyncSectionHeader.swift`): the top of every content
  tab, like Finder's iPod page: the "Sync … onto [Q2]" checkbox, the
  right-aligned "Sync:" choices (`SyncChoiceOption`) and an optional
  `SyncSectionNote`.
- `FilterTextField`: the small filter field above a tab's list; it registers
  with `AppNavigation` so Edit › Find (⌘F) reaches it.
- `DeviceSyncBar`: the bar under every tab: the capacity bar and Revert,
  Apply, Sync and Stop.
- `CardToolsSheets.swift`: `VerifyCardSheet` (check the card's songs and
  re-copy damaged ones) and `PodDataSection` + `RestorePodDataSheet` (back up
  and restore Q2 Pod's data); state in `CardVerifyModel` and `PodDataModel`.
- `FirmwareInstallSheet` and `FirmwareFinishedSheet`: the Install Firmware
  sheet, opened from the General tab and the Device menu
  (`FirmwareInstaller.isPresentingSheet`). `FirmwareInstallSheet.pickStockFile()`
  is the Open panel for Shanling's file, shared with `NewDeviceSheet`'s stock box.
- `keepsSheetCentered()` (`SheetCentering.swift`): re-centres a sheet in its
  window when SwiftUI changes its size after it opens.

---

## 4. Device profiles (and adding one)

All firmware-specific behavior lives in `Q2-Sync/Core/Device/DeviceProfile.swift`.
Nothing else in the code mentions a firmware by name.

| Field | Q2 Pod | Stock |
| --- | --- | --- |
| `musicFolderName` | `Music` | `Music` |
| `appStateFolderName` | `.q2sync` | `.q2sync` |
| `playlistFolderName` | `_explaylist_data` | `_explaylist_data` |
| `playlistFormat` | `.m3u`, UTF-8, CRLF, `#EXTM3U`/`#EXTINF`, `/mnt/mmc/…` paths (confirmed on Q2 Pod 1.8.9) | same (**unverified**) |
| `maximumPlaylists` / `maximumPlaylistNameBytes` | 100 / 63 | 100 / 63 |
| `reservedItems` | shared list (below) | shared list |
| `libraryScanStep` / `playlistImportStep` | Library → Update Library → Scan music now; Library → Playlists → Import | Local Songs → Update Library → Scan music now; Playlists → Import |
| `coverRefreshSteps` | System settings → Display → Coverflow → Refresh Coverflow, then open Cover Flow | none (**unverified**) |
| `versionLocationHint`, `deviceMountPoint` | About › "CFW. Version"; `/mnt/mmc` | About; `/mnt/mmc` |
| `audiobooksFolderName` | `Audiobooks` (audiobook sync, #48) | `nil` (no audiobook sync) |
| `podcastsFolderName` | `Podcasts` (podcast sync, #20) | `nil` (no podcast sync) |

**Reserved items** (`ReservedItemRules`, case-insensitive):

- every hidden (`.`-prefixed) item at any depth, except the app's own `.q2sync`
  at the root. This covers `.rockbox`, `.sldp`, `.coverflow`, `.q2`, `.spotify`,
  `.tidal`, `.photos`, `.books`, `.ratings.tsv`, `.scrobbler.log`, `._*`,
  `.DS_Store`, `.Spotlight-V100`, `.fseventsd`, `.Trashes`;
- at the root: `update.tar`, `update.tar.part`, `recovery-update`, `Q2Pod`,
  `EQ`, `Podcasts`, `Audiobooks`, `Photos`, `Books`, `Videos`, `Radio`,
  `lockscreenimage`, `battery-log.txt`, `System Volume Information`,
  `$RECYCLE.BIN`;
- anywhere: `database.ignore`, `database.unignore`;
- any name containing `librespot`.

The reserved folders Q2 Sync may change are `Audiobooks/`, `Podcasts/` and
`Photos/`, and only on a profile with `audiobooksFolderName` /
`podcastsFolderName` / `photosFolderName` (Q2 Pod). For audiobooks, `PathGuard` allows creating
`Audiobooks/` and `Audiobooks/<book>/`, writing an audio file directly in a
book folder, and deleting such a file or an empty book folder. Hidden items,
names reserved anywhere and deeper paths stay refused there
(`ReservedItemRules.isReservedInside`). Which files to change comes from the
manifest's `audiobooks` records (`Core/SyncEngine/AudiobookSync.swift`), so
only books Q2 Sync copied are ever replaced or removed. `Podcasts/` works the
same way, one level of show folders (`Podcasts/<show>/<episode file>`,
`DeviceProfile.isPodcastItem`), with the manifest's `podcasts` records
(`Core/SyncEngine/PodcastSync.swift`). A show folder may also hold files
from the q2-podcasts card app or the user: a file already at an episode's
name counts as that episode on the card and is never overwritten or removed.

`Photos/` (#68, `photosFolderName`, `DeviceProfile.isPhotoItem`) is the
third: Q2 Pod's All Photos shows photos loose in `Photos/` and in each album
folder directly inside it, so `PathGuard` allows creating `Photos/` and
`Photos/<album>/`, writing a `.jpg`/`.jpeg`/`.png` file at either level, and
deleting such a file or an (empty) album folder. Nothing deeper, no other
file types, nothing hidden (Q2 Pod's own `.photos` cache is at the card
root and stays reserved). `PhotoPlanner` (`Core/SyncEngine/PhotoSync.swift`)
decides which photos go where: under "All photos and albums" each user album
is a folder and photos in no album are loose, so All Photos shows the whole
library; under "Selected albums" only ticked albums (Hidden included if
ticked), with "Automatically include photos from" photos loose unless a ticked
album brings them. Every photo is a JPEG named `<YYYY-MM-DD> <original
name>.jpg`. A photo in two albums is two files. The manifest's `photos`
records are keyed by `"assetID|albumID"` (one per photo per folder); only
recorded files are ever replaced or removed, and a new photo takes a free
name rather than overwrite anything. A recorded photo is redone when it was
edited (edit dates compared to the whole second, since the manifest's ISO 8601
dates drop Photos' fractions), its file is missing or a different size, or its record says
`fullResolution` (a copy from the dropped "Include full-resolution photos",
#129: Q2 Pod only shows a photo fitted to its screen and skips a JPEG over
6 MB or 4096 pixels, so it's redone as a screen-size copy). Q2 Pod's limits (500 photos per grid, 200 albums) give
`PhotoPlan.overLimit` / `tooManyAlbums` warnings; everything is still copied.
Copy sizes are estimates (`screenCopySize`). `SyncExecutor` step 5d
removes (only with the user's "remove" choice, like podcasts; an automatic
sync waits for review), then asks its `photoRenderer` (`PhotoRendering`:
encoded bytes or a drawn `CGImage` per asset) for each photo and makes the
card file with `PhotoImage`: fits 750 × 580, upright, baseline RGB JPEG at 0.85 with no metadata (no location).
The real file size goes in the `PhotoRecord`. A photo the renderer can't
supply counts in `SyncReport.photosNotRead` and is left for the next sync.
Redone photos replace their file in place, so `SyncSafety` counts
`PhotoPlan.bytesFreedByUpdates`; `CapacityEstimate` has `photoBytes` (from
`PhotoPlanner.wantedKeys`) and `toFreeBytes` (`PhotoPlanner.bytesFreedByResizing`:
what redoing old full-resolution copies at screen size frees, taken out of
`photoBytes` and added to `freeAfterBytes`; the bar's Free part leaves it out
so the parts add up, #126), fed by `DeviceView`'s capacity bar once the
library has been read (`MusicTabCache.Key` compares
`PhotoLibraryModel.loadCount`, not the whole library). The Photos tab's
footer size is `PhotoPlanner.cardBytes`: the manifest's `cardSize` for
photos already on the card, `screenCopySize` only for the rest ("about" only
then, #107).

In the app, `App/PhotosAccess.swift` asks macOS once with its privacy prompt
(`PHPhotoLibrary.requestAuthorization(for: .readWrite)`, the only level macOS
offers; nothing ever calls `performChanges`). `App/PhotoKitSource.swift` is
the `PhotoSource` (every photo, hidden included; Favorites, Recently
Added, the photo media types, Hidden and user albums inside folders; shared
albums left out). Each photo's original file name
and type come from `PHAssetResource.assetResources(for:)`, a few ms per
photo (about 10 of the 12 s a 5,000-photo library takes), so they're kept in
`Core/Models/PhotoNameCache.swift` by asset ID (an original never changes)
and only new photos are looked up (a refresh of that library: 0.8 s, mostly
the album walk; the lookups don't go faster spread over the cores). While
it looks photos up it reports a `PhotoReadProgress` (done of total, every
100 photos) through `loadPhotos(progress:)`, from its background thread;
`PhotoLibraryModel.readProgress` and `SyncCoordinator.showPhotoReadProgress`
hop each one to the main actor and drop late or out-of-order ones, and the
views show `PhotoReadProgressView` (in `Views/PhotoBrowserView.swift`): a
bar with `PhotoReadProgress.readingText` ("Reading your Photos library…
1,200 of 5,000", then `onceNote` on a second line saying it happens once),
or a plain spinner when there's no count. The cache is also saved every
30 s during the lookups (not more often: each save rewrites the whole
file), so a first read that's cut short carries on next time. Each read logs its timings (category `photos`). It is
also the `PhotoRendering` (synchronous `PHImageManager` requests with network access, so iCloud-only photos download: a drawn image
fitting 750 × 580).
`App/PhotoLibraryModel.swift` holds the last read for the views.
`SyncCoordinator.prepare` reads the library when photos are on (with photos
off it plans every recorded photo as a `photosOff` removal without reading
it), scans `Photos/` with loose files, calls `PhotoPlanner.plan` and hands the
source to `SyncExecutor.photoRenderer` through `SyncPreview`. No access, a
read error or an unsafe health check leaves photos on the card as they are,
with a note. The Photos tab is `DevicePhotosView`; the sidebar's Photos ›
Albums is `PhotoBrowserView` (see Views). The Photo Info preview comes from
`PhotoKitSource.thumbnail(for:side:)`, an async request that never downloads
from iCloud.

**Audiobook covers** (#82): `BooksList.audiobook` asks `EmbeddedArtwork.exists`
of a copyable book's first two parts and keeps the first with a picture as
`Audiobook.artworkFileURL` (a book's parts share their art; Books.plist's
`cover-image-path` is only set for ebooks).

**Podcasts** (#20) are read, never written, from the Podcasts app's group
container (`~/Library/Group Containers/243LU875E5.groups.com.apple.podcasts`),
allowed once with a read-only bookmark (`App/PodcastsAccess.swift`).
`ApplePodcastsSource` lists the downloaded files in `Library/Cache`
(`<ZUUID>.<ext>`) and describes each from `Documents/MTLibrary.sqlite`,
opened `mode=ro` (it's safe while Podcasts runs): `ZMTEPISODE` joined to
`ZMTPODCAST`. A show's artwork comes from the app's image cache,
`Library/Cache/Assets/Artwork/[Show-]<md5>-<W>x<H>-bb.heic`, where `<md5>`
is the MD5 of the show's `ZARTWORKTEMPLATEURL` (the address ending
`{w}x{h}bb.{f}`; `ZIMAGEURL`'s MD5 matches nothing)
(`PodcastArtworkCache`: the largest sharp copy per show, no links, nothing
outside the folder; seen at 600x600 for every show), as
`PodcastShow.artworkURL`; nothing is downloaded. Only `ZPLAYSTATE` tracks
played state reliably (0 played, 1 in progress, 2 unplayed). The database
has no episode length (no `ZDURATION` on macOS 27.2), so `PodcastDurations`
reads each downloaded file's length with AVFoundation's quick estimate
(`AVURLAsset.load(.duration)`, 8 files at a time) for the Length column
(#110); an unreadable file is 0 and shows no length. A file with no row is left out; video and protected
(`ZDRMKEYURI`) episodes are listed but can't sync. `SyncCoordinator.prepare`
reads it fresh at each sync and calls `PodcastPlanner.plan`; on a read error
it sets `PodcastPlan.note` and plans no podcast changes. What's chosen
(`PodcastSelection`, #90) is the episodes `PodcastRule` covers in each
chosen show (when `autoCopy` is on) plus hand-ticked `episodeIDs`. A rule
like "3 most recent" needs the show's other episodes, so everything goes
through `chosenIDs(in:)` / `episodes(from:)` / `skipped(from:)`, never one
episode alone: the planner, `CapacityEstimate`, `PodcastMarks` and the tab.
The rule counts only copyable episodes (`canSync`); undated ones count as
oldest. Old settings decode `unplayedOnly` into the rule (`.allUnplayed` or
`.all`). Removals (episode no longer downloaded; `notTicked`: not ticked by
hand and its show isn't ticked, since the manifest doesn't record whether an
episode came by hand or by rule, #112; `autoCopyOff`; `notCovered` by the
rule; podcasts off) need Remove Them, like songs; auto-sync stops for
review.

### Adding a profile

1. Add a case to `FirmwareKind` (with `displayName` and `profile`).
2. Add a `static let` profile in the `DeviceProfile` extension; reuse
   `sharedReservedRootNames` / `sharedReservedAnywhereNames` and add anything
   the new firmware creates.
3. If its playlists differ, create a new `PlaylistFormat` value.
4. Add the profile to `ReservedItemTests.profiles` in
   `Tests/Q2SyncCoreTests/DeviceTests.swift` so the reserved-item tests run
   against it, and run `swift test`.
5. Document what was verified in `docs/DEVICE_CHECKS.md`.

---

## 5. Safety design

Defense in depth: several independent layers, each enough on its own.

### Layer 1 — App Sandbox (`Config/Q2Sync.entitlements`)

| Entitlement | Why |
| --- | --- |
| `app-sandbox` | Turns the sandbox on. |
| `assets.music.read-only` | **Read-only** access to `~/Music` for ITLibrary and copying. There is deliberately no read-write variant. |
| `files.user-selected.read-write` + `files.bookmarks.app-scope` | Write access to the card you choose once in an Open panel, remembered with a security-scoped bookmark; the same for a Q2 Pod backup folder you choose instead of the default. Apple Books' folder (audiobooks) and the Podcasts app's group container are allowed the same way, each with a **read-only** bookmark (`App/BooksAccess.swift`, `App/PodcastsAccess.swift`). |
| `personal-information.photos-library` | Reading the Photos library with PhotoKit, after macOS's own prompt (`NSPhotoLibraryUsageDescription`). macOS grants read-write; Q2 Sync never calls `performChanges` (`App/PhotosAccess.swift`). |
| `files.user-selected.executable` | Stops macOS adding `com.apple.quarantine` to files written to the card (exFAT would store it in `._` companion files that players list as broken songs). |
| `files.downloads.read-write` | "Move to Mac" into `~/Downloads/Q2 Recovered`; Q2 Pod data backups into `~/Downloads/Q2 Sync Backups` (the default backup folder). |
| `network.client` | The check for new Q2 Sync releases, the optional GitHub firmware check, and Q2 Pod firmware downloads you start (GitHub). |

### Layer 2 — The single PathGuard

Every card change goes through `CardFileSystem`, which calls `PathGuard.check`
first. It resolves symlinks and `..` and refuses anything:

- **(a)** not strictly inside the confirmed card root (the root itself
  included);
- **(b)** on a volume that isn't the confirmed card (wrong UUID, startup disk,
  internal fixed disk, non-removable, non-FAT). Re-checked on **every** call;
- **(c)** under `~/Music` (the real one, not the sandbox container) or the
  Apple Music media folder;
- **(d)** on the reserved-items list.

Plus: normal sync operations only inside `Music/`, `.q2sync/` and
`_explaylist_data/` (only `.m3u` files directly inside); deleting elsewhere
needs `.deleteConfirmedByUser`. The narrow exceptions are
`checkAppleDoubleCompanion`, which allows deleting the `._` companion of a song
Q2 Sync manages, and `Audiobooks/<book>/<audio file>`,
`Podcasts/<show>/<audio file>` and `Photos/[<album>/]<image>` on Q2 Pod,
plus exactly `cover.jpg` directly in a book or show folder (#81, #82)
(see §4).

Copy-back has its own guard (`RecoveryCopier.checkDestination`): only inside the
staging folder, never inside `~/Music` or the media folder, never overwriting.

### Layer 3 — Sync rules

- Source files are opened read-only (`FileHandle(forReadingFrom:)`).
- Copies: temp file in `.q2sync/tmp` → flush → size check → keep dates → atomic
  rename.
- Accented names: macOS's exFAT driver finds a name in either Unicode form
  but deletes or renames it only in the form it was stored in. So every
  `unlink`, `rmdir` and rename source goes through
  `CardFileSystem.inEitherNameForm`: composed (NFC) first, then decomposed
  (NFD) on `ENOENT` (#147). `ExFATNameTests` checks this on a real exFAT disk
  image made with `hdiutil` (skipped if it can't be made); APFS ignores the
  form, so a temp folder can't show it.
- The sync log's `ERROR` lines end with `SyncExecutor.errorChain`: the error's
  domain and code, then each `NSUnderlyingError`'s.
- "Mac looks empty" guard before planning; a damaged manifest stops planning.
- A card's first sync is never applied automatically.
- Nothing is removed unless you tick it. Removals delete (there's no card
  trash: removed songs are still in the library). Card-only "Move to Mac"
  deletes only after its copy on the Mac is made and size-checked.
- Removing more than 20% of the card's songs needs an extra confirmation, checked
  in the UI and again by the executor.
- Files Q2 Sync didn't put on the card are never overwritten and never removed
  unless you choose so per file; songs gone from your library are offered
  (with "Move to Mac") rather than removed.
- Auto-sync never removes or ejects, and stops for anything needing review.

### Development safety

Tests use temp folders and `FixtureLibrarySource` only. `PathGuard` takes an
injectable `homeMusicFolder` so tests never touch the real `~/Music`. The app
never reads the library at app launch; it reads it when the window first shows
(after the first-launch notice) and when the Q2 connects.

---

## 6. Build, run and test

**Requirements:** a Mac with Apple silicon and macOS 15 (Sequoia) or later to run; Xcode 27.2 or later to build.

**Run the app:** open `Q2-Sync.xcodeproj` in Xcode, select the **Q2-Sync**
scheme and **My Mac**, press ⌘R.

**Install in /Applications:** `Scripts/install.sh` quits a running copy,
builds the Release configuration into `build/Release-DerivedData`, and
replaces `/Applications/Q2 Sync.app`. Use the installed copy day to day (for
auto-sync and Open at login), and avoid running a Debug copy from Xcode at the
same time, as both share the same bundle identifier.

**App icon:** drawn in code by `Scripts/make-app-icon.swift`;
`Scripts/make-app-icon.sh` regenerates every size in
`Q2-Sync/Assets.xcassets/AppIcon.appiconset`.

**Build from Terminal:**

```bash
xcodebuild -project Q2-Sync.xcodeproj -scheme Q2-Sync -configuration Debug -derivedDataPath build/DerivedData build
```

**Run the unit tests** (Core only, about 250 tests, under a second):

```bash
swift test
```

**Signing:** the project signs locally ("Sign to Run Locally",
`CODE_SIGN_IDENTITY = -`). With local signing, macOS may ask again for Apple
Music access after each rebuild, and the login item may need approval. The
Hardened Runtime is already on.

**Releasing:** `Scripts/release.sh` builds the Release configuration signed
with your **Developer ID Application** certificate (your Team ID is passed as
`TEAM_ID`, never stored in the project), has Apple notarize it with
`notarytool`, staples the ticket, and writes `build/release/Q2-Sync-<version>.zip`
and a `.sha256` checksum. The script's header lists the one-time setup
(certificate, and a `notarytool store-credentials` profile). A Developer ID
signature shows the account holder's name, and keeping the same Team ID across
releases keeps the app's identity stable, so users aren't asked to grant
access to the Music library and the card again. Steps for a release: bump
`MARKETING_VERSION`, commit, run the script, tag (`git tag v<version>`), push
the tag, and attach the zip and checksum to a GitHub release. The tag must
match `MARKETING_VERSION`: running apps compare the latest release's tag with
their own version, so a tag ahead of it keeps offering the update to people
who already have it. Marking the release as a pre-release keeps it from being
offered.

**Project file:** Xcode 27 stores the project as `Q2-Sync.xcodeproj/project.xcproj`
(JSON-style). The app target compiles the whole `Q2-Sync/` folder, so new files
there are picked up automatically.

**Testing with real hardware:** use a throwaway Music library (hold **Option**
while opening Music → **New Library…**) and a spare card. See
`docs/DEVICE_CHECKS.md` for what to verify on a real Q2.

---

## 7. Where logs, settings and data live

Paths on the Mac are inside the app's sandbox container,
`~/Library/Containers/io.github.q2sync.Q2Sync/Data/`:

| What | Where |
| --- | --- |
| Known devices, selections, auto-sync mode, bookmarks | `Library/Application Support/Q2 Sync/devices.json` |
| Each Q2's last known contents (song IDs, dates) for the library browser | `Library/Application Support/Q2 Sync/Card Contents/<volume UUID>.json` |
| Photos' original file names and types, so the library reads fast | `Library/Application Support/Q2 Sync/Photo Names.json` |
| Sync logs | `Library/Application Support/Q2 Sync/Logs/` (General tab → Card → **Show Logs in Finder**) |
| Preferences | `Library/Preferences/io.github.q2sync.Q2Sync.plist`: `acknowledgedLibraryNotice`, `showMenuBarCloseNotice`, `checkFirmwareUpdates`, `latestFirmwareRelease`, `lastFirmwareCheck`, `notifiedFirmwareRelease`, `checkForAppUpdates`, `skippedAppRelease` |
| Copied-back music | `~/Downloads/Q2 Recovered/` with `RECOVERED.txt` |
| Q2 Pod data backups | `<backup folder>/<card> <date>/` (default `~/Downloads/Q2 Sync Backups`; a chosen folder's bookmark is `podBackupsFolderBookmark` in UserDefaults) with `backup.json` and `About this backup.txt` |
| Firmware downloads | a temporary folder, deleted after copying to the card |
| Diagnostics | Console.app, subsystem `io.github.q2sync.Q2Sync` (counts only, no song names or paths) |

On the card:

| What | Where |
| --- | --- |
| Synced music | `Music/<Album Artist>/<Album>/<disc-track> <Title>.<ext>` |
| Playlists | `_explaylist_data/<Name>.m3u` |
| Manifest | `.q2sync/manifest.json`: managed songs (`entries`), playlist files (`playlistFiles`), playlist fingerprints for quick imports (`playlistDigests`), Q2 Sync's album covers (`albumCovers`) |
| Album covers (optional) | `Music/<Album Artist>/<Album>/cover.jpg` |
| Book and show covers (optional, Q2 Pod) | `Audiobooks/<Book>/cover.jpg`, `Podcasts/<Show>/cover.jpg` |
| Firmware waiting to install | `update.tar` at the card root |
| Temp files | `.q2sync/tmp/` (cleaned every sync) |

---

## 8. Troubleshooting

| Symptom | Cause and fix |
| --- | --- |
| "Couldn't open your Apple Music library" | Allow Q2 Sync in System Settings › Privacy & Security › Media & Apple Music. With local signing this may reset after rebuilding. |
| "Library appears to have no songs" / "media folder isn't available" | The "Mac looks empty" guard: connect the external music drive, or check the right library is open in Music. |
| Card never shows up | It must be exFAT/FAT, removable, with a UUID. Check Disk Utility. If you clicked **Not My Q2**, use Settings (⌘,) → **Ask Again About “Not My Q2” Drives**. |
| "no longer has permission to use this card" | General tab → **Grant Access…**, select the card root. |
| "The selected music doesn't fit" | Deselect music, or allow removals in the preview. The app keeps 200 MB free. |
| "record of this card is damaged" | `.q2sync/manifest.json` is corrupt. Delete it; the next sync re-adopts identical files and copies the rest. |
| `._` files on the card | Made by macOS (Finder copies or quarantine). Q2 Sync removes them next to its own songs; for others run `dot_clean -m /Volumes/<card>/Music`. |
| Songs don't appear on the Q2 | On the Q2, run Update Library (see the result sheet's steps). |
| Playlists don't import | Check `_explaylist_data/` on the card and the format notes in `docs/DEVICE_CHECKS.md`. |
| Auto-sync doesn't start | Q2 Sync must be running (menu bar), the Q2's setting must be **Ask** or **Sync Automatically**, and notifications allowed. |
| Firmware check fails | Needs internet; GitHub rate-limits anonymous requests (60/hour). Try later. |
| Tests fail on a fresh clone | Run `swift test` from the repository root (where `Package.swift` is). |

## Performance notes

- **Library groupings** (artists, albums, genres, playlists) and the
  library's song order are worked out once per `LibrarySnapshot`
  (`memoized`), off the main thread right after a read
  (`SelectionResolver.prepare`).
- **Music tab:** `MusicTabCache` keeps the resolved selection and the
  capacity estimate until the selection, library or card changes; the
  ticked set is built once per redraw.
- **Selection saves** are debounced (0.5 s after the last click);
  `DeviceMonitor.flushPendingSave()` saves at once before a sync, on
  disconnect and when the app quits.
- **The card's manifest** is read in the background (`reloadManifest`),
  and a read that finishes after the card changed is dropped.
- **Library browser and Music tab:** the lists are `NSTableView`s with
  plain cells (`GroupTableView`, `TrackTableView`, `MediaTableView` for
  books, episodes and photos, and the Q2 tabs'
  `ChecklistTableView`): a screenful of reused cells however
  long the list, instead of a hosted SwiftUI view per cell (a sample of a
  5-second hang showed all of it tearing those down). Data changes redraw
  rows in place; only a different list reloads. The marks' task key holds
  the card record's identity, not its song IDs, and `GroupRow` compares
  only what it shows.
- **Card scans:** one whole-card listing per plan, plus one listing each of `Audiobooks/` and `Podcasts/` (reserved roots), shared by their planners and the folder covers; `ReservedItemRules`
  keeps its lowercased name sets from `init`, as it's checked per file.
- **Sync:** the manifest is saved every 30 s (not every 25 songs), and each
  album cover is made inside its own autorelease pool.

