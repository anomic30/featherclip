# Featherclip

A clipboard history for macOS built to use as little memory as possible.

- **Watcher** (`src/watcher.cpp`): always running, C++, no AppKit, about 6 MB.
  Checks the clipboard twice a second and has a short-lived child write new
  clips to disk.
- **Picker** (`src/picker.mm`): starts on the hotkey and exits when closed.
- **Menu bar icon** (`src/menu.mm`): optional, about 13 MB more.

## Install

1. Download the `.dmg` from the latest release and open it.
2. Drag Featherclip onto the Applications folder, then open it from there.
3. The app is not notarized by Apple, so macOS blocks it the first time. Go to
   System Settings → Privacy & Security, scroll down and click **Open Anyway**.
4. Choose whether to show it in the menu bar and start it at login.

Press ⇧⌘C, click the menu bar icon, or open the app again, to show the history.
Right-click the menu bar icon to hide it or quit. Both choices, "Clear
history" and "Quit" are also in the ⋯ menu there. Needs macOS 13 or later.

To build it yourself: `make`, then copy `build/Featherclip.app` to Applications.
`make dmg` builds the installer.

Pasting straight into the front app needs Accessibility permission, which macOS
asks for the first time you choose a clip. Without it, the clip is copied and
you press ⌘V. The permission has to be granted again after a rebuild, because
the app is signed ad hoc.

## Screenshots

Screenshots macOS saves to a file (⇧⌘3, ⇧⌘4) are also put on the clipboard and
in the history. If the floating thumbnail is on, macOS only saves the file once
the thumbnail goes away, so the clip appears then. If you copied something else
in the meantime, the screenshot goes to the history only. With several displays,
each one is in the history and the main one is on the clipboard. macOS may ask
to let Featherclip read the folder your screenshots go to.

## Keys

Point at a clip for half a second, or move to it with the arrow keys, to see all
of it. The icon on the left is the app it was copied from.

↩ paste with formatting · ⇧↩ paste as plain text · ⌘1–9 paste that row · ⌥P pin · ⌥⌫ delete · esc close

## Limits

Keeps the newest 500 unpinned clips, up to 1 GB on disk and 64 MB each
(constants at the top of `watcher.cpp`). Clips marked private by password
managers are skipped. Clips are stored unencrypted in
`~/Library/Application Support/Featherclip`, readable only by your account.

## Change the hotkey

Key code and Carbon modifiers (cmd 256, shift 512, option 2048, control 4096),
then restart the app. For ⌥⌘V:

    defaults write local.featherclip hotkeyCode -int 9
    defaults write local.featherclip hotkeyModifiers -int 2304
