<p align="center"><img src="docs/banner.svg" alt="Plano: your windows, in place" width="100%"></p>

<p align="center">
  <a href="https://github.com/Douglock/plano/actions/workflows/test.yml"><img src="https://github.com/Douglock/plano/actions/workflows/test.yml/badge.svg" alt="Tests"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-241f3d" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Swift-6-f05138" alt="Swift 6">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-967fdf" alt="MIT License"></a>
</p>

<p align="center"><a href="https://github.com/Douglock/plano/releases/latest/download/Plano.dmg"><b>Download</b></a> · <a href="https://plano.theds.com.br/">Website</a> · <a href="README.pt-BR.md">Português</a></p>

Plano is a window manager that lives in the Mac menu bar. It arranges the windows you have open with one shortcut, and remembers groups of windows so a whole project comes back at once.

## What it does

- **Arrange the desk.** Press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>O</kbd> and the visible windows take a tidy layout: main on the left, columns, rows or grid. You choose the default for 2, 3, and 4 or more windows.
- **Save workspaces.** Pick the windows for a project, give it a name, and open it later with <kbd>⌃</kbd><kbd>⌥</kbd><kbd>1</kbd> to <kbd>9</kbd>.
- **Work with Stage Manager.** Layouts stop before the strip of recent apps, and a workspace brings its windows together on one stage.
- **Tile automatically.** Turn it on and the grid adapts as windows open and close. Drag a window to swap places, or drag an inner edge to resize its neighbors.
- **Scroll a strip of windows.** Press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>0</kbd> and windows stand side by side on a strip that can be wider than your display. A new one opens beside the one you're using, and the strip scrolls instead of squeezing the others. Windows that don't reach the edges grow to fill the display. Each app comes back at the width you last gave it. Turn it off and every window goes back to where it was.
- **Respect minimum sizes.** Plano learns how small each app allows its window to get and fits the layout around it, so windows don't overlap by surprise.
- **Undo.** Every quick layout can be undone, and "Show All Windows" brings back whatever Plano moved or hid.

The interface is in English and Brazilian Portuguese.

## Shortcuts

| Keys | Action |
| --- | --- |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>O</kbd> | Arrange the visible windows |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>P</kbd> | Open the palette. Type a window’s name to go to it |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>1</kbd>–<kbd>9</kbd> | Open a saved workspace |
| <kbd>Tab</kbd> in the palette | Try the next layout that fits |
| <kbd>⌘</kbd><kbd>S</kbd> in the palette | Save the workspace's current layout |
| <kbd>⌥</kbd><kbd>1</kbd>–<kbd>9</kbd> in the palette | Leave a window out of the layout, or bring it back |

The first two can be changed in Settings. There you can also turn on snapping keys, such as <kbd>⌃</kbd><kbd>⌥</kbd><kbd>←</kbd> for the left half.

### On the strip

These work while the strip is on, and each one can be changed or cleared in Settings.

| Keys | Action |
| --- | --- |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>0</kbd> | Turn the strip on or off |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>←</kbd> <kbd>→</kbd> | Go to the column beside |
| Three fingers sideways, or the mouse's side wheel | Move along the strip |
| <kbd>⌥</kbd> and two fingers, or the main mouse wheel | The same, holding a key |
| Point at an icon in the row at the bottom | See that window's name |
| Click it | Go to that window |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⇧</kbd><kbd>←</kbd> <kbd>→</kbd> | Move the column |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>R</kbd> / <kbd>F</kbd> | Next width / full width and back |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>S</kbd> / <kbd>⇧</kbd><kbd>S</kbd> | Stack into the next column / take out |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>T</kbd> | Show a stack as tabs |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>L</kbd> | Let a window float off the strip, or bring it back |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>N</kbd> | Send the window to the next display |
| <kbd>⌃</kbd><kbd>⌘</kbd><kbd>1</kbd>–<kbd>6</kbd>, <kbd>←</kbd>, <kbd>→</kbd> | Layout pictures |

