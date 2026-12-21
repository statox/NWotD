#!/usr/bin/env bash
# Plain-bash tests for index.sh. Run with: bash tests/run.sh
# Each test runs in its own subshell with a fresh $HOME and stub commands on $PATH.

REPO=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
RESULTS=$(mktemp)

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

# --- Task 2: wallpaper ----------------------------------------------------------

# 1x1 PNG
PNG_B64='iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='

test_download_touches_existing_image() {
    NWOTD_OS=Darwin load
    stub curl 'case "$*" in *api.nasa.gov*) echo "{\"media_type\":\"image\",\"url\":\"https://x/img.jpg\"}";; *) exit 1;; esac'
    echo "$PNG_B64" | base64 -d > "$WALLPAPER_DIR/img.jpg"
    touch -t 202001010000 "$WALLPAPER_DIR/img.jpg"
    downloadImage > /dev/null
    assert_eq "$WALLPAPER_DIR/img.jpg" "$TODAY_IMAGE_PATH" "download_sets_TODAY_IMAGE_PATH"
    assert_not_ok "download_touches_existing_image" fileIsOld "$WALLPAPER_DIR/img.jpg"
}

test_setWallpaper_darwin() {
    NWOTD_OS=Darwin load
    stub osascript
    do_wallpaper=true
    TODAY_IMAGE_PATH="/tmp/a b.jpg"
    setWallpaper > /dev/null
    assert_contains "$(cat "$CALLS")" 'set picture to POSIX file "/tmp/a b.jpg"' "setWallpaper_darwin_path"
    assert_contains "$(cat "$CALLS")" 'every desktop' "setWallpaper_darwin_every_desktop"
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
    assert_contains "$out" "Automation" "wallpaper_failure_hint"
    assert_ok "wallpaper_failure_allows_retry" fileIsOld "$TODAY_WP_PATH"
}

test_main_updates_zoom_when_wallpaper_fails() {
    NWOTD_OS=Darwin load
    stub curl 'case "$*" in *api.nasa.gov*) echo "{\"media_type\":\"image\",\"url\":\"https://x/img.jpg\"}";; *) exit 1;; esac'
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
