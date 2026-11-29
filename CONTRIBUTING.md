# Contributing to Q2 Sync

Thanks for your interest! Bug reports, device test results and pull requests
are all welcome.

## Reporting a bug

[Open a bug report](https://github.com/PaleoLabs/Q2-Sync/issues/new?template=bug_report.yml)
(also **Help › Report a Problem…** in the app). The form asks for:

- your macOS version and Q2 Sync version (**Q2 Sync › About Q2 Sync**),
- the Q2's firmware (Q2 Pod version or Shanling stock version),
- what you synced, what you expected, and what happened,
- the sync log, if there is one (**Help › Show Sync Logs**).

Please don't attach your music library, playlists or card contents. A few
example file names are enough, and remove anything personal from the log.

Security problems go privately, not in a public issue: see
[SECURITY.md](SECURITY.md).

## Ideas and plans

Planned features and known issues live in
[GitHub Issues](https://github.com/PaleoLabs/Q2-Sync/issues). Comment on
one you'd like to see, or
[suggest a feature](https://github.com/PaleoLabs/Q2-Sync/issues/new?template=feature_request.yml).
Each change that fixes an issue closes it from its commit.

## Testing on a real Q2

Some behavior, mostly on Shanling's stock firmware, still needs checking on a
device. [docs/DEVICE_CHECKS.md](docs/DEVICE_CHECKS.md) lists what's open;
reports of what you saw on your Q2 are very helpful.

## What's welcome

- **Bug fixes**, with a test that shows the bug where it can.
- **Firmware compatibility**: Q2 Pod and Shanling stock versions, and the
  details in `DeviceProfile` and `docs/DEVICE_CHECKS.md`.
- **Bigger features: open an issue first** and agree on it before writing
  code, so your work fits the app and nobody does it twice.

## License and sign-off

Q2 Sync is licensed under the [GNU GPL v3.0](LICENSE). Contributions are
licensed under the same terms, GPL-3.0. There's no CLA.

Every commit in a pull request carries a sign-off, the
[Developer Certificate of Origin](https://developercertificate.org): by
signing off, you confirm you have the right to submit the change under
GPL-3.0. Add it with `-s`:

```bash
git commit -s -m "Fix the playlist order on stock firmware"
```

This adds a line like `Signed-off-by: Your Name <you@example.com>`, using
your Git name and email. Forgot it? `git commit --amend -s` fixes the last
commit, and `git rebase --signoff main` fixes all of them on your branch.

## Pull requests

1. Read the [Code Guide](docs/CODE_GUIDE.md) first. It explains the layout,
   and the safety rules every change must keep:
   - never write to the Apple Music library or `~/Music`,
   - every change on the card goes through `PathGuard`,
   - `Q2-Sync/Core` stays free of SwiftUI so it can be unit tested.
2. Add or update tests in `Tests/Q2SyncCoreTests` and run `swift test`.
3. Unit tests must never touch the real Music library; use
   `FixtureLibrarySource`.
4. Keep user-facing wording plain and friendly, like the rest of the app.
5. Update the docs in the same pull request: the
   [README](README.md), the [User Guide](docs/USER_GUIDE.md), the
   [Code Guide](docs/CODE_GUIDE.md) and the [CHANGELOG](CHANGELOG.md)'s
   **Unreleased** section, wherever your change affects them.
6. Link the issue it fixes with "Closes #N" in the pull request.
7. Say whether you tested it on a real Q2, and with which firmware, or that
   it isn't tested on a device.

The pull request template has a checklist for all of this.
