"""Finder layout, loaded by dmgbuild from the root of the checkout."""
import os

format = "UDZO"
filesystem = "HFS+"
files = [os.path.abspath("build/FlashDive.app")]
symlinks = {"Applications": "/Applications"}
icon = os.path.abspath("AppIcon.icns")
background = os.path.abspath("build/Install.png")
window_rect = ((160, 160), (640, 380))
icon_size = 106
text_size = 13
icon_locations = {"FlashDive.app": (181, 222), "Applications": (459, 222)}
show_toolbar = False
show_sidebar = False
show_status_bar = False
default_view = "icon-view"
