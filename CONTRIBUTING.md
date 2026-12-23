### Contributing

Bug reports, ideas and pull requests are welcome.

**Reporting a bug.** Open an issue with your macOS version, your Featherclip version, and
the steps that cause it. Please don't paste private clipboard content.

**Changing the code.** You need Apple's Command Line Tools. Run `make`, then open
`build/Featherclip.app`. Quit any installed copy first, because only one can run at a time.

| File | What it does |
|:--|:--|
| `src/watcher.cpp` | Always running. Saves clips and handles the shortcut |
| `src/picker.mm` | The history window |
| `src/menu.mm` | The optional menu bar icon |
| `src/store.h` | The clip file format |
| `src/prefs.h` | Settings |

To try a change without touching your own history, set `FEATHERCLIP_DIR` to an empty folder
and `FEATHERCLIP_PREFS` to a test name such as `local.featherclip.test`.

**Keep it light.** The watcher should stay near 4 MB. If your change affects it, include the
before and after in your pull request:

```bash
footprint $(pgrep -x Featherclip) | grep phys_footprint
```
