#!/bin/bash
# Write the GitHub release notes for a tag to stdout.
#   scripts/release-notes.sh v0.1.1 [SHA256SUMS]
set -euo pipefail
cd "$(dirname "$0")/.."

TAG="${1:?usage: scripts/release-notes.sh vX.Y.Z [SHA256SUMS]}"
V="${TAG#v}"
SUMS="${2:-}"
REPO="${GITHUB_REPOSITORY:-ts-sz/mpd-bar}"

changes=$(awk -v v="$V" '
  $0 ~ "^## \\[" v "\\]" { on = 1; next }
  on && /^## \[/ { exit }
  on { print }
' CHANGELOG.md | sed -e '/./,$!d')

cat <<EOF
Menu bar remote for MPD and Mopidy web radio playlists. macOS 13 Ventura or later, Apple silicon and Intel.

## What's new

${changes}

## Install

Homebrew builds the app on your Mac from source (needs the Xcode Command Line Tools: \`xcode-select --install\`).

\`\`\`bash
brew tap ts-sz/mpd-bar https://github.com/${REPO}
brew trust ts-sz/mpd-bar          # recent Homebrew refuses third-party taps until trusted
brew install ts-sz/mpd-bar/mpd-bar
mpd-bar                          # opens the app
\`\`\`

To start it at every login, turn on **Open at login** at the bottom of Settings.

Then create and edit the config file, and check it:

\`\`\`bash
mpdbar-probe init                           # ~/.config/mpd-bar/config.json, mode 600
open -t ~/.config/mpd-bar/config.json
mpdbar-probe playlists                      # lists the playlists on the server
mpdbar-probe use NAME                       # picks one, saved in the file
mpdbar-probe                                # tests the server in the file
\`\`\`

The format is in the [README](https://github.com/${REPO}#config-file). The app reloads the file on save.

## Upgrade

\`\`\`bash
brew update
brew upgrade mpd-bar
mpd-bar                          # refreshes /Applications/MPDBar.app and restarts the running copy
\`\`\`

Coming from 0.4.x, which ran as a
\`brew services\` service, remove that service once:

\`\`\`bash
launchctl bootout gui/\$(id -u)/homebrew.mxcl.mpd-bar 2>/dev/null
rm -f ~/Library/LaunchAgents/homebrew.mxcl.mpd-bar.plist
\`\`\`

The config file is kept across upgrades.

## Manual download (without Homebrew)

\`MPDBar-${V}-macos-universal.zip\` holds the app, ad-hoc signed and not notarized. macOS blocks
apps downloaded from a browser until the quarantine flag is removed:

\`\`\`bash
unzip MPDBar-${V}-macos-universal.zip -d ~/Applications
xattr -dr com.apple.quarantine ~/Applications/MPDBar.app
open ~/Applications/MPDBar.app
\`\`\`

\`mpdbar-probe-${V}-macos-universal.zip\` holds the command-line probe (\`mpdbar-probe --help\`).
The Homebrew install is the recommended path: it needs no quarantine step and updates with \`brew upgrade\`.

## Verify the download

\`\`\`bash
shasum -a 256 -c SHA256SUMS
\`\`\`
EOF

if [[ -n "$SUMS" && -f "$SUMS" ]]; then
  printf '\n```\n'
  cat "$SUMS"
  printf '```\n'
fi

cat <<EOF

Full changelog: [CHANGELOG.md](https://github.com/${REPO}/blob/${TAG}/CHANGELOG.md)
EOF
