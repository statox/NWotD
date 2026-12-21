# macOS support (wallpaper + Zoom) — design

## Intent

Make NWotD work on macOS (the author moved to a Mac) for the desktop wallpaper and the
Zoom virtual background, while keeping the existing Linux behaviour working.
Teams support is out of scope and the `teams/` folder is left untouched.

## Goals

- `index.sh -w` sets the macOS desktop wallpaper to the APOD image.
- `index.sh -z` copies the APOD image to the Zoom custom virtual background on macOS.
- `post-install.sh` sets up an hourly schedule on macOS that also survives sleep and login.
- Linux behaviour (feh, cron, `~/.zoom` path) unchanged.

## Non-goals / anti-goals

- No Teams work.
- No repo restructuring (no `lib/` split).
- Must not break the Linux flow: a Linux run must behave exactly as today.

## Approaches considered

- **A. OS branches inside `index.sh` + launchd agent on macOS** — chosen. Minimal change;
  launchd runs in the user's GUI session (wallpaper setting works) and runs missed
  intervals after sleep.
- B. OS branches + cron on both — rejected: cron on macOS runs outside the GUI session,
  `osascript` wallpaper changes fail or need extra privacy grants, and missed runs during
  sleep are skipped.
- C. Split into `lib/linux.sh` / `lib/macos.sh` — rejected: too much restructuring for three
  small differences.

## Design

### `index.sh`

- Detect OS once: `OS=$(uname -s)` (`Darwin` = macOS, anything else = existing Linux path).
- **Config defaults per OS**:
  - `WALLPAPER_DIR` stays `$HOME/.wallpaper` on both.
  - `ZOOM_BACKGROUND_PATH` default on macOS:
    `$HOME/Library/Application Support/zoom.us/data/VirtualBkgnd_Custom/{<uuid>}`;
    Linux default unchanged. Still edited by hand at the top of the file.
- **`fileIsOld`**: `stat -f %m` on macOS, `stat -c %Y` on Linux.
- **`downloadImage`**: remember the dated image path (e.g. `$imagePath`) in a global so the
  wallpaper step can use it. If the image already existed, `touch` it so
  `deleteOldWallpapers` doesn't remove the file currently used as wallpaper. *(builder's call)*
- **`setWallpaper`**:
  - Linux: `feh --bg-scale "$TODAY_WP_PATH"` (unchanged).
  - macOS: `osascript -e 'tell application "System Events" to tell every desktop to set picture to POSIX file "<dated image path>"'`.
    Uses the dated file, not `today_wallpaper`, because macOS caches the wallpaper by path
    and would not refresh a file overwritten in place.
- **`setZoomBackground`**: if the target's parent directory doesn't exist, log a clear
  message ("add a custom background in Zoom first, then set ZOOM_BACKGROUND_PATH") and
  return non-fatally instead of a raw `cp` error. *(builder's call)*
- Help text for `-w` says "feh on Linux, System Events on macOS".

### `post-install.sh`

- Linux: unchanged (cron, `/var/log/nwotd.log`).
- macOS:
  - Log file: `~/Library/Logs/nwotd.log` (created if missing).
  - Write `~/Library/LaunchAgents/com.nwotd.wallpaper.plist` with `ProgramArguments`
    `[<repo>/index.sh, -w, -z]`, `StartInterval` 3600, `RunAtLoad` true,
    stdout/stderr to the log file.
  - Idempotent: `launchctl bootout gui/$(id -u)/com.nwotd.wallpaper` (ignore errors),
    then `launchctl bootstrap gui/$(id -u) <plist>`.
  - Same `jq` and wallpaper dir checks as today.

### README

- Requirements: macOS listed alongside Linux; macOS needs no extra install (`jq`, `curl`
  ship with recent macOS).
- macOS install steps: add one custom background in Zoom, copy its `{uuid}` file name into
  `ZOOM_BACKGROUND_PATH`, run `post-install.sh`.
- Notes: first run triggers an Automation permission prompt (allow control of System Events);
  "every desktop" covers all displays, but only the current Space on each — a macOS limitation.

## Verification

No test suite exists. Verify manually on this Mac: `./index.sh -f -w -z` changes the wallpaper
and the Zoom background file; `post-install.sh` loads the agent (`launchctl print
gui/$(id -u)/com.nwotd.wallpaper`) and the log fills. Run `bash -n` on both scripts. Linux path
is reviewed by reading the diff only (no Linux machine available).

## Left to the builder

Exact log wording, variable names, plist formatting.
