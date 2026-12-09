# MPD Bar

[![CI](https://github.com/ts-sz/mpd-bar/actions/workflows/ci.yml/badge.svg)](https://github.com/ts-sz/mpd-bar/actions/workflows/ci.yml)
[![Secret scan](https://github.com/ts-sz/mpd-bar/actions/workflows/secrets.yml/badge.svg)](https://github.com/ts-sz/mpd-bar/actions/workflows/secrets.yml)
[![CodeQL](https://github.com/ts-sz/mpd-bar/actions/workflows/codeql.yml/badge.svg)](https://github.com/ts-sz/mpd-bar/actions/workflows/codeql.yml)
[![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/ts-sz/mpd-bar/badge)](https://scorecard.dev/viewer/?uri=github.com/ts-sz/mpd-bar)
[![Release](https://img.shields.io/github/v/release/ts-sz/mpd-bar)](https://github.com/ts-sz/mpd-bar/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

A macOS menu bar remote for a web radio playlist on an **MPD** or **Mopidy** server.
Click the radio icon at the top right of the screen: now playing, play / pause / stop,
previous and next station, volume, and one button per station.

- **Mopidy over HTTP** (JSON-RPC, `/mopidy/rpc`): direct, or behind **Cloudflare Access**
  with a service token.
- **MPD over TCP** (native protocol, port 6600): direct, on your LAN or a VPN such as Tailscale.
- Native SwiftUI, light and dark mode, no Dock icon. macOS 13 Ventura or later,
  Apple silicon and Intel.
- One JSON config file, `~/.config/mpd-bar/config.json`, read by the app and the probe and
  reloaded on save. It is kept private to your user (mode 600).
- No telemetry: the app talks only to the server you configure.

## Install

### Homebrew (recommended)

```bash
brew tap ts-sz/mpd-bar https://github.com/ts-sz/mpd-bar
brew trust ts-sz/mpd-bar          # recent Homebrew refuses third-party taps until trusted
brew install ts-sz/mpd-bar/mpd-bar
mpd-bar                          # installs MPDBar.app into /Applications (or ~/Applications) and opens it
```

To start it at every login, turn on **Open at login** at the bottom of Settings (it shows up in
System Settings > General > Login Items). Running `mpd-bar` again while it is already open pops
its panel up; right-clicking the menu bar icon opens a quick playback and station menu.

Homebrew builds the app on your Mac from source, so it needs the Xcode Command Line Tools
(`xcode-select --install`). A locally built app opens without any Gatekeeper prompt.


### Upgrade

```bash
brew update
brew upgrade mpd-bar
mpd-bar                          # refreshes /Applications/MPDBar.app and restarts the running copy
```

**From 0.4.x**, which ran as a `brew services` service: remove that service once, before or after
upgrading, so the app does not start twice:

```bash
launchctl bootout gui/$(id -u)/homebrew.mxcl.mpd-bar 2>/dev/null
rm -f ~/Library/LaunchAgents/homebrew.mxcl.mpd-bar.plist
```

The config file is kept across upgrades.

### Download from the release page

Every [release](https://github.com/ts-sz/mpd-bar/releases/latest) carries a universal app zip,
the command-line probe and a `SHA256SUMS` file. The app is ad-hoc signed, not notarized, so
remove the quarantine flag once after unzipping:

```bash
shasum -a 256 -c SHA256SUMS --ignore-missing
unzip MPDBar-*-macos-universal.zip -d ~/Applications
xattr -dr com.apple.quarantine ~/Applications/MPDBar.app
open ~/Applications/MPDBar.app
```

## First run

Create the config file, edit it, check it:

```bash
mpdbar-probe init                           # writes ~/.config/mpd-bar/config.json (mode 600)
open -t ~/.config/mpd-bar/config.json       # set the server, and the token if any
mpdbar-probe playlists                      # what the server has
mpdbar-probe use radios                     # checks it, saves it in the file
mpdbar-probe                                # tests the whole config
```

The Settings panel does the same in the app: pick the connection mode (**Cloudflare**,
**Direct** or **MPD**), fill the fields, **Browse...** lists the server's playlists with
their track count, then **Save**. It writes the config file (mode 600) and reloads it; hand
edits stay possible and mix freely. `MPDBAR_CONFIG=/path/to/file.json` points both the app
(when launched from a shell) and the probe elsewhere.

## Config file

Mopidy behind Cloudflare Access:

```json
{
  "backend": "mopidy",
  "playlist": "radios",
  "mopidy": {
    "url": "https://music.example.com",
    "cloudflare_access": {
      "client_id": "....access",
      "client_secret": "..."
    }
  }
}
```

Mopidy direct: drop `cloudflare_access` and use `"url": "http://music.local:6680"`.

MPD:

```json
{
  "backend": "mpd",
  "playlist": "radios",
  "mpd": { "host": "music.local", "port": 6600, "password": "" }
}
```

| Key | Meaning |
|---|---|
| `backend` | `mopidy` or `mpd` |
| `playlist` | name of a stored playlist on the server (`radios`), or for Mopidy a URI (`m3u:radios.m3u8`). Each entry becomes a station button, in playlist order |
| `mopidy.url` | base URL of Mopidy; the app calls `<url>/mopidy/rpc` |
| `mopidy.cloudflare_access` | optional, service token `client_id` and `client_secret` |
| `mpd.host`, `mpd.port` | MPD address, port defaults to 6600 |
| `mpd.password` | optional, empty for none |
| `profiles`, `active_profile` | optional array of named server objects (`name`, `backend`, `playlist`, `mopidy`/`mpd`) for 1-click room switching |
| `scroll_volume` | optional boolean (`true` enables scrolling on the menu bar icon to adjust volume) |
| `media_keys` | optional boolean (`true` binds macOS Now Playing / `F7`–`F9` media keys) |
| `hotkey` | optional global panel shortcut, e.g. `"opt+cmd+m"` or `"ctrl+opt+m"` |

Both `mopidy` and `mpd` sections may be present; `backend` picks one. A file that does not
parse or misses a key shows the exact key in the panel and in `mpdbar-probe`.

### Cloudflare Access service token

In Cloudflare Zero Trust, create a service token (Access, Service Auth), then add a policy
with the action **Service Auth** that includes that token to the Access application
protecting your Mopidy host. A dedicated token per Mac lets you revoke one machine alone.

### MPD through a gateway

Cloudflare Access protects HTTP, not the raw MPD protocol. Reach MPD directly on your LAN
or over a VPN (Tailscale, WireGuard). MPD sends its password in clear text: keep it off the
open internet.

## Find the playlist name

Once the server (and the Cloudflare token, if any) is in the config file, the probe asks the
server with the same settings as the app:

```bash
mpdbar-probe playlists                      # every stored playlist: name, then URI on Mopidy
mpdbar-probe playlists radio                # only names or URIs containing "radio"
mpdbar-probe use radios-nice                # checks it has stations, writes it to the file
```

`use` matches the name exactly, then without case. When two Mopidy playlists share a name
(one per source), it saves the URI instead, which is unambiguous. It rewrites the file with
sorted keys; the app picks the change up on its own. A wrong name in the file also shows the
available playlists, in the panel and in `mpdbar-probe`.

Without a config file, give the server on the command line:

```bash
mpdbar-probe --mopidy http://music.local:6680 playlists
mpdbar-probe --mpd music.local:6600 playlists           # MPD_PASSWORD=... if needed
CF_ACCESS_CLIENT_ID=... CF_ACCESS_CLIENT_SECRET=... \
  mpdbar-probe --mopidy https://music.example.com playlists
```

### Without the probe

Mopidy, with `curl` and `jq` (`jq` ships with macOS 15; otherwise `brew install jq`). The
service token is read from the config file and passed through a header file, so it never shows
up in the process list or the shell history:

```bash
CFG=~/.config/mpd-bar/config.json
RPC="$(jq -r .mopidy.url "$CFG")/mopidy/rpc"
auth() { jq -r '.mopidy.cloudflare_access // empty |
  "CF-Access-Client-Id: \(.client_id)\nCF-Access-Client-Secret: \(.client_secret)"' "$CFG"; }
rpc() { curl -sS "$RPC" -H 'Content-Type: application/json' -H @<(auth) \
  -d "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"$1\",\"params\":${2:-[]}}"; }

rpc core.playlists.as_list | jq -r '.result[] | "\(.name)\t\(.uri)"' | sort
rpc core.playlists.get_items '{"uri":"m3u:radios.m3u8"}' | jq -r '.result[].name'
```

Mopidy direct on the LAN needs no token: the same `rpc` works with no `cloudflare_access`
section, or with plain `curl http://music.local:6680/mopidy/rpc -d '...'`. Behind Cloudflare
Access, an answer of `302` to `.../cdn-cgi/access/login/...` means the token was not accepted.

MPD:

```bash
mpc -h music.local lsplaylists                          # brew install mpc
printf 'listplaylists\nclose\n' | nc music.local 6600   # nothing to install
```

## Command-line probe

`mpdbar-probe` checks a server without the UI. It is read-only unless `--write` is given.
Without arguments it reads the config file, exactly like the app.

```bash
mpdbar-probe                                # the server in ~/.config/mpd-bar/config.json
mpdbar-probe --config ./other.json
mpdbar-probe --mpd music.local:6600 --playlist radios
mpdbar-probe --mopidy http://music.local:6680 --playlist radios

# Mopidy behind Cloudflare Access
CF_ACCESS_CLIENT_ID=... CF_ACCESS_CLIENT_SECRET=... \
  mpdbar-probe --mopidy https://music.example.com --playlist radios

# Plays the first station, sets the volume to 37, then stops: use on a test server
mpdbar-probe --mpd localhost:6600 --playlist radios --write
```

## Troubleshooting

| Message in the panel | Cause |
|---|---|
| `Config error: "playlist" is empty.` | Pick one in the panel (**Browse...**), or `mpdbar-probe playlists` then `mpdbar-probe use NAME` |
| `Config error: missing key "mopidy.url".` | The file does not match the format above; the message names the key |
| `Access denied. Check the Cloudflare Access client ID and secret.` | Wrong token, or the token is not in a Service Auth policy of the Access application |
| `Playlist "x" not found. Available: ...` | The name does not match a stored playlist; pick one from the list |
| **Playing**, but no sound | The sound plays on the server's speakers, not on the Mac. Mopidy may be muted: the speaker icon turns red and the status reads **Playing, muted**; click it, or press play on a station, which unmutes |
| `Server unreachable (...)` | Wrong host or port, server down, or no VPN |
| `Not an MPD server.` | The port answers, but not with MPD (wrong port) |

## Build from source

```bash
git clone https://github.com/ts-sz/mpd-bar && cd mpd-bar
scripts/bundle.sh --install            # build, copy to ~/Applications, open
UNIVERSAL=1 scripts/bundle.sh          # universal binaries, as releases do
```

## Uninstall

```bash
osascript -e 'quit app "MPDBar"'      # then turn off "Open at login" first if it was on
brew uninstall mpd-bar
brew untap ts-sz/mpd-bar
rm -r ~/.config/mpd-bar
```

Versions before 0.2.0 kept settings in the Keychain and UserDefaults. To remove those leftovers:

```bash
for a in cf-client-id cf-client-secret mpd-password; do security delete-generic-password -s mpd-bar -a "$a"; done
defaults delete io.github.ts-sz.mpd-bar
```

## Project

- [CHANGELOG.md](CHANGELOG.md): what changed in each version.
- [CONTRIBUTING.md](CONTRIBUTING.md): development setup, tests, pull requests.
- [SECURITY.md](SECURITY.md): how to report a vulnerability, how secrets are handled.
- [AGENTS.md](AGENTS.md): technical manual for coding agents (architecture, build, release).

## License

[MIT](LICENSE)
