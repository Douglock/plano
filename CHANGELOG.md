# Changelog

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
