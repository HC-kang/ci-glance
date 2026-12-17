# dmgbuild 설정. scripts/package.sh가 부른다.
# 아이콘 자리는 scripts/make-dmg-background.swift의 left, right와 맞춘다.
app = defines["app"]  # noqa: F821
files = [app]
symlinks = {"Applications": "/Applications"}
icon = "Sources/Resources/AppIcon.icns"
background = "scripts/dmg/background.tiff"
format = "UDZO"
filesystem = "HFS+"
window_rect = ((200, 140), (640, 400))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
icon_size = 112
text_size = 13
icon_locations = {"CIGlance.app": (170, 190), "Applications": (470, 190)}
