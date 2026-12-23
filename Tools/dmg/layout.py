# The window of the disk image, as settings for dmgbuild (https://dmgbuild.readthedocs.io).
# Only needed to change the layout or the picture. Tools/dmg/make.sh uses the result:
#
#   dmgbuild -s Tools/dmg/layout.py -D app=/Applications/Railroam.app Railroam Tools/dmg/template.dmg
import os

symlinks = {"Applications": "/Applications"}
# background.svg in both resolutions
background = os.path.join("Tools", "dmg", "background.tiff")
icon = os.path.join(defines["app"], "Contents", "Resources", "Railroam.icns")
format = "ULFO"

# With the title bar. The picture is larger, in case that gets higher.
window_rect = ((300, 300), (640, 388))
default_view = "icon-view"
icon_size = 128
text_size = 13
icon_locations = {
    "Railroam.app": (170, 180),
    "Applications": (470, 180),
    # Out of sight, also for people who see hidden files.
    ".background.tiff": (170, 900),
    ".VolumeIcon.icns": (470, 900),
}
