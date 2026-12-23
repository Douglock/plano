# Changelog

## 0.9.0 (2026-12-23)

### Added
- **Window strip** (⌃⌥0). Your windows stand side by side on a strip that can be wider than the display. A new one opens beside the one you're using and nothing else changes size. Move along with ⌃⌥← and ⌃⌥→, with three fingers on the trackpad, or with the mouse's side wheel. With ⌥, two fingers or the main wheel work too.
- Six column widths, from a quarter to the full display, and eight layout pictures in the menu.
- Stacks and tabs: put several windows in one column, one above the other or one at a time.
- Drag a window by its title to move it along the strip, or drop it on another to stack them.
- Every strip shortcut can be changed or cleared in Settings.
- A row of icons shows where you are on the strip; click one to go to that window.
- Settings to swipe with three or four fingers, or neither, and to leave the side wheel to your apps.
- Plano can pause Stage Manager while the strip is on. It asks the first time.

### Changed
- Settings are split into General, Windows, Strip and Shortcuts.

## 0.8.4 (2026-12-23)

First open-source release, with a DMG to download.

### Fixed
- ⌃⌥O works again when Stage Manager has apps in its strip.
- An unreadable `rooms.json` is kept under another name before saving, instead of being overwritten.
- Waking the Mac or reconnecting the same displays no longer moves windows. With Stage Manager on, a display change no longer swaps the stage.
- A message fading out no longer closes the one that replaced it.
- Recovery records for windows that no longer exist are dropped.
- Notes in the window picker are translated.

### Changed
- Quick layouts and automatic tiling move windows the same way workspaces do.
