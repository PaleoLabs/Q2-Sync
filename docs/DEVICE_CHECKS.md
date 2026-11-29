# Checks to Do on a Real Q2

**Status:** sections 1–7 were run on a real Q2 with **Q2 Pod** firmware for
v0.1.0, and most pass. **Not yet tested on a device:** backing up and
restoring Q2 Pod's data (section 6), the audiobook, podcast, photo and cover
checks (sections 8–11), and everything on **Shanling stock** firmware.

Some of Q2 Sync's firmware details come from documentation (Shanling's Quick
Start Guide and Q2 Pod's docs and user guide, release 1.8.5) rather than from a
device. The items below still need confirming on a real Q2, especially on
**stock** firmware. Work through them once for **Q2 Pod** and once for
**stock**, then update the matching `DeviceProfile` in
`Q2-Sync/Core/Device/DeviceProfile.swift`. Reports are welcome: see
[CONTRIBUTING](../CONTRIBUTING.md).

## 1. Songs scan and play

1. Sync a few albums, eject, unplug.
2. On the Q2: Library → Update Library → Scan music now (stock: Local Songs →
   Update Library → Scan music now).
3. Check:
   - [ ] Albums, artists and track order look right (tags, not folder names).
   - [ ] Multi-disc albums show as one album.
   - [ ] Album art shows.
   - [ ] Names with accents or non-English characters display correctly.
   - [ ] No “._” or broken entries appear.

## 2. Playlist format

The current guess (`PlaylistFormat.documentedQ2Format`):

| Setting | Current value |
| --- | --- |
| Folder | `_explaylist_data/` at the card root |
| Extension | `.m3u` |
| Encoding | UTF-8, no byte-order mark |
| Line endings | CRLF |
| Header lines | `#EXTM3U`, and `#EXTINF:<seconds>,<Artist> - <Title>` per song |
| Paths | `/mnt/mmc/Music/<Artist>/<Album>/<file>` |

**Confirmed on Q2 Pod 1.8.9 (2026-11-21):** all 32 of Q2 Sync's playlists,
some with thousands of songs, imported with no problems.

What the Q2 itself writes when it exports a playlist (for comparison): UTF-8,
CRLF, no `#EXTM3U` or `#EXTINF` lines, and Windows-style paths such as
`A:\Music\Artist\Album\01 Song.mp3`. Both styles import. Q2 Sync keeps
its own style (with song info), by choice. Export writes
`_explaylist_data/<playlist name>.m3u`, replacing a file with that name,
including one of Q2 Sync's (the next sync rewrites it).

- [ ] Stock firmware: Q2 Sync's playlists import the same way.

## 3. Menu wording

- [ ] Stock firmware: the exact menu path for importing playlists (the
      reminder currently says “open Playlists and choose Import”).
- [ ] Where each firmware shows its version (Q2 Pod: System settings → About,
      “CFW. Version”).

## 4. USB connection

- [ ] With the quick-access switch on **USB Storage**, the card mounts on the
      Mac and Q2 Sync recognizes it as the same card as in a card reader (same
      volume ID).
- [ ] Eject from Q2 Sync works while the Q2 is connected.

## 5. Telling the firmware apart over USB

Neither firmware records its version on the card, so the only other way to
tell them apart is what the Q2 reports over USB (USB Storage mode).

Stock **V1.36**, read 2026-11-21 with `system_profiler SPUSBHostDataType`
and `ioreg`:

| Field | Value |
| --- | --- |
| USB vendor / product ID | `0x0525` / `0xa4a5` (Linux USB storage gadget) |
| USB manufacturer / product | `ingenic` / `composite-storage` |
| USB serial number | `ingenic-storage` |
| USB product version (`bcdDevice`) | `0x0100` |
| SCSI vendor / product / revision | `Linux` / `File-Stor Gadget` / `0510` |

- [ ] Read the same fields on Q2 Pod. If any differ, Q2 Sync can detect the
      firmware on connect. Q2 Pod's docs say its kernel is byte-identical to
      stock (both firmware files carry the same kernel checksum), so they're
      expected to match.
- [x] Q2 Sync's device header says **Connected by USB** for the Q2 on a
      cable (confirmed on Q2 Pod, 2026-11-21).
- [ ] It says **In a card reader** for the card in a reader.

## 6. Q2 Pod data on the card

- [ ] After rating a song, scrobbling and saving a radio favorite on the
      Q2, `.ratings.tsv`, `.scrobbler.log`, `.scrobble.ini` and
      `Radio/favorites.m3u` appear on the card (paths from Q2 Pod's docs).
- [ ] After **Restore…** onto a fresh card and a restart, Q2 Pod shows the
      restored ratings, favorites and EQ presets.

- [ ] Stock firmware: whether its album grid (Album Wall) needs anything
      to show new `cover.jpg` files beyond the library scan. If so, add the
      steps to the stock profile's `coverRefreshSteps`.

## 7. Installing firmware

- [ ] Stock firmware: the menu is **System Setting → System Update → TF card
      update** (the wording is assumed from Q2 Pod's docs, which reuse stock's
      System Update page).
- [ ] After a TF card update, is `update.tar` still on the card? (Q2 Pod's
      docs suggest it stays.) Q2 Sync offers to remove it when you confirm
      the update finished.
- [ ] Stock → Q2 Pod and Q2 Pod → stock both work with the file Q2 Sync
      copied.

## 8. Audiobooks (Q2 Pod)

1. Tick a few books on the Audiobooks tab, including one with chapters, sync,
   eject, then update the library on the Q2.
2. Check:
   - [ ] Each book shows under Library › Audiobooks, with its chapters.
   - [ ] Q2 Pod keeps your place in a book after you stop and come back.
   - [ ] A long `.m4b` (over 10 hours, under 2 GB) plays and seeks.

## 9. Podcasts (Q2 Pod)

1. Tick a show and some episodes on the Podcasts tab, sync, eject, update the
   library.
2. Check:
   - [ ] Each show shows under Library › Podcasts, with its episodes, and
         none of them appear among the music albums and artists (Q2 Pod
         1.3.0 or later).
   - [ ] An episode stopped after its first 30 seconds resumes where it
         stopped.

## 10. Photos (Q2 Pod)

1. Sync **All photos and albums**, including an album with more than 500
   photos, eject, then open Photos on the Q2.
2. Check:
   - [ ] Each album shows as its own folder, and All Photos shows everything.
   - [ ] Every copied photo opens and is the right way up (they're sized for
         the Q2's screen, so none is over 6 MB or 4096 pixels).
   - [ ] An album stops at 500 photos, as the sync preview warns.
   - [ ] With more than 200 albums, which ones Q2 Pod shows.
   - [ ] With less than 16 MB free on the card, what Photos does.

## 11. Covers

- [ ] Q2 Pod shows each audiobook's and show's `cover.jpg` in its folder list
      and on Now Playing.
- [ ] A cover that hasn't changed isn't written again on the next sync (its
      file date stays the same).
