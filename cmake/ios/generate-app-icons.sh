#!/bin/sh
# ============================================================================
#  cmake/ios/generate-app-icons.sh -- Home Screen icon for the reVC iOS bundle
# ============================================================================
#
#  Usage: generate-app-icons.sh <path to reVC.app>
#
#  iOS resolves the app icon through CFBundleIconFiles / CFBundleIcons (see
#  cmake/ios/Info.plist.in), which point at loose PNGs in the bundle root.
#  This port has no asset catalog: adding one would need an actool pass and an
#  Assets.car, which a plain CMake bundle does not produce, and a CFBundleIconName
#  without that catalog makes SpringBoard show a blank icon.
#
#  The pre-rendered, opaque icons live in res/images/ios/ (flattened from
#  res/images/logo_1024.png so the transparent corners are not drawn as black).
#  If one is missing, it is regenerated with sips, which every macOS/Xcode
#  install ships, so a fresh checkout or a CI run still gets an icon.
# ============================================================================
set -eu

if [ "$#" -ne 1 ]; then
    echo "usage: $0 <path to the .app bundle>" >&2
    exit 2
fi

APP_DIR=$1
if [ ! -d "$APP_DIR" ]; then
    echo "generate-app-icons: '$APP_DIR' is not a directory" >&2
    exit 1
fi

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
IMAGE_DIR=$SCRIPT_DIR/../../res/images
MASTER_ICON=$IMAGE_DIR/logo_1024.png
PRERENDERED_DIR=$IMAGE_DIR/ios

# <file name>:<edge length in pixels>. The names follow UIKit's loose-icon
# lookup: CFBundleIconFiles holds the base name ("AppIcon60x60") and the system
# appends @2x/@3x (and ~ipad) when it picks the file for the device.
ICONS="
AppIcon60x60.png:60
AppIcon60x60@2x.png:120
AppIcon60x60@3x.png:180
AppIcon76x76.png:76
AppIcon76x76@2x.png:152
AppIcon76x76@2x~ipad.png:152
AppIcon83.5x83.5@2x.png:167
AppIcon83.5x83.5@2x~ipad.png:167
AppIcon1024.png:1024
"

for entry in $ICONS; do
    icon_name=${entry%%:*}
    icon_size=${entry##*:}
    destination=$APP_DIR/$icon_name
    if [ -f "$PRERENDERED_DIR/$icon_name" ]; then
        cp -f "$PRERENDERED_DIR/$icon_name" "$destination"
    elif [ -f "$MASTER_ICON" ] && command -v sips >/dev/null 2>&1; then
        sips -s format png -z "$icon_size" "$icon_size" \
            "$MASTER_ICON" --out "$destination" >/dev/null
    else
        echo "generate-app-icons: cannot create $icon_name" \
             "(no pre-rendered icon and sips is unavailable)" >&2
        exit 1
    fi
done

echo "generate-app-icons: Home Screen icons installed in $APP_DIR"
