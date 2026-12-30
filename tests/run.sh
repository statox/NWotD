#!/usr/bin/env bash
# Plain-bash tests for index.sh. Run with: bash tests/run.sh
# Each test runs in its own subshell with a fresh $HOME and stub commands on $PATH.

REPO=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
RESULTS=$(mktemp)
# 1x1 PNG
PNG_B64='iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='

pass() { echo "PASS $1"; }
fail() { echo "FAIL $1: $2"; echo "$1" >> "$RESULTS"; }
assert_eq() { if [ "$1" = "$2" ]; then pass "$3"; else fail "$3" "expected [$1] got [$2]"; fi; }
assert_contains() { case "$1" in *"$2"*) pass "$3" ;; *) fail "$3" "[$1] does not contain [$2]" ;; esac; }
assert_ok() { if "${@:2}"; then pass "$1"; else fail "$1" "command failed: ${*:2}"; fi; }
assert_not_ok() { if "${@:2}"; then fail "$1" "command succeeded: ${*:2}"; else pass "$1"; fi; }

setup() {
    TMP=$(mktemp -d)
    mkdir -p "$TMP/bin" "$TMP/.wallpaper"
    export PATH="$TMP/bin:$PATH"
    export HOME="$TMP"
    CALLS="$TMP/calls.log"
    touch "$CALLS"
    stub curl "echo offline; exit 1"
    # Never touch the real WallpaperAgent from the tests
    stub killall
    stub pgrep 'echo $$' # A new pid each time: the agent looks restarted
    stub sleep
}

STORE_REL='Library/Application Support/com.apple.wallpaper/Store/Index.plist'

# make_store: wallpaper store where a Space and a display have their own picture
make_store() {
    mkdir -p "$(dirname "$HOME/$STORE_REL")"
    cat > "$HOME/$STORE_REL" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>AllSpacesAndDisplays</key>
    <dict><key>Idle</key><string>screensaver</string><key>Type</key><string>idle</string></dict>
    <key>Displays</key>
    <dict><key>D1</key><dict><key>Type</key><string>individual</string></dict></dict>
    <key>Spaces</key>
    <dict><key>S1</key><dict><key>Default</key><dict/></dict></dict>
</dict>
</plist>
PLIST
}

# stub <name> [body]: fake command that logs "<name> <args>" to $CALLS, then runs body
stub() {
    printf '#!/usr/bin/env bash\necho "%s $*" >> "%s"\n%s\n' "$1" "$CALLS" "${2:-}" > "$TMP/bin/$1"
    chmod +x "$TMP/bin/$1"
}

# load: source index.sh without running main (honours NWOTD_OS)
load() {
    # shellcheck source=/dev/null
    source "$REPO/index.sh"
    set +e
}

# --- Task 1: OS detection + fileIsOld ---------------------------------------

test_os_override() {
    NWOTD_OS=Linux load
    assert_eq Linux "$OS" "os_override"
}

test_fileIsOld_darwin() {
    NWOTD_OS=Darwin load
    touch -t 202001010000 "$TMP/old"
    touch "$TMP/new"
    assert_ok "fileIsOld_darwin_old" fileIsOld "$TMP/old"
    assert_not_ok "fileIsOld_darwin_new" fileIsOld "$TMP/new"
    assert_ok "fileIsOld_darwin_missing" fileIsOld "$TMP/missing"
}

test_fileIsOld_linux_uses_stat_c() {
    NWOTD_OS=Linux load
    stub stat 'echo 0'
    touch "$TMP/f"
    assert_ok "fileIsOld_linux_old" fileIsOld "$TMP/f"
    assert_contains "$(cat "$CALLS")" "stat -c %Y" "fileIsOld_linux_uses_stat_c"
}

# stub_feed <image|video|down>: fake the science.nasa.gov APOD feed.
# The image itself (https://x/img.jpg) is served as a real PNG.
stub_feed() {
    local feed
    case "$1" in
        image) feed='echo "[{\"media_type\":\"image\",\"url\":\"https://science.nasa.gov/page/\",\"hdurl\":\"https://x/img.jpg\"}]"' ;;
        video) feed='echo "[{\"media_type\":\"video\",\"url\":\"https://science.nasa.gov/page/\"}]"' ;;
        down)  feed='echo "upstream connect error"; exit 22' ;;
    esac
    stub curl "case \"\$*\" in *apod-basic*) $feed;; *img.jpg*) echo '$PNG_B64' | base64 -d;; *) exit 1;; esac"
}

# --- Task 2: wallpaper ----------------------------------------------------------


test_download_touches_existing_image() {
    NWOTD_OS=Darwin load
    stub_feed image
    echo "$PNG_B64" | base64 -d > "$WALLPAPER_DIR/img.jpg"
    touch -t 202001010000 "$WALLPAPER_DIR/img.jpg"
    downloadImage > /dev/null
    assert_eq "$WALLPAPER_DIR/img.jpg" "$TODAY_IMAGE_PATH" "download_sets_TODAY_IMAGE_PATH"
    assert_not_ok "download_touches_existing_image" fileIsOld "$WALLPAPER_DIR/img.jpg"
}

