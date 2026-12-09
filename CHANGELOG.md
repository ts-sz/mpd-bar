# Changelog

All notable changes to this project are documented here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.7.0] - 2026-12-09

### Added
- Real-time server push updates: MPD `idle` over TCP (with keepalive) and Mopidy WebSocket events (`/mopidy/ws`, including behind Cloudflare Access) update the menu bar badge, track title, and volume immediately when another client changes playback, falling back automatically to timed polling when push is unavailable.
- Multi-server profiles in `~/.config/mpd-bar/config.json` (`profiles` + `active_profile`, fully backwards-compatible with single-server configs): switch rooms or servers in one click from the top of the panel, the right-click **Server** submenu, Settings (**+ Add server**), or `mpdbar-probe profiles` / `mpdbar-probe profile NAME`.
- Instant config directory watcher (`DispatchSourceFileSystemObject`) so external edits to `config.json` or `mpdbar-probe use` apply in milliseconds without waiting for the next poll.
- Opt-in **Scroll menu bar icon for volume** (`scroll_volume` in `config.json` / Settings): two-finger scroll or mouse wheel over the radio icon steps volume smoothly with request coalescing.
- Opt-in **Media keys (`F7 / F8 / F9`)** and macOS Now Playing integration (`media_keys` in `config.json` / Settings), disabled by default so shared-room servers never hijack local media playback.
- Opt-in **Global shortcut** (`hotkey`, e.g. `"opt+cmd+m"`, via `Carbon` `RegisterEventHotKey`, requiring no Accessibility permission) to toggle the MPD Bar panel from any app or fullscreen space.
- `CODESIGN_IDENTITY` support in `scripts/bundle.sh` (hardened runtime + timestamp when signing with a Developer ID certificate for notarization).

## [0.6.0] - 2026-12-09

### Added
- Native macOS application bundle icon (`AppIcon.icns`), generated deterministically from CoreGraphics so Finder, Spotlight, Login Items, and Menu Bar System Settings display a proper squircle icon.
- Right-click (or Control-click) quick menu on the menu bar icon: Now Playing summary, Copy Now Playing, Play/Pause, Stop, Previous/Next station, Mute/Unmute, Stations submenu, Open Panel, Settings, and Quit.
- Station filter (`Command-F` or magnifying glass) and bounded scroll view for larger playlists, replacing the 60-station truncation cap.
- One-click **Copy Now Playing** button next to the active station / stream title, plus keyboard shortcuts (`Space` Play/Pause, `[` / `]` Previous/Next station, `M` Mute, `Command-,` Settings, `Command-R` Reload).
- Immediate status refresh when the Mac wakes from sleep (`NSWorkspace.didWakeNotification`).
- Settings warns when the app runs outside `/Applications` or `~/Applications` and offers a one-click **Install in Applications** action.
- Protocol and core test suite (`MPDBarTests`) runnable with Command Line Tools alone (no `XCTest` / full Xcode required), covering Mopidy JSON-RPC batch correlation, Cloudflare Access redirect detection, MPD framing and lossy UTF-8 decoding, config permissions (`0600`), and multi-scale icon rendering.

### Fixed
- `mpd-bar` from Homebrew now installs and keeps `MPDBar.app` synced inside `/Applications` (or `~/Applications`) instead of launching from the versioned Homebrew Cellar path, fixing **Open at login** (`SMAppService`) across upgrades and preventing macOS 27 / menu bar managers from hiding the icon.
- Launching `mpd-bar` (or opening MPD Bar from Spotlight, Finder, or Raycast) while already running now opens the panel immediately instead of exiting silently, with an automatic floating panel fallback if the menu bar item is occluded.
- Menu bar icons now ship exact `1x`, `2x`, and `3x` template representations on a symmetric `20x18` canvas with safe badge margins and optical glyph alignment, eliminating Retina downsampling blur and edge clipping.

## [0.5.1] - 2026-11-25

### Changed
- The volume moves 1 by 1: the -/+ buttons and the Up/Down arrow keys step by 1 (held down, they
  keep going), and the slider snaps to whole values.

## [0.5.0] - 2026-11-25

