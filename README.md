<div align="center">

<img src="docs/icon.png" width="128" alt="Featherclip icon">

# Featherclip

**Everything you copy. Almost none of your memory.**

A native clipboard history for macOS that runs in about 6 MB.

[**Download for Mac**](../../releases/latest) · macOS 13 or later · Apple silicon and Intel

<br>

<img src="docs/hero.png" width="860" alt="The Featherclip history window, with a preview of the selected clip beside it">

</div>

<br>

<table align="center">
<tr>
<td align="center" width="200"><h2>6 MB</h2>memory in the background</td>
<td align="center" width="200"><h2>0.16 s</h2>to open 500 clips</td>
<td align="center" width="200"><h2>0.5 MB</h2>download</td>
<td align="center" width="200"><h2>0</h2>network connections</td>
</tr>
</table>

## Light by design

Most clipboard managers keep their whole interface loaded all day, for the few
seconds you use it. Featherclip doesn't.

**It only runs what it needs.** A tiny C++ watcher notices when you copy. The
history window is a separate program that starts when you ask for it and hands
back all of its memory when you're done.

**History lives on disk.** Your clips never sit in memory, so 500 of them cost the
same as five.

**It cleans up after itself.** Even a large image is read by a short-lived helper,
so one big copy doesn't leave the app bigger than before.

## Made for the way you work

- **Find anything.** Press <kbd>⇧</kbd><kbd>⌘</kbd><kbd>C</kbd> and start typing.
- **See all of it.** Hold the pointer over a clip to preview the full text or image.
- **Know where it came from.** Every clip shows the app you copied it from.
- **Keep the formatting, or don't.** <kbd>↩</kbd> pastes as copied. <kbd>⇧</kbd><kbd>↩</kbd> pastes plain text.
- **Screenshots included.** Take one and it's in your history, even when macOS saves it as a file.
- **Pin what matters.** Pinned clips stay at the top and are never cleared automatically.

## Private from the start

Featherclip has no account, no analytics and no networking code. Copies that
password managers mark as private are never saved. Your history stays on your Mac,
in a folder only your user account can read. It is not encrypted.

## How it compares

| | Memory in use | Download | History kept | Price |
|:--|:--|:--|:--|:--|
| **Featherclip** | **6 MB** ¹ | **0.5 MB** | **500 clips, plus pinned** | **Free** |
| Maccy | 879 MB ² | 5.3 MB | 200 clips by default | Free, open source |
| Clipy | Not measured | 14.8 MB | 30 clips by default | Free, open source |
| Flycut | Not measured | 1.3 MB | 40 clips by default | Free, open source |
| Paste | Not measured | — | — | $29.99 a year or $89.99 once |
| Raycast | Not measured | — | 3 months; longer with Pro | Free, with a paid plan |
| Alfred | Not measured | — | Up to 3 months | £40 Powerpack |
| Spotlight | Built into macOS | None | Up to 7 days | Included with macOS 26 |

<sub>
Facts checked December 2026 against each project's releases, source code or product page; Spotlight's from press coverage of macOS 26.1. A dash means we couldn't confirm it.<br>
¹ Version 1.1.0, shortly after launch. The optional menu bar icon adds about 13 MB, and the history window uses 25 to 30 MB while it's open.<br>
² Version 2.3.0 after 13 days of real use, so not a like-for-like test. Maccy has improved its memory use since, and 2.8.0 fixes a leak that affected every history item. We haven't measured it.
</sub>

**When another app is the better choice:** Paste syncs with your iPhone. Raycast and
Alfred are complete launchers. Maccy has more settings and a much longer track record.

### Measure it yourself

```bash
footprint $(pgrep -x Featherclip) | grep phys_footprint
```

Measured on a MacBook Pro with M4 Pro and macOS 27.0.1. Memory is the physical
footprint, the figure Activity Monitor shows. Opening time is the median of 12 launches
with 500 clips, from starting the picker to its window being on screen; the first launch
took 0.42 s.

## Install

1. [Download the DMG](../../releases/latest) and drag Featherclip to Applications.
2. Open it. macOS will block it the first time, because the app isn't notarized by Apple.
3. Go to **System Settings → Privacy & Security** and click **Open Anyway**.
4. Choose whether to show it in the menu bar and start it at login.

macOS may then ask for two permissions. **Accessibility** lets Featherclip paste for you;
without it, choosing a clip copies it and you press <kbd>⌘</kbd><kbd>V</kbd>. **Folder
access** lets it pick up your screenshots.

## Keyboard shortcuts

| Press | To |
|:--|:--|
| <kbd>⇧</kbd><kbd>⌘</kbd><kbd>C</kbd> | Open or close the history |
| <kbd>↑</kbd> <kbd>↓</kbd> | Move through clips |
| <kbd>↩</kbd> | Paste with formatting |
| <kbd>⇧</kbd><kbd>↩</kbd> | Paste as plain text |
| <kbd>⌘</kbd><kbd>1</kbd> to <kbd>⌘</kbd><kbd>9</kbd> | Paste that clip |
| <kbd>⌥</kbd><kbd>P</kbd> | Pin or unpin |
| <kbd>⌥</kbd><kbd>⌫</kbd> | Delete |
| <kbd>esc</kbd> | Close |

You can also click the menu bar icon, or open the app again. Right-click the icon to hide
it or quit.

<details>
<summary><b>Change the shortcut</b></summary>

<br>

Set a key code and the sum of its modifiers (⌘ 256, ⇧ 512, ⌥ 2048, ⌃ 4096), then restart
the app. For <kbd>⌥</kbd><kbd>⌘</kbd><kbd>V</kbd>:

```bash
defaults write local.featherclip hotkeyCode -int 9
defaults write local.featherclip hotkeyModifiers -int 2304
```

</details>

<details>
<summary><b>Storage and limits</b></summary>

<br>

- Keeps the newest 500 unpinned clips, up to 1 GB in total and 64 MB each.
- Clips are stored in `~/Library/Application Support/Featherclip`.
- To remove Featherclip, quit it, then delete the app and that folder.

</details>

<details>
<summary><b>How screenshots work</b></summary>

<br>

- If the floating thumbnail is on, macOS saves the file once it goes away, so the clip can appear then.
- If you copied something else in the meantime, the screenshot goes to your history and your clipboard is left alone.
- With several displays, each one is saved, and the main one goes on the clipboard.

</details>

## For developers

About 1,500 lines of C++ and Objective-C++, with no third-party dependencies. You need
Apple's Command Line Tools.

```bash
make        # build/Featherclip.app
make dmg    # the installer
```

| Process | Runs | Memory | Source |
|:--|:--|:--|:--|
| Watcher | Always | 6 MB | [`src/watcher.cpp`](src/watcher.cpp) |
| History window | While open | 25 to 30 MB | [`src/picker.mm`](src/picker.mm) |
| Menu bar icon | If turned on | 13 MB | [`src/menu.mm`](src/menu.mm) |

The watcher never starts AppKit, Apple's interface framework, or creates a window, which is
what keeps it small. (macOS maps the shared library in by itself; the figures include that.)
Each clip is one file, described in [`src/store.h`](src/store.h). Builds are signed ad hoc,
so macOS asks for permissions again after each rebuild.
