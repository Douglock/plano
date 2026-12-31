# Changelog

## 0.9.7 (2026-12-31)

### Fixed
- **Scrolling never waits for Plano.** With the strip on, an app that was slow to answer could hold up scrolling in every app for a moment, and macOS would then pause the strip's gestures. Plano now reads them separately from its work on the windows, and the strip catches up with your fingers.

## 0.9.6 (2026-12-30)

### Changed
- **Drop a window anywhere.** Dragging a window on the strip always shows where it will go: on the left or the right of another, above it or below it, on any display. Two windows let go side by side share the display when their widths don't fit on it together. When one window fills the display, drag it to a side or to the bottom to bring its neighbour in.

### Fixed
- The mark no longer disappears where the window would have landed past the edge of the display.
- A window dragged to a smaller display stays there, even when macOS resizes it.

## 0.9.5 (2026-12-29)

### Changed
- **The strip uses the whole display.** Windows that don't reach the edges grow to fill it, and so does a window alone. Give one a width and it keeps it, while the others take the room left. When there is no room for all, each goes back to its own width and the strip scrolls.
- The width key goes on from the width you see.

## 0.9.4 (2026-12-28)

### Added
- **Automatic updates.** Once a day Plano asks its site for the latest version and tells you when there is one. You choose when to install, and Plano downloads, replaces itself and reopens. Turn the check off in Settings → General.

### Changed
- Plano is now signed with a certificate of its own, the same in every version. Coming from 0.9.3 or earlier, macOS asks for the window permission once more.

### Fixed
- Turning off “Open each app at the width you last gave it” forgets the saved widths again.

## 0.9.3 (2026-12-25)

### Added
- **Drag an icon in the strip's row** to put its column somewhere else. The other icons make room as you go, and Undo puts the order back.

## 0.9.2 (2026-12-25)

### Added
- **Go to a window by name.** Type part of its title or its app in the palette and press Return, even if it's minimized, hidden or out of view on the strip.
- The strip remembers each app's width display by display. On a display where you never sized it, a window keeps the width it has on the other one. Widths from 0.9.1 are learned again.

### Fixed
- Closing or minimizing the window in use no longer sends the strip back to its start: the window beside it takes over, and one that opens in its place stays there.
- A window that refuses a size for a moment (leaving full screen, for example) no longer leaves its column stuck wide.
- Plugging in a display no longer rearranges the windows of a workspace you opened days ago or have since left.
- Quick layouts try again around an app that won't get smaller, and name it when it doesn't fit.
- When a workspace's layout doesn't fit, Plano says that Automatic was used.
- Turning automatic tiling on keeps each window near where it was.
- The first guide says why Plano needs access and moves on by itself once you allow it.
- <kbd>⌘</kbd><kbd>⌫</kbd> in the palette deletes a workspace only when the field is empty. With text, it clears the text.
- An open update notice no longer pauses Plano, and an app that hangs holds it up for less time.
- Fixed the error that kept 0.9.1 from building with Swift 6.0 and 6.1.

## 0.9.1 (2026-12-25)

### Added
- Point at an icon in the strip's row to see the window's name. Two windows of the same app no longer look alike.
- On the strip, each app opens at the width you last gave it. You can turn this off in Settings.

### Fixed
- **Check for Updates** works in the downloaded app: it asks GitHub for the latest version when you choose it.
- With the strip or automatic tiling on, Plano does less work each time it looks for new windows.
- A window that was almost entirely off the screen, or whose title bar was on a display that is gone, comes back into view when the strip or a saved workspace lets go of it.
- **Undo** on the strip leaves windows opened since then at the width they had.

### Changed
- Moving along the strip is no longer written to the log.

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