### Added
- Round **-** and **+** buttons on each side of the volume slider, 5 steps per click. Held down,
  they repeat (macOS 14+). The Up and Down arrow keys do the same while the panel is open. The
  number moves at once; the server gets one call when the clicks pause, not one per step.

- **Open at login** switch at the bottom of Settings, a standard macOS login item
  (System Settings > General > Login Items).
- A labelled **Quit** button at the bottom of the panel and of Settings, and Command-Q. Settings
  had no way to quit, and a broken config file opens Settings.

### Removed
- The Homebrew `service` block: MPD Bar is a menu bar app, not a background service, and
  `brew services` did not start it reliably. Coming from 0.4.x, remove the old service once
  (`launchctl bootout gui/$(id -u)/homebrew.mxcl.mpd-bar`, then delete
  `~/Library/LaunchAgents/homebrew.mxcl.mpd-bar.plist`).

### Fixed
- A second copy of the app (login item plus a manual launch, or a leftover brew service) exits at
  once instead of adding a second menu bar icon.
- Polls and actions now run one at a time, in click order. A poll sent before a click no longer
  lands after it and snaps the slider, the station or the mute back for a few seconds, and the
  last of several fast clicks always wins.
- Opening the panel restarts polling at once instead of waiting out the 30 s background sleep.
- A dead or sleeping server can no longer freeze the panel: Mopidy requests stop after 12 s at
  most (own URL session, no waiting for connectivity), MPD exchanges have a hard deadline even
  if the connection never calls back.
- MPD: one invalid UTF-8 byte in a tag no longer stalls every poll until the watchdog; a long
  answer is no longer decoded again on every chunk, and an oversized answer is refused.
- A wrong or empty playlist no longer refetches on every poll or shows "Loading..." forever; the
  error shows in the station area and is retried every 30 s.
- A playlist that lists the same stream twice no longer gives duplicate grid identities.
- A half-saved hand edit of the config file keeps the last good config instead of clearing the
  stations and forcing Settings open.
- Settings: a slower earlier Test, playlist list or station count can no longer overwrite a newer
  one.

### Changed
- CI, CodeQL and release jobs run on `macos-15`: GitHub retired the `macos-14` image. The app
  still targets macOS 13.
- An unchanged server no longer redraws the panel and the menu bar icon on every poll, and a
  slider drag redraws the volume row only.

## [0.4.0] - 2026-10-16

### Added
- The Settings panel now edits the config file in the app: a connection mode picker (Cloudflare
  Access, Mopidy direct, MPD) prefills the right shape, every field is editable, and **Save**
  writes the file (mode 600, atomic) and reloads it. The file stays the single source of truth.
- A playlist browser fetched from the server with the draft's own settings: searchable list,
  the selected playlist's track count, duplicates saved as their unambiguous URI.
- **Test** now checks the draft as typed, before saving.

## [0.3.2] - 2026-10-16

### Changed
- One menu bar icon for every state: the radio symbol, with a small badge for play, pause or
  mute, and no badge when stopped. It replaces the switch between two different symbols. The
  panel's now-playing tile uses the same icon.
- `mpdbar-probe render-icons DIR` writes the icons as PNG; CI publishes them as an artifact.

## [0.3.1] - 2026-10-16

### Fixed
- A muted Mopidy server showed **Playing** with no hint why nothing was heard. The status now
  reads **Playing, muted** in red, the speaker icon becomes a mute toggle (Mopidy only; MPD has
  no mute), and pressing play on a station or resuming unmutes first. `mpdbar-probe` prints
  `MUTED` in its status line.

## [0.3.0] - 2026-10-16

### Added
- `mpdbar-probe playlists [WORD]` lists the stored playlists on the server (name and Mopidy URI),
  with the config file's settings and token, or with `--mopidy` / `--mpd`. `WORD` filters.
- `mpdbar-probe use NAME` checks that a playlist exists and has stations, then saves it in the
  config file. Duplicate Mopidy names are saved as the unambiguous URI.
- README: finding the playlist name, including `curl` + `jq` and `mpc` / `nc` recipes that keep
  the Cloudflare token out of the process list.

