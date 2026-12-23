<div align="center">

<img src="docs/icon.png" width="128" alt="">

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/name-dark.png">
  <img src="docs/name-light.png" width="240" alt="Featherclip">
</picture>

**Everything you copy. Almost none of your memory.**

An open-source clipboard history for Mac that runs in 4 MB.

[![MIT license](https://img.shields.io/badge/license-MIT-black?style=flat-square)](LICENSE)
![macOS 13 or later](https://img.shields.io/badge/macOS-13%2B-black?style=flat-square)
![Written in C++](https://img.shields.io/badge/C%2B%2B-20-black?style=flat-square)

[**Download**](../../releases/latest)

<br>

<img src="docs/hero.png" width="860" alt="The Featherclip history window, with a preview of the selected clip beside it">

</div>

<br>

### Made for the way you work

- **Find anything.** Press <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>C</kbd> and start typing.
- **See all of it.** Point at a clip to preview the full text or image.
- **Keep the formatting, or don't.** Paste as copied, or as plain text.
- **Screenshots included.** Take one and it's in your history.
- **Pin what matters.** Pinned clips stay at the top.
- **Private.** No account, no analytics, no network connections. Passwords marked as private by your password manager are never saved.

### Light by design

A tiny C++ watcher notices when you copy. Your clips live on disk, so 500 cost the same
memory as five. The window runs only when you need it, and reopens in about a hundredth
of a second if you used it in the last minute.

We gave four open-source apps the same 200 copies on the same Mac:

| | Memory | Processor time | Download |
|:--|--:|--:|--:|
| **Featherclip** | **4 MB** | **3 s** | **0.5 MB** |
| Flycut 1.9.6 | 63 MB | 2.5 s | 1.3 MB |
| Clipy 1.4.2 | 176 MB | 17 s | 14.8 MB |
| Maccy 2.8.0 | 203 MB | 66 s | 5.3 MB |

Featherclip's optional menu bar icon adds 10 MB. The other apps' figures include theirs.

### Install

1. [Download Featherclip](../../releases/latest) and drag it to Applications.
2. Open it. macOS will block it, because the app isn't notarized by Apple.
3. Go to **System Settings → Privacy & Security** and click **Open Anyway**.

Allow **Accessibility** so Featherclip can paste for you, and **folder access** so it can
pick up your screenshots. Requires macOS 13 or later.

### Build from source

You need Apple's Command Line Tools. There are no other dependencies.

```bash
git clone https://github.com/anomic30/featherclip.git
cd featherclip
make
open build/Featherclip.app
```

### Shortcuts

| Press | To |
|:--|:--|
| <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>C</kbd> | Open or close |
| <kbd>↩</kbd> | Paste |
| <kbd>⇧</kbd> <kbd>↩</kbd> | Paste as plain text |
| <kbd>⌘</kbd> <kbd>1</kbd> – <kbd>9</kbd> | Paste that clip |
| <kbd>⌥</kbd> <kbd>P</kbd> | Pin or unpin |
| <kbd>⌥</kbd> <kbd>⌫</kbd> | Delete |

<details>
<summary><b>Change the shortcut</b></summary>

<br>

Set a key code and the sum of its modifiers (⌘ 256, ⇧ 512, ⌥ 2048, ⌃ 4096), then restart
the app. For <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>V</kbd>:

```bash
defaults write local.featherclip hotkeyCode -int 9
defaults write local.featherclip hotkeyModifiers -int 2304
```

</details>

<details>
<summary><b>Storage and removal</b></summary>

<br>

Featherclip keeps the newest 500 unpinned clips, up to 1 GB in total and 64 MB each, in
`~/Library/Application Support/Featherclip`. Only your user account can read them, but they
are not encrypted. To remove Featherclip, quit it, then delete the app and that folder.

</details>

<details>
<summary><b>How we tested</b></summary>

<br>

One run on 23 December 2026, on a MacBook Pro with M4 Pro and macOS 27.0.1, using
Featherclip 1.2.0 and default settings. All four apps ran at the same time and started
empty, using copies re-signed under test names. Each received 190 pieces of text and 10
images, and memory was read 25 seconds after the last one.

Featherclip's processor time is an upper estimate that includes its helper processes.
Flycut keeps only text. Maccy also reads the text inside images. Featherclip's window uses
about 20 MB while it's open and for up to a minute after.

</details>

### Contributing

Bug reports, ideas and pull requests are welcome. Start with the
[contributing guide](CONTRIBUTING.md).

### License

[MIT](LICENSE)
