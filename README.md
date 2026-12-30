# Nasa Wallpaper of the Day 🚀

Set the [Nasa Picture of the Day](https://science.nasa.gov/apod/) as your wallpaper, zoom background and Teams background!

## Requirements

This script runs on Linux and macOS.

- Linux: tested only on Ubuntu >= `24.04` with [i3wm](https://i3wm.org/) >= `4.23`
- macOS: nothing extra to install, `jq` and `curl` ship with recent macOS. Setting the wallpaper needs macOS 14 or later (tested on macOS 27.2).

- [`jq`](https://jqlang.github.io/jq/) Used to parse the APOD feed (`science.nasa.gov/wp-json/wp/v2/apod-basic`, no API key needed). When the feed is down or today's APOD is a video, the previous image is kept.
- (Optional, Linux) [`feh`](https://feh.finalrewind.org/) Used to set up the desktop wallpaper. For now this is only tested on i3, for Gnome `man feh` recommends using `gsettings set org.gnome.desktop.background picture-uri file:///path` instead.
- (Optional) [`zoom`](https://zoom.us/) This program can change the virtual background you use on zoom
- (Optional)(Experimental) [`teams-for-linux`](https://github.com/IsmaelMartinez/teams-for-linux) This program can change the virtual background you use on Teams. **This is highly experimental, refer to [`./teams/README.md`](./teams/README.md) for more details.**

## Installation (Linux)

1. Clone the repo and run the `post-install.sh` script. The script will add a line to the current user's crontab to run NWotD every hour.
1. Change the config in `index.sh`
    1. `WALLPAPER_DIR` must be an existing directory. Last downloaded wallpapers are stored there.
    1. `ZOOM_BACKGROUND_PATH` is the path to the virtual background file in zoom. You need to set a virtual background through the application first to create the image with a random name. Use this random name in the variable.

## Installation (macOS)

1. Clone the repo and create the wallpaper directory: `mkdir ~/.wallpaper`
1. (Optional, for Zoom) Add one custom virtual background in Zoom through the application. Zoom stores it in `~/Library/Application Support/zoom.us/data/VirtualBkgnd_Custom/` with a random `{...}` name. Put that name in `ZOOM_BACKGROUND_PATH` in `index.sh`. Until you do, the zoom step is skipped with a message in the log.
1. Run `./post-install.sh`. It installs a launchd agent (`~/Library/LaunchAgents/com.nwotd.wallpaper.plist`) that runs `index.sh -w -z` at login and every hour, catching up after sleep. Logs go to `~/Library/Logs/nwotd.log`. Running it again just reloads the agent.

### How the wallpaper is set on every Space

macOS keeps a wallpaper for every Space (Desktop 1, Desktop 2, ...), and no public API reaches the Spaces that are not on screen. Setting the picture with System Events only changes the active Space, and turns **System Settings → Wallpaper → Show on all Spaces** off.

So `index.sh` uses [`macos-wallpaper.js`](./macos-wallpaper.js) to edit the store where macOS keeps these settings, `~/Library/Application Support/com.apple.wallpaper/Store/Index.plist`. It sets the picture for all Spaces and displays, including the ones you create later, then restarts `WallpaperAgent`. The screen may flash briefly.

Notes:

- A wallpaper you picked for a single Space or display is replaced at the next update.
- Apple does not document this store, so a macOS update may break it. If the layout is not recognised, the script leaves it alone and logs `Failed to set wallpaper`. The store as it was before the last change is kept next to it, in `Index.plist.nwotd-backup`.
- To uninstall: `launchctl bootout gui/$(id -u)/com.nwotd.wallpaper && rm ~/Library/LaunchAgents/com.nwotd.wallpaper.plist`

## Startup configuration (Linux)

With i3 you can configure the script to run on start up by adding the following line in your `$HOME/.config/i3/config` file:

```
exec_always --no-startup-id /path/to/NWotD/index.sh -w >> /var/log/nwotd.log 2>&1
```

## Usage

The script supports some parameter to tweak its actions:

- `-f` (`force`) By default the script doesn't run if `$TODAY_WP_PATH` is less than 12h old, `-f` prevents that
- `-z` (`zoom`) Update the `$ZOOM_BACKGROUND_PATH` file
- `-w` (`wallpaper`) Update the wallpaper (`feh` on Linux, every Space on macOS)

## Tests

`bash tests/run.sh` runs the tests (plain bash, no dependency). They stub external commands, so they run offline on any OS. The tests of `macos-wallpaper.js` edit a temporary store and are skipped outside macOS.