### Changed
- `mpdbar-probe init` writes an empty playlist; an empty playlist points to `mpdbar-probe playlists`.

## [0.2.0] - 2026-10-16

### Changed
- Settings move to one JSON file, `~/.config/mpd-bar/config.json` (or `$MPDBAR_CONFIG`,
  `$XDG_CONFIG_HOME/mpd-bar/config.json`), shared by the app and `mpdbar-probe`. The app reloads
  it when it changes. The file is written with mode 600 and reset to 600 on every read.
- The Settings panel shows the file path, whether it parses, and offers **Create config file**,
  **Open**, **Reveal**, **Reload** and **Test**. Errors name the exact key at fault.
- `mpdbar-probe` without arguments tests the server in the config file; `mpdbar-probe init`
  writes a template; `--config PATH` reads another file; `--help` prints the usage.

### Removed
- Keychain and UserDefaults storage. Settings from 0.1.x are not migrated: create the config
  file once (`mpdbar-probe init`). The README lists the commands that remove the leftovers.

## [0.1.2] - 2026-10-16

### Fixed
- Build failure with the macOS 27 SDK command line tools ("cannot assign to property: 'self' is
  immutable" in `SettingsView`). Settings fields and hover flags now live in `ObservableObject`
  classes instead of view `@State` mutated from methods.
- Swift 6 language mode: backend actions run on the main actor, removing a data-race diagnostic.

### Added
- CI job building with the newest installed Xcode on macOS 15 and macOS 26, with warnings as
  errors, in both Swift 5 and Swift 6 language modes.

## [0.1.1] - 2026-10-16

### Added
- GitHub release for every tag: universal app zip, command-line probe zip, `SHA256SUMS`,
  install and upgrade instructions. The Homebrew formula is updated automatically.
- Secret scanning: Gitleaks (full history and pre-commit hook) and TruffleHog in CI.
- CodeQL analysis of the Swift code and OpenSSF Scorecard.
- Dependabot for GitHub Actions; every Action is pinned to a commit SHA.
- `SECURITY.md`, `CONTRIBUTING.md`, issue and pull request templates.
- `scripts/check-version.sh` and `scripts/release-notes.sh`.

### Changed
- `scripts/bundle.sh` builds a universal (arm64 + x86_64) app with `UNIVERSAL=1` and also
  produces `build/mpdbar-probe`.

## [0.1.0] - 2026-10-16

### Added
- Menu bar app (SwiftUI `MenuBarExtra`): now playing, play / pause / stop, previous and next
  station, volume, one button per station of a server playlist.
- Mopidy backend over HTTP JSON-RPC, direct or behind Cloudflare Access (service token).
- MPD backend over TCP, with optional password.
- In-app settings with a **Test** button; secrets stored in the login Keychain.
- `mpdbar-probe` command-line check, read-only unless `--write`.
- Homebrew formula building from source, with a `brew services` launch agent.
- CI on macOS: build, MPD integration test, formula install from HEAD.

[Unreleased]: https://github.com/ts-sz/mpd-bar/compare/v0.7.0...HEAD
[0.7.0]: https://github.com/ts-sz/mpd-bar/compare/v0.6.0...v0.7.0
[0.6.0]: https://github.com/ts-sz/mpd-bar/compare/v0.5.1...v0.6.0
[0.5.1]: https://github.com/ts-sz/mpd-bar/compare/v0.5.0...v0.5.1
[0.5.0]: https://github.com/ts-sz/mpd-bar/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/ts-sz/mpd-bar/compare/v0.3.2...v0.4.0
[0.3.2]: https://github.com/ts-sz/mpd-bar/compare/v0.3.1...v0.3.2
[0.3.1]: https://github.com/ts-sz/mpd-bar/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/ts-sz/mpd-bar/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/ts-sz/mpd-bar/compare/v0.1.2...v0.2.0
[0.1.2]: https://github.com/ts-sz/mpd-bar/compare/v0.1.1...v0.1.2
[0.1.1]: https://github.com/ts-sz/mpd-bar/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/ts-sz/mpd-bar/releases/tag/v0.1.0
