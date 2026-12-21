#!/usr/bin/env bash

set -e

# OS detection: "Darwin" is macOS, anything else follows the Linux path.
# NWOTD_OS overrides the detection (used by tests).
OS="${NWOTD_OS:-$(uname -s)}"

# Config
WALLPAPER_DIR="$HOME/.wallpaper"
# Zoom custom virtual background file. Add a custom background in Zoom first,
# then replace the {...} part with the name of the file Zoom created.
if [ "$OS" = "Darwin" ]; then
    ZOOM_BACKGROUND_PATH="$HOME/Library/Application Support/zoom.us/data/VirtualBkgnd_Custom/{REPLACE-WITH-YOUR-BACKGROUND-ID}"
else
    ZOOM_BACKGROUND_PATH="$HOME/.zoom/data/VirtualBkgnd_Custom/{a9e6f18c-18d7-4d29-a4b9-758f3f87256b}"
fi
TODAY_WP_PATH="${WALLPAPER_DIR}/today_wallpaper"
# Latest APOD entry. The legacy api.nasa.gov APOD API was retired in December 2026.
# No API key needed. Note: "url" is the article page, the image is in "hdurl".
APOD_FEED_URL="https://science.nasa.gov/wp-json/wp/v2/apod-basic?per_page=1"

# Arguments
force=false
do_zoom=false
do_wallpaper=false
while getopts 'fzw' name
do
    case $name in
        'f') force=true;;
        'z') do_zoom=true;;
        'w') do_wallpaper=true;;
        ?)   echo "Usage: [-f] force [-z] (update zoom) [-w] (update wallpaper)"
             echo '      -f: By default the script doesnt run if $TODAY_WP_PATH is less than 12h old, -f prevents that'
             echo '      -z: Update the $ZOOM_BACKGROUND_PATH file'
             echo '      -w: Update the wallpaper (feh on Linux, System Events on macOS)'
            exit 2;;
    esac
done

echom() {
    echo "nwotd [$(date +"%Y/%m/%d %H:%M:%S")] $*"
}

fileIsImage() {
    if file "$1" |grep -qE 'image|bitmap'; then
        return 0;
    fi
    return 1;
}

fileIsOld() {
    local filepath="$1"

    # Check if file exists and is accessible
    if [ ! -f "$filepath" ]; then
        return 0
    fi

    # Get modification time in seconds since epoch
    local mod_time
    if [ "$OS" = "Darwin" ]; then
        mod_time=$(stat -f %m "$filepath")
    else
        mod_time=$(stat -c "%Y" "$filepath")
    fi
    local now
    now=$(date +%s)
    local twelve_four_hours=$((12 * 60 * 60))

    if (( now - mod_time > twelve_four_hours )); then
        # File is more than 12 hours old
        return 0
    fi

    return 1
}

# Download today's image. Returns 1 (and changes nothing) when the feed is
# unavailable, today's entry is not an image, or the download is not an image.
downloadImage() {
    local todayDetails media_type imageURL imageName
    if ! todayDetails=$(curl -sf -m 60 "$APOD_FEED_URL"); then
        echom "APOD feed unavailable: $APOD_FEED_URL"
        return 1
    fi
    if ! media_type=$(jq -er '.[0].media_type' <<< "$todayDetails" 2>/dev/null); then
        echom "Unexpected answer from the APOD feed"
        return 1
    fi
    if [ "$media_type" != 'image' ]; then
        echom "Today's APOD is not an image ($media_type)"
        return 1
    fi
    if ! imageURL=$(jq -er '.[0].hdurl' <<< "$todayDetails" 2>/dev/null); then
        echom "No image URL in the APOD feed"
        return 1
    fi
    imageName=${imageURL//*\//} # Replace everything until last slash by nothing

    imagePath="${WALLPAPER_DIR}/${imageName}"
    if [ -f "$imagePath" ]; then
        echom "Image already exists $imagePath"
        touch "$imagePath" # Keep it out of deleteOldWallpapers while it is in use
    else
        echom "Download new image to $imagePath"
        if ! curl -sf -m 300 "$imageURL" > "$imagePath"; then
            echom "Failed to download $imageURL"
            rm -f "$imagePath"
            return 1
        fi
    fi

    if fileIsImage "$imagePath" ; then
        TODAY_IMAGE_PATH="$imagePath"
        cp "$imagePath" "$TODAY_WP_PATH"
        return 0
    fi

    echom "$imagePath is not an image"
    rm -f "$imagePath"
    return 1;
}

setWallpaper() {
    if ( ! $do_wallpaper ); then
        echom 'Skip wallpaper update'
        return 0;
    fi

    echom 'Update wallpaper'
    if [ "$OS" = "Darwin" ]; then
        # Use the dated file: macOS caches wallpapers by path and would not
        # refresh a file overwritten in place
        if ! osascript -e "tell application \"System Events\" to tell every desktop to set picture to POSIX file \"$TODAY_IMAGE_PATH\""; then
            echom 'Failed to set wallpaper. Allow control of System Events in System Settings > Privacy & Security > Automation'
            # Mark today's file as old so the next run retries instead of waiting 12h
            touch -t 197001010000 "$TODAY_WP_PATH"
        fi
    else
        feh --bg-scale "$TODAY_WP_PATH"
    fi
    return 0;
}

setZoomBackground() {
    if ( ! $do_zoom ); then
        echom 'Skip zoom update'
        return 0;
    fi

    if [ ! -f "$ZOOM_BACKGROUND_PATH" ]; then
        echom "Zoom background file not found: $ZOOM_BACKGROUND_PATH. Add a custom background in Zoom first, then set ZOOM_BACKGROUND_PATH in index.sh"
        return 0;
    fi

    echom 'Update zoom'
    cp "$TODAY_WP_PATH" "$ZOOM_BACKGROUND_PATH"
    return 0;
}

deleteOldWallpapers() {
    nbDeletions=$(find "$WALLPAPER_DIR" -mtime +3 | wc -l)
    echom "Delete $nbDeletions files"
    find "$WALLPAPER_DIR" -mtime +3 -delete
}

checkWallpaperDirectory() {
    if [ ! -d "${WALLPAPER_DIR}" ]; then
        echom "Wallpaper directory doesn't exist $WALLPAPER_DIR"
        echom "Please create it yourself or check the value of the \$WALLPAPER_DIR variable in the script"
        return 1
    fi
    return 0
}

stopIfNeeded() {
    if ( $force ); then
        echom "Force mode specified. Dont check if file is old"
        return
    fi
    if ! fileIsOld "$TODAY_WP_PATH" ; then
        echom "The wallpaper file is less than 12 hours old. Don't run"
        exit 0
    fi
}

main() {
    echom "New execution"

    checkWallpaperDirectory
    stopIfNeeded

    if ! downloadImage; then
        echom 'Keeping the previous image'
        exit 0
    fi

    setWallpaper
    setZoomBackground
    deleteOldWallpapers

    echom 'Done'
}

# Only run when executed, not when sourced (tests source this file)
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    main
fi
