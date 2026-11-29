# Pointer UI fork

This fork of [240-MP](https://github.com/anthonycaccese/240-MP) adds
Wii-style pointer support for air-mouse remotes and an icon-tile home screen.

## What's added

- **Point and click everywhere.** Hovering a menu highlights the row (or tile)
  under the cursor, and clicking opens it. It works in every module (Plex,
  Local Files, Settings, and so on) without changes to their screens.
  - Left click: Select
  - Right click: Back
  - Middle click: Play/Pause
  - Scroll wheel: Up/Down
  - During video playback, left click pauses and right click goes back.
- **A big, theme-coloured cursor** sized for 480i composite CRTs. It hides
  after 4 seconds without movement.
- **Tile home screen.** The main menu shows each module's icon as a large
  tile, with a clickable Settings button.
- **Settings > Pointer** (ON/OFF) and **Settings > Home Screen**
  (TILES/LIST). In settings, clicking an option steps through its values.
- Mouse buttons remapped under *Settings > Remote Controls* still work as
  before and take priority over the pointer.

## How it works

`views/Components/PointerLayer.qml` sits above all views (in `Main.qml`). It
hit-tests the ListView or GridView under the cursor and moves its
`currentIndex`. Clicks become ordinary actions through
`InputManager::triggerAction()`, the same way gamepad input does, so views
never know a pointer was used. A non-list item can be made clickable by
giving it a `pointerActivate()` function. For a hover state, it can compare
itself with `root.pointerHoverItem`.

## Installing on a Raspberry Pi

1. Install the official release once with `install.sh` (see `INSTALL.md`).
   It sets up packages, the launcher and the autostart service.
2. On the Pi, clone this fork and run the source installer:

   ```bash
   git clone -b pointer-ui https://github.com/adamyui/240-MWii.git
   cd 240-MWii
   bash scripts/install-from-source.sh
   ```

3. To update later, run `git pull` and then run the script again.

Don't use *Settings > Software Update*. It installs the official release over
this build.
