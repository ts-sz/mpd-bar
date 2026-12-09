class MpdBar < Formula
  desc "Menu bar remote for MPD and Mopidy web radio playlists"
  homepage "https://github.com/ts-sz/mpd-bar"
  url "https://github.com/ts-sz/mpd-bar/archive/refs/tags/v0.6.0.tar.gz"
  sha256 "8856217cce20cbbfc2805731c0d2e356084ee335d377a8088f23d512a0f69f94"
  license "MIT"
  head "https://github.com/ts-sz/mpd-bar.git", branch: "main"

  depends_on macos: :ventura

  def install
    system "swift", "build", "--disable-sandbox", "-c", "release", "--product", "MPDBar"
    system "swift", "build", "--disable-sandbox", "-c", "release", "--product", "mpdbar-probe"
    build_bin = Pathname(Utils.safe_popen_read("swift", "build", "--disable-sandbox", "-c", "release",
                                               "--show-bin-path").strip)

    app = prefix/"MPDBar.app"
    (app/"Contents/MacOS").mkpath
    (app/"Contents/Resources").mkpath
    cp build_bin/"MPDBar", app/"Contents/MacOS/MPDBar"
    cp "Resources/Info.plist", app/"Contents/Info.plist"

    iconset = buildpath/"AppIcon.iconset"
    system build_bin/"mpdbar-probe", "render-iconset", iconset
    system "/usr/bin/iconutil", "-c", "icns", iconset, "-o", app/"Contents/Resources/AppIcon.icns"
    system "/usr/bin/xattr", "-cr", app
    system "codesign", "--force", "-s", "-", app

    bin.install build_bin/"mpdbar-probe"
    (bin/"mpd-bar").write <<~SH
      #!/bin/bash
      set -euo pipefail
      SRC="#{opt_prefix}/MPDBar.app"
      LSREG="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
      STAGE_ONLY=0
      if [[ -n "${MPDBAR_APP_DIR:-}" ]]; then
        APP_DIR="$MPDBAR_APP_DIR"
        STAGE_ONLY=1
      elif [[ -w "/Applications" && ( ! -e "/Applications/MPDBar.app" || -w "/Applications/MPDBar.app" ) ]]; then
        APP_DIR="/Applications"
      else
        APP_DIR="$HOME/Applications"
      fi
      DEST="$APP_DIR/MPDBar.app"
      mkdir -p "$APP_DIR"

      needs_sync=0
      if [[ ! -x "$DEST/Contents/MacOS/MPDBar" ]]; then
        needs_sync=1
      elif ! cmp -s "$SRC/Contents/MacOS/MPDBar" "$DEST/Contents/MacOS/MPDBar"; then
        needs_sync=1
      elif ! cmp -s "$SRC/Contents/Info.plist" "$DEST/Contents/Info.plist"; then
        needs_sync=1
      elif [[ ! -f "$DEST/Contents/Resources/AppIcon.icns" ]] || ! cmp -s "$SRC/Contents/Resources/AppIcon.icns" "$DEST/Contents/Resources/AppIcon.icns"; then
        needs_sync=1
      fi

      restarted=0
      if [[ "$needs_sync" -eq 1 ]]; then
        TMP="$APP_DIR/.MPDBar.app.$$.tmp"
        rm -rf "$TMP"
        cp -RX "$SRC" "$TMP"
        if [[ "$STAGE_ONLY" -eq 0 ]] && pgrep -x MPDBar >/dev/null 2>&1; then
          osascript -e 'quit app "MPDBar"' >/dev/null 2>&1 || true
          pkill -x MPDBar >/dev/null 2>&1 || true
          sleep 0.3
          restarted=1
        fi
        rm -rf "$DEST"
        mv "$TMP" "$DEST"
        if [[ "$STAGE_ONLY" -eq 0 && -x "$LSREG" ]]; then
          "$LSREG" -f "$DEST" >/dev/null 2>&1 || true
        fi
      fi

      if [[ "${1:-}" == "--sync" ]]; then
        if [[ "$STAGE_ONLY" -eq 0 && "$restarted" -eq 1 ]]; then
          exec /usr/bin/open -g "$DEST"
        fi
        exit 0
      fi

      if [[ "${1:-}" == "--restart" && "$STAGE_ONLY" -eq 0 ]]; then
        osascript -e 'quit app "MPDBar"' >/dev/null 2>&1 || true
        pkill -x MPDBar >/dev/null 2>&1 || true
        sleep 0.3
      fi

      exec /usr/bin/open "$DEST"
    SH
    chmod 0o755, bin/"mpd-bar"
  end

  def caveats
    <<~EOS
      Install into /Applications (or ~/Applications) and open MPD Bar:
        mpd-bar
      After a `brew upgrade mpd-bar`, run `mpd-bar` (or `mpd-bar --sync`) once to refresh the app in Applications.
      To start it at every login, turn on "Open at login" in its Settings.
      Create the config file, edit it, then check it:
        mpdbar-probe init
        open -t ~/.config/mpd-bar/config.json
        mpdbar-probe playlists
        mpdbar-probe use NAME
      The app reloads the file on save. Format: https://github.com/ts-sz/mpd-bar#config-file
    EOS
  end

  test do
    assert_predicate prefix/"MPDBar.app/Contents/MacOS/MPDBar", :executable?
    assert_predicate prefix/"MPDBar.app/Contents/Resources/AppIcon.icns", :exist?
    assert_match "usage", shell_output("#{bin}/mpdbar-probe --help")
    ENV["MPDBAR_CONFIG"] = (testpath/"config.json").to_s
    assert_match "Wrote", shell_output("#{bin}/mpdbar-probe init")
    assert_equal "600", format("%o", (testpath/"config.json").stat.mode & 0o777)
    ENV["MPDBAR_APP_DIR"] = (testpath/"Applications").to_s
    system bin/"mpd-bar", "--sync"
    assert_predicate testpath/"Applications/MPDBar.app/Contents/MacOS/MPDBar", :executable?
  end
end
