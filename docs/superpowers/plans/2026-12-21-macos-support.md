# macOS support (wallpaper + Zoom) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make `index.sh` and `post-install.sh` work on macOS for wallpaper and Zoom background, keeping Linux behaviour unchanged.

**Architecture:** `index.sh` detects the OS once and branches in `fileIsOld`, `setWallpaper` and the Zoom default path. `post-install.sh` installs a launchd LaunchAgent on macOS and keeps cron on Linux. A small plain-bash test script sources `index.sh` (behind a source guard) with stub commands on `PATH`.

**Tech Stack:** bash (must run on macOS bash 3.2), jq, curl, osascript, launchctl.

**Spec:** `docs/superpowers/specs/2026-12-21-macos-support-design.md`

## Global Constraints

- Bash 3.2 compatible (macOS `/bin/bash`): no associative arrays, no `${var,,}`, no `mapfile`.
- Do not touch anything under `teams/`.
- Linux code paths keep today's commands: `feh --bg-scale "$TODAY_WP_PATH"`, `stat -c "%Y"`, cron line with `DISPLAY=:0`, `/var/log/nwotd.log`.
- LaunchAgent label: `com.nwotd.wallpaper`; plist: `~/Library/LaunchAgents/com.nwotd.wallpaper.plist`; log: `~/Library/Logs/nwotd.log`; args `-w -z`; `StartInterval` 3600; `RunAtLoad` true.
- Mac Zoom dir: `$HOME/Library/Application Support/zoom.us/data/VirtualBkgnd_Custom/`.
- Paths with spaces (`Application Support`) must be quoted everywhere.

