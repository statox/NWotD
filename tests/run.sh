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

# --- runner -------------------------------------------------------------------

for t in $(declare -F | awk '{print $3}' | grep '^test_'); do
    if ! ( setup; "$t"; exit 0 ) < /dev/null; then
        fail "$t" "test aborted (non-zero exit)"
    fi
done

if [ -s "$RESULTS" ]; then
    echo "$(wc -l < "$RESULTS" | tr -d ' ') assertion(s) failed"
    rm -f "$RESULTS"
    exit 1
fi
rm -f "$RESULTS"
echo "All tests passed"