Stage Manager gives every new window a stage of its own, so the strip works best with it paused. Plano asks the first time and turns it back on afterwards. If you keep both, the strip scrolls the windows of the current stage.

## Install

**[Download Plano.dmg](https://github.com/Douglock/plano/releases/latest/download/Plano.dmg)** (macOS 14 or later, Apple Silicon and Intel)

1. Open the DMG, drag Plano to Applications and open it.
2. macOS says it can't check the app. Close the message.
3. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. You only do this once.
4. Allow Plano to control windows in **Privacy & Security → Accessibility** (on macOS 27.3 or later, **System & App Protection Override**).

macOS shows that message because Plano isn't notarized, which needs a paid Apple developer account. The code is all here if you'd rather check it or build it yourself. Plano tells you when there is a new version and installs it when you say so. Coming from 0.9.3 or earlier, download the DMG once more and allow step 4 again.

### Build it yourself

You need Apple's developer tools (`xcode-select --install`).

```sh
git clone https://github.com/Douglock/plano.git
cd plano
make dmg
```

The result is `build/Plano.dmg`. To keep the window permission between builds, sign every build with the same certificate:

```sh
PLANO_SIGN_IDENTITY="Apple Development: Your Name" make dmg
```

## Privacy

Plano has no account and no analytics. Everything stays on your Mac:

- `~/Library/Application Support/Plano/rooms.json` holds your workspaces, including window titles. You can read and edit it.
- `~/Library/Application Support/Plano/strip.json` remembers where each window was before the strip, so it can go back even after a crash.
- `~/Library/Logs/Plano/rooms.log` is a local log for troubleshooting. It can contain app names and window titles, so check it before sharing.

Plano goes online only for updates: once a day it asks plano.theds.com.br for the latest version, and downloads it from GitHub if you choose to install. Turn the daily check off in **Settings → General**. A copy you build yourself only looks when you choose **Tools → Check for Updates**.

## How it's built

Plano is written in Swift with AppKit and no Xcode project.

- `Sources/RoomsCore` is pure logic: layouts, matching windows to workspaces, storage. It has no AppKit and is covered by tests.
- `Sources/Rooms` is the app: palette, menu, settings, and the engine that moves windows through the Accessibility API.

A few features rely on private macOS interfaces, such as finding a window's number and moving windows between desktops. They can change in a macOS update.

Want to help? Start with [CONTRIBUTING.md](CONTRIBUTING.md).

## Support Plano

Plano is free. If it saves you time, you can support its development with any amount.

- [Card, Apple Pay or Google Pay, in US dollars](https://donate.stripe.com/fZufZg2Iydq73B9a2Z9Ve04)
- [Pix or card, in Brazilian reais](https://donate.stripe.com/8x2eVc82S85N3B92Ax9Ve03)

There are free ways to help too. See [SUPPORT.md](SUPPORT.md).

<p align="center">
  <a href="https://donate.stripe.com/fZufZg2Iydq73B9a2Z9Ve04"><img src="https://img.shields.io/badge/Support_Plano-7c5cd6?style=for-the-badge&logo=stripe&logoColor=white" alt="Support Plano"></a>
  <a href="https://x.com/dougsanx"><img src="https://img.shields.io/badge/Follow_on_X-000000?style=for-the-badge&logo=x&logoColor=white" alt="Follow on X"></a>
  <a href="https://www.instagram.com/dougsan/"><img src="https://img.shields.io/badge/Follow_on_Instagram-E4405F?style=for-the-badge&logo=instagram&logoColor=white" alt="Follow on Instagram"></a>
</p>

## Credits

Plano started from [Rooms](https://github.com/saragordic/rooms) by Sara Gordić. It includes [Sparkle](https://sparkle-project.org). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Made in Brazil by [Doug San](https://github.com/Douglock), who also runs [THEDS](https://theds.com.br/). Released under the [MIT License](LICENSE).