**Amendment to spec (planner's call):** `setZoomBackground` skips with a message when the target **file** doesn't exist (not only its parent dir). The macOS default ships with a placeholder `{uuid}` name; copying to a placeholder would silently create a file Zoom never shows. On Linux the file already had to exist (README step), so behaviour for a correctly configured Linux setup is unchanged.

## Review Focus

1. Re-run when the APOD image was already downloaded days ago → file is touched, wallpaper still set, cleanup doesn't delete it. (Test in Task 2.)
2. Zoom path left as placeholder / Zoom never configured → clear log line, exit code 0, wallpaper still updated. (Test in Task 3.)
3. `post-install.sh` run twice on macOS → no error, one agent loaded. (Manual check in Task 4.)
4. Linux branch selected (`NWOTD_OS=Linux`) → still calls `feh` with `$TODAY_WP_PATH` and `stat -c`. (Tests in Tasks 1 and 2.)
5. Repo path containing spaces → plist and script calls still work (quoting reviewed in Task 4).

---

### Task 1: Test harness, source guard, OS detection, `fileIsOld`

**Files:**
- Modify: `index.sh`
- Create: `tests/run.sh`

**Interfaces:**
- Produces: `OS` global in `index.sh`, defined above the Config block, = `${NWOTD_OS:-$(uname -s)}` (`Darwin` = macOS, else Linux). Main section of `index.sh` only runs when executed, not sourced: wrap the bottom block (`echom "New execution"` … `echom 'Done'`) in `main()` and call it under `if [ "${BASH_SOURCE[0]}" = "$0" ]; then main; fi`.
- Produces: `tests/run.sh` — plain bash; creates a temp dir with `bin/` stubs prepended to `PATH`, sets `HOME` to the temp dir, sources `index.sh`; helpers `assert_eq <expected> <actual> <name>` and `assert_contains <haystack> <needle> <name>`; prints `PASS`/`FAIL` per assertion; exits non-zero on any failure. Stubs record their arguments to `$TMP/calls.log`.

- [ ] **Step 1: Write the failing tests in `tests/run.sh`**
  - `test_os_override`: `NWOTD_OS=Linux` then source → `assert_eq Linux "$OS"`.
  - `test_fileIsOld_darwin`: `OS=Darwin`; `touch -t 202001010000 f` → `fileIsOld f` returns 0; fresh `touch g` → `fileIsOld g` returns 1; missing file → returns 0.
  - `test_fileIsOld_linux_uses_stat_c`: `OS=Linux`, stub `stat` that logs args and prints `0` → `fileIsOld f` returns 0 and `calls.log` contains `stat -c %Y`.
- [ ] **Step 2: Run** `bash tests/run.sh` — expected: FAIL (sourcing runs main / `OS` unset / `stat -c` errors on macOS).
- [ ] **Step 3: Implement** source guard + `main()`, `OS` global, and `fileIsOld` branching: `stat -f %m` when `OS=Darwin`, `stat -c "%Y"` otherwise.
- [ ] **Step 4: Run** `bash tests/run.sh && bash -n index.sh` — expected: all PASS, exit 0.
- [ ] **Step 5: Commit** `git add index.sh tests/run.sh && git commit -m "Detect OS and make file age check work on macOS"`

### Task 2: Wallpaper on macOS

**Files:**
- Modify: `index.sh`, `tests/run.sh`

**Interfaces:**
- Consumes: `OS`, test harness from Task 1.
- Produces: global `TODAY_IMAGE_PATH` set by `downloadImage` to the dated file in `$WALLPAPER_DIR` (the existing `$imagePath`).

- [ ] **Step 1: Write failing tests**
  - `test_download_touches_existing_image`: stub `curl` — when called with the APOD API URL print `{"media_type":"image","url":"https://x/img.jpg"}`; pre-create `$WALLPAPER_DIR/img.jpg` as a real tiny image (e.g. copy a PNG generated with `printf` of a 1x1 PNG, or `sips`-free: any file that `file` reports as `image`), `touch -t 202001010000` it → after `downloadImage`: `assert_eq "$WALLPAPER_DIR/img.jpg" "$TODAY_IMAGE_PATH"` and `fileIsOld "$TODAY_IMAGE_PATH"` returns 1 (OS=Darwin).
  - `test_setWallpaper_darwin`: `OS=Darwin do_wallpaper=true TODAY_IMAGE_PATH=/tmp/a b.jpg`, stub `osascript` → `calls.log` contains `set picture to POSIX file "/tmp/a b.jpg"` and contains `every desktop`.
  - `test_setWallpaper_linux`: `OS=Linux`, stub `feh` → `calls.log` contains `feh --bg-scale $TODAY_WP_PATH`.
- [ ] **Step 2: Run** `bash tests/run.sh` — expected: new tests FAIL.
- [ ] **Step 3: Implement**
  - In `downloadImage`: if image already exists, `touch "$imagePath"`; set `TODAY_IMAGE_PATH="$imagePath"` before the existing `cp` to `$TODAY_WP_PATH`.
  - In `setWallpaper`: Darwin → `osascript -e "tell application \"System Events\" to tell every desktop to set picture to POSIX file \"$TODAY_IMAGE_PATH\""`; else unchanged `feh` call.
  - Update usage text for `-w`: `Update the wallpaper (feh on Linux, System Events on macOS)`.
- [ ] **Step 4: Run** `bash tests/run.sh && bash -n index.sh` — expected: all PASS.
- [ ] **Step 5: Commit** `git commit -am "Set the macOS wallpaper with System Events"` (only `index.sh`, `tests/run.sh` changed).

### Task 3: Zoom background on macOS

**Files:**
- Modify: `index.sh`, `tests/run.sh`

**Interfaces:**
- Consumes: `OS`, harness.
- Produces: `ZOOM_BACKGROUND_PATH` default — Darwin: `"$HOME/Library/Application Support/zoom.us/data/VirtualBkgnd_Custom/{REPLACE-WITH-YOUR-BACKGROUND-ID}"`; Linux: unchanged value. Config block stays at top of file; OS detection moves above it.

- [ ] **Step 1: Write failing tests**
  - `test_zoom_default_path_darwin`: `NWOTD_OS=Darwin` source → `assert_contains "$ZOOM_BACKGROUND_PATH" "Library/Application Support/zoom.us/data/VirtualBkgnd_Custom/"`.
  - `test_zoom_missing_target_skips`: `do_zoom=true`, `ZOOM_BACKGROUND_PATH=$TMP/nope/{x}` → `setZoomBackground` returns 0, output contains `custom background in Zoom`, no file created.
  - `test_zoom_copies_when_target_exists`: target file exists, `TODAY_WP_PATH` has content `abc` → after call target content is `abc`.
- [ ] **Step 2: Run** `bash tests/run.sh` — expected: new tests FAIL.
- [ ] **Step 3: Implement** OS-dependent default, and in `setZoomBackground` a `[ -f "$ZOOM_BACKGROUND_PATH" ]` check that logs via `echom` `Zoom background file not found: <path>. Add a custom background in Zoom first, then set ZOOM_BACKGROUND_PATH in index.sh` and returns 0.
- [ ] **Step 4: Run** `bash tests/run.sh && bash -n index.sh` — expected: all PASS.
- [ ] **Step 5: Commit** `git commit -am "Support the Zoom background path on macOS"`

### Task 4: Scheduling with launchd on macOS

**Files:**
- Modify: `post-install.sh`

**Interfaces:**
- Consumes: constants from Global Constraints.

- [ ] **Step 1: Implement** — keep `jq` and wallpaper-dir checks shared. Branch on `uname -s`:
  - Linux: existing log-file checks + cron block, unchanged.
  - Darwin: `mkdir -p ~/Library/Logs ~/Library/LaunchAgents`; `touch` log; write the plist with a heredoc (`Label`, `ProgramArguments` = `$SCRIPT_DIR/index.sh`, `-w`, `-z`; `StartInterval` 3600; `RunAtLoad` true; `StandardOutPath`/`StandardErrorPath` = log); then `launchctl bootout "gui/$(id -u)/com.nwotd.wallpaper" 2>/dev/null || true` and `launchctl bootstrap "gui/$(id -u)" "$PLIST"`. Escape `&`, `<`, `>` is not needed for normal paths; note in a comment.
- [ ] **Step 2: Verify** `bash -n post-install.sh && plutil -lint ~/Library/LaunchAgents/com.nwotd.wallpaper.plist` after running `mkdir -p ~/.wallpaper && ./post-install.sh` twice — expected: `OK`, no errors on the second run, `launchctl print gui/$(id -u)/com.nwotd.wallpaper` shows `state = ` and the right program path.
- [ ] **Step 3: Commit** `git commit -am "Install a launchd agent on macOS"`

### Task 5: README + end-to-end check

**Files:**
- Modify: `README.md`

- [ ] **Step 1: Update README** per spec "README" section: macOS in Requirements (no extra installs), macOS install steps (create `~/.wallpaper`, add one custom Zoom background, set `ZOOM_BACKGROUND_PATH` to its `{uuid}` file, run `post-install.sh`, log at `~/Library/Logs/nwotd.log`), notes on the Automation permission prompt and the current-Space limitation, mention `bash tests/run.sh`. Leave Teams text as is.
- [ ] **Step 2: Manual end-to-end on this Mac:** `./index.sh -f -w` → wallpaper visibly changes, log ends with `Done`. With Zoom configured, `./index.sh -f -z` → target file's mtime updates. Without it → skip message, exit 0.
- [ ] **Step 3: Commit** `git commit -am "Document macOS setup"`
