# Featherclip

A clipboard history for macOS built to use as little memory as possible.

- **Watcher** (`src/watcher.cpp`): always running, C++, no AppKit. Checks the
  clipboard twice a second and has a short-lived child write new clips to disk.
- **Picker** (`src/picker.mm`): starts on the hotkey and exits when closed.

## Install

    make
    cp -R build/Featherclip.app /Applications/
    open /Applications/Featherclip.app

There is no menu bar icon (it would mean keeping AppKit loaded). Press ⇧⌘C, or
open the app again, to show the picker. "Start at login", "Clear history" and
"Quit" are in the picker's ⋯ menu.

Pasting straight into the front app needs Accessibility permission, which macOS
asks for the first time you choose a clip. Without it, the clip is copied and
you press ⌘V. The permission has to be granted again after a rebuild, because
the app is signed ad hoc.

## Screenshots

Screenshots macOS saves to a file (⇧⌘3, ⇧⌘4) are also put on the clipboard and
in the history. If the floating thumbnail is on, macOS only saves the file once
the thumbnail goes away, so the clip appears then. macOS may ask to let
Featherclip read the folder your screenshots go to.

## Keys

↩ paste · ⇧↩ paste as plain text · ⌘1–9 paste that row · ⌥P pin · ⌥⌫ delete · esc close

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
