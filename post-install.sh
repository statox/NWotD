#!/usr/bin/env bash
set -e

which jq >/dev/null 2>/dev/null || (echo 'Missing dependency jq' && exit 1)

WALLPAPER_DIR="$HOME/.wallpaper"
if [ ! -d "$WALLPAPER_DIR" ]; then
    echo "Please create wallpaper directory: $WALLPAPER_DIR"
    exit 1
fi

SCRIPT_DIR=$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )

# macOS: run NWotD hourly (and at login) with a launchd agent.
# launchd runs inside the user's session, so the wallpaper can be set, and it
# catches up on missed runs after sleep.
installLaunchAgent() {
    local label='com.nwotd.wallpaper'
    local plist="$HOME/Library/LaunchAgents/$label.plist"
    local logFile="$HOME/Library/Logs/nwotd.log"
    local domain
    domain="gui/$(id -u)"

    mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
    touch "$logFile"

    # Paths are written as-is into the XML: a repo path containing &, < or > would need escaping
    cat > "$plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$label</string>
    <key>ProgramArguments</key>
    <array>
        <string>$SCRIPT_DIR/index.sh</string>
        <string>-w</string>
        <string>-z</string>
    </array>
    <key>StartInterval</key>
    <integer>3600</integer>
    <key>RunAtLoad</key>
    <true/>
    <key>StandardOutPath</key>
    <string>$logFile</string>
    <key>StandardErrorPath</key>
    <string>$logFile</string>
</dict>
</plist>
EOF

    # Reload so re-running this script is harmless and picks up changes
    launchctl bootout "$domain/$label" 2>/dev/null || true
    launchctl bootstrap "$domain" "$plist"
    echo "Launch agent installed: $plist"
    echo "Logs: $logFile"
}

# Linux: add a line in the user's crontab to run the script periodically
#
# This should be idempotent and only add the line if it doesnt exist
# (This is why we add a "header" line, to check if the script run already)
installCron() {
    LOG_FILE='/var/log/nwotd.log'

    if [ ! -f "$LOG_FILE" ]; then
        echo "Please create log file: $LOG_FILE"
        exit 1
    fi

    if [ ! -w "$LOG_FILE" ]; then
        echo "Please make sure log file is writable: $LOG_FILE"
        exit 1
    fi

    # TO READ /!\ I had an issue to make cron.daily work and simply used crontab -e and added this line
    # DISPLAY=:0 is important to solve "Can't open X display" errors with feh
    command="40 * * * * DISPLAY=:0 $SCRIPT_DIR/index.sh -w >> $LOG_FILE 2>&1"
    header='# NWotD - Update wallpaper'
    tmpFile='/tmp/crontab_tmp'

    crontab -l > $tmpFile

    if grep -q "$header" "$tmpFile"; then
        echo 'Header found in crontab. No edition.'
    else
        echo 'Adding command to crontab'
        echo "$header" >> "$tmpFile"
        echo "$command" >> "$tmpFile"
    fi
    crontab $tmpFile
}

if [ "$(uname -s)" = "Darwin" ]; then
    installLaunchAgent
else
    installCron
fi
