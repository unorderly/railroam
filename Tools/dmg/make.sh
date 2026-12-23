#!/bin/zsh
# Packs the app into a disk image, next to a link to the Applications folder:
#
#   Tools/dmg/make.sh Railroam.app Railroam.dmg
#
# The app goes into a copy of template.dmg. Finder only finds the picture of the window on the very
# volume it was set for, so a new volume wouldn't show it. See layout.py for how to change it.
set -euo pipefail

work=$(mktemp -d)
volume=$work/volume
trap 'hdiutil detach -quiet -force "$volume" 2> /dev/null || true; rm -rf "$work"' EXIT

hdiutil convert -quiet "${0:A:h}/template.dmg" -format UDRW -o "$work/image.dmg"
# Room for the app. What stays empty takes no space in the end.
hdiutil resize -quiet -size 100m "$work/image.dmg"
hdiutil attach -quiet -nobrowse -mountpoint "$volume" "$work/image.dmg"
ditto "$1" "$volume/Railroam.app"
rm -rf "$volume"/.fseventsd "$volume"/.Trashes
hdiutil detach -quiet "$volume"
hdiutil convert -quiet "$work/image.dmg" -format ULFO -ov -o "$2"
