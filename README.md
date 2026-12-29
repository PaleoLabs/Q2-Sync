<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/logo-dark.png">
    <img src="docs/images/logo-light.png" alt="Q2 Sync" width="360">
  </picture>
</p>

> [!NOTE]
> **Q2 Sync is no longer developed.** [QueueSync](https://github.com/PaleoLabs/QueueSync/releases)
> replaces it: free, open source, and for more players. Q2 Sync keeps working,
> and installing QueueSync doesn't change it. To switch, your card has to be
> erased and synced fresh, once, but you can import what you had selected:
> [here's how](https://github.com/PaleoLabs/QueueSync/blob/main/docs/USER_GUIDE.md#coming-from-q2-sync).

<p align="center">
  <b>Sync the music, audiobooks, podcasts and photos on your Mac to a Shanling Q2, the way Finder syncs an iPod.</b>
</p>

<p align="center">
  Your own music files, not Apple Music subscription songs · Audiobooks, podcasts and photos with Q2 Pod 1.3.0 or later
</p>

<p align="center">
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-0A54DB?logo=apple&logoColor=white">
  <img alt="Swift 6.2" src="https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white">
  <img alt="SwiftUI" src="https://img.shields.io/badge/UI-SwiftUI-0A84FF">
  <a href="LICENSE"><img alt="License: GPL v3" src="https://img.shields.io/badge/license-GPLv3-34C759"></a>
</p>

<p align="center">
  <img src="docs/images/sync-preview.png" alt="Q2 Sync's Ready to Sync preview, with the songs, audiobooks, podcast episodes and photos it will add and remove" width="880">
</p>

> [!IMPORTANT]
> **Q2 Sync copies music files you own, not the Apple Music subscription.**
> It syncs songs stored as **local, DRM-free files** in the Music app's
> library: music you've ripped from CDs, bought from the iTunes Store
> (DRM-free since 2009), downloaded from Bandcamp or elsewhere, or added
> yourself, in formats like MP3, AAC, Apple Lossless (ALAC), WAV and AIFF.
> Songs from an **Apple Music subscription can't be synced**, even when
> they're downloaded for offline listening: Apple protects them with DRM
> so they only play inside Apple's apps. Songs that are only in iCloud
> (not downloaded to your Mac) are skipped too. Q2 Sync lists all of these
> under "can't be synced" so you always know what's left out.

---

Remember plugging in an iPod? It showed up in the sidebar, you ticked the
music you wanted, clicked **Sync**, and that was it. Everything just stayed
up to date.

The Shanling Q2 is a wonderful little player, but on a Mac it's just a drive.
No sidebar, no sync, no playlists. **Q2 Sync brings that iPod experience back** for
the music collection you keep in the Music app. Your Q2 appears in its own
window the moment you plug it in, or when you open Q2 Sync with it plugged in. Choose your artists, albums, genres and
playlists, preview exactly what will change, and
click Sync. Next time, only what's new is copied.

Plenty of us still keep a carefully built library in the Music app, the one
place that syncs to an iPhone, an iPod, and everything else. Moving to
another player shouldn't mean giving that up. Q2 Sync treats your Music
library as the source of truth and keeps your Q2 matching it, so the Q2
simply becomes one more device your library syncs to.

It's a native Mac app built with SwiftUI, and it's built to feel like part of
macOS: a sidebar and detail layout, SF Symbols, a menu bar item, notifications,
and light and dark mode.

## Highlights

### 🎵 Pick your music, the familiar way
Sync your **entire library** of local music files, or tick exactly the **artists, albums, genres and
playlists** you want. Add a new album by an artist you've ticked, and it
syncs on its own. **⌘**-click a checkbox to tick or untick a whole list, and
click a column header to sort it. As in
Finder, your changes wait for **Apply** (or **Revert**), and you can untick
**Sync music** to sync only audiobooks.

### 📚 Audiobooks from Apple Books
On Q2 Pod, sync **all your audiobooks or just the authors and books you
tick** from Apple Books, like Finder does for an iPod (a ticked author's new
books come too). Each book gets its own folder in
`Audiobooks`, where Q2 Pod remembers your place and shows chapters. Protected
(DRM) books are listed but can't be ticked. Browse them in the sidebar's
**Audiobooks › Books** section, by author like the Music browser, which
shows each book's length, size and whether it's on your Q2, with search and
**Book Info** (**⌘I**). Needs Q2 Pod
1.3.0 or later.

### 🎙️ Podcasts from the Podcasts app
On Q2 Pod, sync the episodes the **Podcasts** app has downloaded, like Finder:
**Automatically copy** [**3 most recent** / **all unplayed** / …] **episodes
of** [**all podcasts** / **selected podcasts**], with a **Shows** | **Episodes**
bar to tick shows and single episodes by hand. Episodes
go in `Podcasts/<show>`, where Q2 Pod lists them under Library › Podcasts and
remembers your place. Q2 Sync only reads the Podcasts app, and leaves episodes
the q2-podcasts card app downloaded alone. Browse them in the sidebar's
**Podcasts › Episodes** section, shows on the left and their episodes on the
right, with **Episode Info** (**⌘I**). Needs Q2 Pod
1.3.0 or later.

### 🖼️ Photos from your Photos library
On Q2 Pod, sync **all photos and albums or just the albums you tick**, like
Finder does for an iPod (the albums listed in the same order as the Photos
browser, under **Media Types** and **My Albums** headings), with **Only
favorites** and recent photos. Each album becomes a folder in `Photos`,
copied as JPEGs sized for the Q2's screen without location data. Q2 Sync
only reads your library. Browse it in the sidebar's **Photos › Albums**
section, albums on the left and their photos on the right like the Music
browser, with **Photo Info** (**⌘I**). Needs Q2 Pod 1.3.0 or later.

### 🔎 Browse your library against your Q2
The **Music Library** browser marks what's on your Q2, what the next sync adds
and what can't be copied, even with the Q2 unplugged. Search it by artist,
album, genre, playlist or song (**⌘F**), and sort any list by its columns,
so what's on your Q2 or coming next sync is grouped together. Double-click a song or press **⌘I** to
open or close **Song Info**: its artwork, tags, file details and plays, with
**Show in Finder**. Old MP3 tags that Q2 Pod before 1.9.9 and stock firmware
can't read (ID3v2.2, which make songs show as Unknown Artist) are flagged,
with how to fix them.

### 👀 See every change before it happens
The **Ready to Sync** preview lists every song, audiobook, podcast episode and photo that will be
added, updated, renamed or removed, and how much space is left afterwards.
Nothing changes until you click **Sync** on it, and nothing is removed unless
you tick **Remove Them** (the button then reads **Sync and Remove**).

### ⚡️ Fast, incremental syncs
Only new or changed songs are copied. Retag a song in Apple Music and it's
renamed on the card instead of copied again. A **time remaining** estimate
keeps you posted.

### 📋 Playlists that actually make it
Regular playlists, smart playlists and Genius playlists are written for the
Q2's **Library → Playlists → Import**. By default every playlist stays in the
import folder, so none can miss an Import. If Import is slow for you, turn on
**Only put new or changed playlists in the import folder**: the sync window
then asks whether you imported the last batch before taking any out.

### 📊 A capacity bar you'll recognize
Music, files not from Q2 Sync, what this sync adds, and free space, all at a
glance, with a warning when your selection won't fit.

### 🔌 Plug in and forget
**Auto-sync** when your Q2 connects (or ask first), notifications when it's
done (with Eject and Verify Card) or needs your decision (without stealing
focus from the app you're in) and when you eject with the window out of
sight, a menu bar item (the Dock icon hides while the window is
closed), **Sync Now** and **Eject** in the Dock menu, and an option to open at
login (in Settings, and suggested when you turn on auto-sync).

### 👋 Easy to start
A **Connect Your Q2** page walks you through USB Storage mode, and music you
already copied to the card by hand is recognized instead of copied twice.

### 🖼️ Covers
A `cover.jpg` in each album folder (on by default), made from Apple Music's
artwork, so the Q2 shows covers even for songs without embedded art. On Q2
Pod, audiobook and podcast folders get one too: from the picture in the
audiobook's file, and from the show's artwork the Podcasts app already has
on your Mac. Turn it off and they're removed again. Your own cover files are
never touched.

### 🛠️ Firmware, handled
Install, update or switch between **[Q2 Pod](https://github.com/DiamondBond/q2-pod)**
custom firmware and Shanling's stock firmware. Q2 Sync downloads the latest
Q2 Pod from GitHub (and checks GitHub's checksum); for stock, you download
Shanling's file and choose it. Either way Q2 Sync checks that it's genuine Q2
firmware, copies it to the card and walks you through the update on the Q2.
It keeps a copy of the stock firmware on your Mac, and when you set up a Q2
running Q2 Pod or install Q2 Pod it offers to save one, so you can always go
back. After a switch to stock, it says how much of Q2 Pod's audiobooks,
podcasts and photos is still on the card, and where, so you can delete them in
Finder or keep them for switching back.

### 🧰 Card tools
**Verify Card** compares every song with your Mac's copy, byte for byte, and
re-copies anything damaged. **Back up and restore Q2 Pod's data** (ratings,
unsent scrobbles, EQ presets, radio favorites and settings). *Backup and
restore are covered by unit tests but haven't been tested on a real Q2 yet, so
treat them as experimental and report anything odd.* Music that's only
on the card is never removed without asking: keep it, move it back to
your Mac, or delete it.

## A closer look

![The Music Library browser, with the sidebar, an On Q2 column and the Song Info panel](docs/images/library-browse.png)

<p align="center"><em>Browse your library against your Q2, with Song Info for any song</em></p>

![The Books browser in the sidebar's Audiobooks section, with each book's status on the Q2 and the Book Info panel](docs/images/books-browser.png)

<p align="center"><em>Browse your audiobooks, with Book Info for any book</em></p>

| | |
| --- | --- |
| ![The Q2 page's Music tab with a chosen artist, the capacity bar and Revert and Apply](docs/images/device-music.png) | ![The Q2 page's Audiobooks tab with chosen authors and a book that can't be synced](docs/images/device-audiobooks.png) |
| *Choose artists, albums, genres and playlists, then Apply* | *Pick audiobooks from Apple Books* |
| ![The Q2 page's Photos tab with chosen albums and media types](docs/images/device-photos.png) | ![The sidebar's Episodes browser, with each episode's status on the Q2 and the Episode Info panel](docs/images/episodes-browser.png) |
| *Pick photo albums, copied sized for the Q2's screen* | *Browse your podcast episodes against your Q2* |
| ![Sync Complete window with the steps to follow on the Q2](docs/images/sync-complete.png) | ![The General tab's firmware section with a Q2 Pod update available](docs/images/firmware-settings.png) |
| *Clear next steps after every sync* | *Firmware updates and switching* |
| ![Q2 Sync settings](docs/images/app-settings.png) | |
| *Menu bar item and open at login* | |

## Safe by design

Q2 Sync was built so that the worst thing that can go wrong is a bad sync to
the card, which you fix by syncing again.

- **Read-only toward Apple Music.** The library is read with Apple's
  `iTunesLibrary` framework, which can't change it. The App Sandbox gives the
  app **read-only** access to `~/Music`, so macOS itself blocks any write
  there. Song files are opened read-only. Apple Books' folder and the
  Podcasts app's folder, which you allow once to sync audiobooks and
  podcasts, are also read-only.
- **Photos is only read.** macOS only offers apps read-and-write access to
  the Photos library, but Q2 Sync only reads it: it never asks Photos to
  change, add or delete anything.
- **One path guard.** Every change on the card passes a single checker that
  refuses anything outside the confirmed card, on the wrong or an internal
  disk, inside your Music folder, or on the list of firmware files. It has
  two narrow exceptions, each used only when you ask: `update.tar` at the
  card root (Install Firmware), and the fixed list of Q2 Pod's data files
  (Restore Q2 Pod Data).
- **Your card is recognized by its unique ID**, which you confirm once, so
  another drive is never mistaken for it.
- **"Mac looks empty" guard.** If the library can't be read or your music drive
  is disconnected, the sync stops before touching the card. Apple Books and
  the Podcasts app have the same kind of check, and so does Photos: if one
  can't be trusted, its audiobooks, episodes or photos on the card are left
  as they are.
- **Firmware only when you ask.** Firmware is downloaded only when you click
  Install or Update, and checked before and after it's copied to the card.
  Q2 Sync never flashes the Q2 itself: the Q2's own updater does that when
  you choose **TF card update**.
- **Nothing is removed without asking.** Removals are off by default, and
  removing more than 20% needs extra confirmation. Music that's only on the
  card can be moved to your Mac before it leaves the card.
- **Private.** The only network access is to check GitHub for a new release
  of QueueSync (you can turn that off in Settings) and for Q2 Pod firmware
  (GitHub). Nothing about you or your
  library is ever sent anywhere.
- **Keep a backup of your Mac.** Q2 Sync can back up Q2 Pod's data on the
  card, but it doesn't back up your Mac: please use Time Machine or another
  backup, as always.

## Requirements

- A Mac with Apple silicon, running macOS 15 (Sequoia) or later
- Xcode 27.2 or later (to build)
- A Shanling Q2 with a microSD card formatted **exFAT** or **FAT32** as one
  volume on a Master Boot Record partition table, set to
  **USB Storage** in its quick-access menu (or the card in a card reader)
- Music stored as **local, DRM-free files** in the Music app (MP3, AAC,
  Apple Lossless, WAV, AIFF). Apple Music subscription songs (DRM-protected,
  even when downloaded), older protected iTunes Store purchases, and songs
  only in iCloud are listed but can't be copied. Files are copied as they
  are, without converting.
- For audiobooks, podcasts and photos: **Q2 Pod** firmware, version
  **1.3.0 or later** (the latest is recommended)
- For audiobooks: books **downloaded** in Apple Books that aren't protected
  (DRM), such as `.m4b` files you added yourself. Most audiobooks bought in
  the Apple Books store are protected.
- For podcasts: episodes **downloaded** in the Podcasts app
- For photos: your **Photos** library, which macOS asks you to allow once

## Install

**Download:** get the latest `Q2-Sync-<version>.zip` from
[Releases](https://github.com/PaleoLabs/Q2-Sync/releases), unzip it and drag
**Q2 Sync** to your Applications folder. It's signed and notarized by Apple.
Each release lists a SHA-256 checksum to check the download against.
What changed in each build is in [CHANGELOG.md](CHANGELOG.md).

**Updating:** this is the last version of Q2 Sync. It tells you when a new
release of [QueueSync](https://github.com/PaleoLabs/QueueSync/releases), its
replacement, is out (or choose **Q2 Sync › Check for Updates…**), until
QueueSync is installed.

**Or build it yourself:**

1. Clone this repository.
2. In Terminal, from the repository folder, run:

   ```bash
   Scripts/install.sh
   ```

   It builds the Release version and installs **Q2 Sync** in your
   Applications folder (replacing an older copy). Run it again after updating
   the code.
   **Q2 Sync › About Q2 Sync** shows which build you have, e.g.
   `Version 0.1 (142 · 0e7d893)`: the build number counts git commits, and
   the hash says which one (`-dirty` means uncommitted changes). The script
   prints the same line when it finishes.

To work on the app instead, open `Q2-Sync.xcodeproj` in Xcode, select the
**Q2-Sync** scheme and **My Mac**, and press **⌘R**.

The project signs locally ("Sign to Run Locally"), which is enough to run it
on your own Mac. To share builds, set your Apple Developer team in the target's
**Signing & Capabilities**.

Run the unit tests from the repository root:

```bash
swift test
```

New to the app? Read the [User Guide](docs/USER_GUIDE.md), also in the app under
**Help › Q2 Sync Help**. Want to work on the code? Start with the
[Code Guide](docs/CODE_GUIDE.md) and [Contributing](CONTRIBUTING.md).

## Firmware compatibility

| | Q2 Pod (custom) | Shanling stock |
| --- | --- | --- |
| Syncing music | ✅ | ✅ |
| Audiobooks (`Audiobooks/`) | ✅ Library › Audiobooks, with chapters and your place | ❌ needs Q2 Pod |
| Podcasts (`Podcasts/`) | ✅ Library › Podcasts, with your place | ❌ needs Q2 Pod |
| Photos (`Photos/`) | ✅ Library › Photos | ❌ needs Q2 Pod |
| Playlists (`_explaylist_data/*.m3u`) | ✅ confirmed on Q2 Pod 1.8.9 | ✅ same folder, to verify on device |
| Album covers (`cover.jpg`, optional) | ✅ Cover Flow and Library (refresh Cover Flow after changes) | ✅ Now Playing and Album Wall (to verify on device) |
| Audiobook and podcast covers (`cover.jpg` in each book and show folder) | ✅ (to verify on device) | ❌ needs Q2 Pod |
| "Update the library on your Q2" steps | Library → Update Library → Scan music now | Local Songs → Update Library → Scan music now |
| Install / switch firmware | ✅ latest GitHub release (checksum-verified) | ✅ a file you download from Shanling, or the copy saved on your Mac |
| Firmware update notices | ✅ from GitHub releases | ❌ check Shanling's download page |

Audiobooks, podcasts and photos need **Q2 Pod 1.3.0 or later** (the latest is
recommended): 1.3.0 is the first release that keeps podcast episodes out of
the music albums and artists.

Firmware-specific behavior lives in one place, `DeviceProfile`, so other
firmware can be added. Some details were documented before a Q2 was available
for testing; see [docs/DEVICE_CHECKS.md](docs/DEVICE_CHECKS.md).

## Credits

- **[Q2 Pod](https://github.com/DiamondBond/q2-pod)** by DiamondBond (GPL-3.0):
  its README, `docs/internals.md`, `docs/discovery.md` and user guide are the
  source of the card layout, playlist folder and format, reserved items and
  library behavior Q2 Sync relies on. No Q2 Pod code is included.
- **Shanling** for the Q2 Quick Start Guide.
- **[iTunes Export](https://www.ericdaugherty.com/dev/itunesexport/)** by Eric
  Daugherty, used only as a reference for playlist-export edge cases. No code
  is borrowed or bundled (its repository doesn't state a license).

## License

Copyright © 2026 PaleoLabs and Q2 Sync contributors.

Q2 Sync is free software, released under the
[GNU General Public License v3.0](LICENSE). You can use, study, share and
improve it; if you distribute changed versions, they must stay open under the
same license. It comes with **no warranty**, to the extent permitted by law.
Contributions are welcome; see [CONTRIBUTING.md](CONTRIBUTING.md). Planned
features and known issues are in
[GitHub Issues](https://github.com/PaleoLabs/Q2-Sync/issues).

## Trademarks

Q2 Sync is an independent project, not affiliated with, endorsed or sponsored
by Shanling, Apple or the Q2 Pod project. Apple, Apple Music, Finder, iPod,
iTunes, Mac, macOS, SF Symbols and Time Machine are trademarks of Apple Inc.,
registered in the U.S. and other countries. Shanling and Q2 are trademarks of
their respective owner. All other names are the property of their respective
owners and are used only to describe compatibility.