test_setWallpaper_darwin() {
    NWOTD_OS=Darwin load
    make_store
    stub osascript
    do_wallpaper=true
    TODAY_IMAGE_PATH="/tmp/a b.jpg"
    local out
    out=$(setWallpaper 2>&1)
    assert_contains "$(cat "$CALLS")" "write $HOME/$STORE_REL /tmp/a b.jpg" "setWallpaper_darwin_writes_store"
    assert_contains "$(cat "$CALLS")" "killall WallpaperAgent" "setWallpaper_darwin_restarts_agent"
    assert_contains "$(cat "$CALLS")" "check $HOME/$STORE_REL /tmp/a b.jpg" "setWallpaper_darwin_checks_store"
    assert_ok "setWallpaper_darwin_backup" test -f "$HOME/$STORE_REL.nwotd-backup"
    case "$out" in *Failed*) fail "setWallpaper_darwin_no_error" "$out" ;; *) pass "setWallpaper_darwin_no_error" ;; esac
}

test_setWallpaper_darwin_write_failure_keeps_agent() {
    NWOTD_OS=Darwin load
    make_store
    stub osascript 'exit 1'
    do_wallpaper=true
    TODAY_IMAGE_PATH="/tmp/a.jpg"
    setWallpaper > /dev/null 2>&1
    case "$(cat "$CALLS")" in *killall*) fail "write_failure_no_restart" "agent restarted" ;; *) pass "write_failure_no_restart" ;; esac
}

# Real osascript on a throwaway store: only possible on macOS
test_store_rewrite() {
    if [ "$(uname -s)" != Darwin ]; then echo "SKIP store_rewrite (macOS only)"; return; fi
    make_store
    local js="$REPO/macos-wallpaper.js" store="$HOME/$STORE_REL" url
    assert_not_ok "store_check_before" osascript -l JavaScript "$js" check "$store" "/tmp/a b.jpg" 2>/dev/null
    assert_ok "store_write" osascript -l JavaScript "$js" write "$store" "/tmp/a b.jpg"
    assert_ok "store_check_after" osascript -l JavaScript "$js" check "$store" "/tmp/a b.jpg"
    assert_not_ok "store_check_other_picture" osascript -l JavaScript "$js" check "$store" "/tmp/other.jpg" 2>/dev/null
    assert_eq '{}' "$(plutil -extract Spaces json -o - "$store")" "store_spaces_cleared"
    assert_eq '{}' "$(plutil -extract Displays json -o - "$store")" "store_displays_cleared"
    assert_eq screensaver "$(plutil -extract AllSpacesAndDisplays.Idle raw -o - "$store")" "store_screensaver_kept"
    for key in AllSpacesAndDisplays SystemDefault; do
        url=$(plutil -extract $key.Desktop.Content.Choices.0.Configuration raw -o - "$store" | base64 -d | plutil -extract url.relative raw -o - -)
        assert_eq 'file:///tmp/a%20b.jpg' "$url" "store_${key}_picture"
    done
}

test_store_unknown_layout_is_untouched() {
    if [ "$(uname -s)" != Darwin ]; then echo "SKIP store_unknown_layout (macOS only)"; return; fi
    local store="$TMP/Index.plist"
    echo '<plist version="1.0"><dict><key>Other</key><true/></dict></plist>' > "$store"
    cp "$store" "$store.orig"
    assert_not_ok "store_unknown_layout_refused" osascript -l JavaScript "$REPO/macos-wallpaper.js" write "$store" /tmp/a.jpg 2>/dev/null
    assert_ok "store_unknown_layout_untouched" cmp -s "$store" "$store.orig"
}

test_setWallpaper_linux() {
    NWOTD_OS=Linux load
    stub feh
    do_wallpaper=true
    setWallpaper > /dev/null
    assert_contains "$(cat "$CALLS")" "feh --bg-scale $TODAY_WP_PATH" "setWallpaper_linux_feh"
}

# --- Task 3: Zoom ------------------------------------------------------------------

test_zoom_default_path_darwin() {
    NWOTD_OS=Darwin load
    assert_contains "$ZOOM_BACKGROUND_PATH" "Library/Application Support/zoom.us/data/VirtualBkgnd_Custom/" "zoom_default_path_darwin"
}

test_zoom_missing_target_skips() {
    NWOTD_OS=Darwin load
    do_zoom=true
    ZOOM_BACKGROUND_PATH="$TMP/nope/{x}"
    echo abc > "$TODAY_WP_PATH"
    local out
    out=$(setZoomBackground 2>&1)
    assert_eq 0 "$?" "zoom_missing_target_returns_0"
    assert_contains "$out" "custom background in Zoom" "zoom_missing_target_message"
    assert_not_ok "zoom_missing_target_no_file" test -e "$ZOOM_BACKGROUND_PATH"
}

test_zoom_copies_when_target_exists() {
    NWOTD_OS=Darwin load
    do_zoom=true
    mkdir -p "$TMP/zoom dir"
    ZOOM_BACKGROUND_PATH="$TMP/zoom dir/{x}"
    echo old > "$ZOOM_BACKGROUND_PATH"
    echo abc > "$TODAY_WP_PATH"
    setZoomBackground > /dev/null
    assert_eq abc "$(cat "$ZOOM_BACKGROUND_PATH")" "zoom_copies_when_target_exists"
}

# --- Final review fix: wallpaper failure on macOS must not be fatal ----------------

test_setWallpaper_darwin_failure_is_not_fatal() {
    NWOTD_OS=Darwin load
    stub osascript 'exit 1'
    do_wallpaper=true
    TODAY_IMAGE_PATH="$TMP/img.jpg"
    echo abc > "$TODAY_WP_PATH"
    local out status
    out=$(set -e; setWallpaper 2>&1); status=$?
    assert_eq 0 "$status" "wallpaper_failure_returns_0"
    assert_contains "$out" "Failed to set wallpaper" "wallpaper_failure_message"
    assert_ok "wallpaper_failure_allows_retry" fileIsOld "$TODAY_WP_PATH"
}

test_main_updates_zoom_when_wallpaper_fails() {
    NWOTD_OS=Darwin load
    stub_feed image
    stub osascript 'exit 1'
    echo "$PNG_B64" | base64 -d > "$WALLPAPER_DIR/img.jpg"
    mkdir -p "$TMP/zoom"
    ZOOM_BACKGROUND_PATH="$TMP/zoom/{x}"
    echo old > "$ZOOM_BACKGROUND_PATH"
    do_wallpaper=true; do_zoom=true; force=true
    ( set -e; main ) > /dev/null 2>&1
    assert_eq 0 "$?" "main_exit_0_when_wallpaper_fails"
    assert_ok "main_zoom_updated_when_wallpaper_fails" cmp -s "$WALLPAPER_DIR/img.jpg" "$ZOOM_BACKGROUND_PATH"
}

# --- New APOD feed (science.nasa.gov) -------------------------------------------------

test_download_uses_hdurl_from_new_feed() {
    NWOTD_OS=Darwin load
    stub_feed image
    downloadImage > /dev/null
    assert_eq "$WALLPAPER_DIR/img.jpg" "$TODAY_IMAGE_PATH" "feed_image_saved_under_hdurl_name"
    assert_ok "feed_image_is_image" fileIsImage "$WALLPAPER_DIR/img.jpg"
    assert_contains "$(cat "$CALLS")" "https://science.nasa.gov/wp-json/wp/v2/apod-basic?per_page=1" "feed_url"
}

# run_main_expecting_previous_image <case>: the previous image must be kept
run_main_expecting_previous_image() {
    stub osascript
    echo prev > "$TODAY_WP_PATH"
    do_wallpaper=true; force=true
    local out status
    out=$( (set -e; main) 2>&1 ); status=$?
    assert_eq 0 "$status" "$1_exit_0"
    assert_eq prev "$(cat "$TODAY_WP_PATH")" "$1_keeps_previous_image"
    assert_contains "$out" "Keeping the previous image" "$1_message"
    case "$(cat "$CALLS")" in *osascript*) fail "$1_no_wallpaper_change" "osascript was called" ;; *) pass "$1_no_wallpaper_change" ;; esac
}

test_main_keeps_previous_image_when_video() {
    NWOTD_OS=Darwin load
    stub_feed video
    run_main_expecting_previous_image video
}

test_main_keeps_previous_image_when_feed_down() {
    NWOTD_OS=Darwin load
    stub_feed down
    run_main_expecting_previous_image feed_down
}

test_main_keeps_previous_image_when_download_is_not_an_image() {
    NWOTD_OS=Darwin load
    stub curl 'case "$*" in *apod-basic*) echo "[{\"media_type\":\"image\",\"hdurl\":\"https://x/img.jpg\"}]";; *) echo "<html>oops</html>";; esac'
    run_main_expecting_previous_image not_image
    assert_not_ok "not_image_junk_removed" test -e "$WALLPAPER_DIR/img.jpg"
}

# --- runner -------------------------------------------------------------------

for t in $(declare -F | awk '{print $3}' | grep '^test_'); do
    # Not inside an `if`: bash would disable set -e for everything in the condition
    ( setup; "$t"; exit 0 ) < /dev/null
    if [ $? -ne 0 ]; then fail "$t" "test aborted (non-zero exit)"; fi
done

if [ -s "$RESULTS" ]; then
    echo "$(wc -l < "$RESULTS" | tr -d ' ') assertion(s) failed"
    rm -f "$RESULTS"
    exit 1
fi
rm -f "$RESULTS"
echo "All tests passed"
