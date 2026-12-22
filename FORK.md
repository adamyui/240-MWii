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
- **Playback status indicator** (top-right, all players): LOADING until the
  first frame, BUFFERING nn% while waiting for data or on slow skips,
  pause bars while paused, and a play triangle briefly on resume.
- **Jellyfin in tiles too.** Library artwork, poster grids (watched items
  dimmed, resume bars), and show/season pages with the poster plus a strip
  of season posters or episode stills. Images are resized by your Jellyfin
  server, the same way Plex does it.
- **Rearrange the home screen.** Press **X** on a controller (Y works too,
  for Nintendo-style layouts), or **M** on a keyboard, to pick up a tile.
  Move to where you want it: the tile you are on slides right to open a
  gap. Press **Select** (or X again) to drop it in front of that tile, or
  pick **END** to put it last. **Back** cancels. The order is saved.
- **Plex in tiles, with artwork from your server.**
  - Libraries show Plex's collage of each library.
  - Movies, shows, collections, playlists, Recommended and Continue Watching
    show posters. Watched items are dimmed, and partly watched ones have a
    progress bar.
  - Show and season pages add the poster, with a strip of season posters or
    episode stills that you move through with Left/Right.
  - Movie and episode pages add the poster. Their buttons and audio/subtitle
    rows can be clicked.
  - Menus with no artwork (categories, genres, folders) use large text tiles.
  - Images are resized by the Plex server before download, so the Pi only
    loads small, tile-sized pictures.
- **YouTube Recommended.** Once you're signed in (see below), YouTube opens
  on your recommended videos as thumbnail tiles. Subscriptions, Playlists,
  Watch Later and History are one Back away. Videos you play on the Pi are
  marked watched on your account, so the recommendations learn from them.
- **YouTube quality and subtitles.** The player's menu has a **QUALITY**
  button (360P to 1080P, the best the video has up to that) and a
  **SUBTITLE** button, each opening a menu to pick from. Subtitles are the
  video's English ones plus YouTube's automatic captions, marked (AUTO).
  Both choices last until you leave the player.
- **YouTube Search.** Search from the YouTube menu, or with the SEARCH button
  on Recommended. An on-screen keyboard works with the d-pad and the
  pointer, and results show as thumbnail tiles. No sign-in needed.
  A remote with a built-in keyboard (or a USB keyboard) works too:
  - start typing on any YouTube screen to open Search with that letter;
  - Enter right after typing searches. After using the arrows, Enter
    presses the highlighted on-screen key;
  - Shift and keys remapped under Remote Controls type normally while
    searching.
- **Theme picker.** In the 240-MWii interface, *Settings > Color Scheme*
  opens a grid of theme previews. Moving over one previews it on the whole
  screen, Select applies it, and Back keeps your old theme.
- **Blocky 240-MP look.** The tiles, buttons, on-screen keyboard and theme
  previews have square corners, and the pointer is a pixel-art arrow. The
  icons with curves (TV Guide, RetroArch, 240p Test Suite, Jellyfin, Emby,
  Plex, YouTube, Ambient Mode, NFC Reader) are redrawn on a pixel grid with
  stepped corners, like 240-MP's VHS tape logo. `install-from-source.sh`
  refreshes the RetroArch and 240p Test Suite tiles' copies in the user
  scripts folder, so their icon and launcher updates arrive with a normal
  update.
- **Wi-Fi:** Settings shows a pixel Wi-Fi signal icon (top right, next to
  the IP address): bars for signal strength, an X when not connected, bars
  filling in turn while connecting, dimmed when Wi-Fi is off.
  **Settings → Wi-Fi** shows the network you're on and its signal, turns
  Wi-Fi on and off, and lists the networks in range (strongest first, with
  CONNECTED / SAVED / LOCKED / OPEN and their bars). Select a new network to
  type its password on the on-screen keyboard (**ABC** switches to capitals,
  **#+=** to symbols); a saved one offers Connect / Disconnect / New
  Password / Forget. **Check Connection** (also run on opening the screen
  and after joining) shows the Pi's IP and router address and whether the
  router, the internet and name lookups (DNS) answer, with a one-line
  verdict such as "CAN'T REACH THE ROUTER - WRONG NETWORK OR TOO FAR?".
  It uses NetworkManager (`nmcli`);
  `install-from-source.sh` adds a polkit rule
  (`/etc/polkit-1/rules.d/50-240mp-networkmanager.rules`) so the app's
  service is allowed to change networks.
- **Bluetooth:** **Settings → Bluetooth** (under Wi-Fi; its row shows OFF,
  ON, or what's connected) turns Bluetooth on and off and lists devices:
  connected and paired ones first, then new ones a scan finds. Opening the
  screen scans for 30 seconds (**Scan For Devices** scans again). Put a
  device in pairing mode and select it: it's paired, trusted (so it
  reconnects by itself next time it's switched on) and connected. A paired
  device offers Connect / Disconnect / Forget. Pairing is "just works"
  (no codes), which suits controllers, headphones, speakers and remotes; a
  keyboard that asks for a code to be typed can't pair from here. It uses
  BlueZ (`bluetoothctl`); `install-from-source.sh` installs `bluez`, adds
  the app's user to the `bluetooth` group, and makes sure Bluetooth is
  running and not switched off (rfkill). The row is hidden when the Pi has
  no Bluetooth adapter (e.g. `dtoverlay=disable-bt` in config.txt).
  Headphones and speakers can pair, but sound only goes to them if the
  Pi's audio runs through PipeWire or PulseAudio; mpv on plain ALSA keeps
  playing through HDMI / the headphone jack.
- **Neon Blue theme:** black background with light-blue neon text, icons and
  borders.
- **Neon Pink theme:** neon light-pink text with light-blue highlights and
  details over dark gray.
- **Harvest theme:** yellow text with orange and green details over brown.
- **Mint Grape theme:** mint green text with purple details over black.
- **Garden Party theme:** kelly green text with pastel pink details over
  warm cream.
- **Picnic theme:** red text with kelly green and yellow details over warm
  cream.
- **Settings > Interface** switches between **240-MWII** (pointer and tiles)
  and **ORIGINAL** (no pointer, the classic text menu). In settings,
  clicking an option steps through its values.
- Mouse buttons remapped under *Settings > Remote Controls* still work as
  before and take priority over the pointer.
- **Sleep timer.** Every video player (TV Guide, Jellyfin, Local Files, Plex,
  YouTube, Ambient Mode) has a **SLEEP** button next to STOP in the
  Up/Down menu. Each press steps OFF > 20 min > 40 min > 60 min > OFF, and
  the button counts down the minutes left. The timer keeps running across
  episodes, TV Guide airings and the menus. When it runs out the screen shows
  GOOD NIGHT, playback stops and the Pi powers off (the same power-off as
  *Quit*). Run outside the 240mp service (on a Mac, say), the app just quits.
- **Episode list** in the Plex and Jellyfin players. While a show is
  playing, **Down** opens a list of every episode of the show (all seasons,
  specials last on Plex), on the episode that's playing (marked PLAYING;
  watched ones are dimmed). Up/Down move through it, Left/Right jump to the
  previous/next season, Select plays the highlighted episode from the start
  (your place in the current one is saved, and the audio and subtitle
  languages carry over, as with autoplay), and Back closes it; it also closes
  by itself after 15 seconds. **Up** still opens the player controls, and
  Down inside the controls still moves to the buttons. On a movie, or in the
  other players, Down opens the controls as before. The skip-intro prompt now
  opens the controls by a message to mpv instead of a pretend Down press.
- **Volume** in every video player: Volume +/- on a remote or keyboard,
  **RT / LT** on a controller (hold to keep going), Mute on a remote. The
  volume bar shows while it changes. The volume carries over to the next
  video (each TV Guide program is a new one) and across restarts.
- **Color screen saver.** *Settings > Screen Saver Style* picks **CLASSIC**
  (the white VHS tape logo bouncing around) or **COLOR**: one VHS tape and one
  TV Guide TV (twice the tape's width) bouncing around, switching to the next
  theme text color (white, Terminal green, Amber, Neon Blue, neon pink in place
  of SMPTE's grey, and any custom theme's) every time they hit an edge of the
  screen or each other. They bounce off each other too. It starts with one of
  the two, at random; after 20 seconds the other splits off it (heading the
  other way, passing through until it's clear).
  T-120's black text is skipped, since it wouldn't show on the black screen.
  It applies to both the menu screen saver and the paused-video one.
- **Starfield screen saver.** *Settings > Screen Saver Style > STARFIELD*:
  flying through space, with chunky pixel stars coming out of the middle of
  the screen and growing as they pass. It starts with a few white stars;
  after 20 seconds more stars and colors (blue, pink, yellow, green) come
  in, until the field is full at 2 minutes. Colored stars change color
  every few seconds. With the TV Guide's music playing behind the menu
  screen saver, a spike in its volume switches every colored star to the
  next color at once and gives a short burst of speed (the music's mpv
  measures its loudness with an astats filter, asked over its IPC socket).
  A paused video has no sound, so there the colors just change on their
  own. Once the field is full, it moves between four states at random, 20 to
  35 seconds each and never the same one twice in a row, while the number of
  stars drifts slowly up and down (around 160): *cruise* (full field,
  straight ahead), *calm* (stars thin out while the music is quiet and fill
  back in as it builds), *pulse* (every star brightens on the beat) and *turn*
  (the camera slowly rolls and turns). Without music, calm stays thin and
  pulse is a slow, steady swell.
- **Phone app.** *Settings > Phone App > ON*: a TV guide and remote for your
  phone, served by the Pi itself. See *Phone app* below.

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

## Switching between 240-MWii and the original

**The interface only (instant, settings kept).** In the app, open
*Settings > Interface* and choose 240-MWII or ORIGINAL. From SSH, run:

```bash
bash ~/240-MWii/scripts/switch-ui.sh original   # classic 240-MP menus
bash ~/240-MWii/scripts/switch-ui.sh mwii       # pointer + icon tiles
bash ~/240-MWii/scripts/switch-ui.sh            # show the current one
```

**The whole app (official release vs. this fork).** Your settings, Plex
sign-in and libraries live in `~/.local/share/240-MP/` and aren't touched
either way.

```bash
# Official 240-MP release
bash <(curl -fsSL https://github.com/anthonycaccese/240-mp/releases/latest/download/install.sh)

# Back to 240-MWii (fast, since the earlier build is reused)
cd ~/240-MWii && bash scripts/install-from-source.sh
```

## Signing in to YouTube (for Recommended)

Google sign-in can't happen on the Pi itself: YouTube blocks the "enter a
code" device sign-in for third-party apps. Instead, 240-MWii uses your
browser's YouTube cookies.

1. In Chrome or Edge on your computer, install the **Get cookies.txt
   LOCALLY** extension. In its extension settings, turn on **Allow in
   Incognito/InPrivate**.
2. Open a private (Incognito/InPrivate) window, go to youtube.com and sign
   in.
3. Click the extension and choose **Export**. A file such as
   `www.youtube.com_cookies.txt` downloads. Close the private window straight
   away, which keeps those cookies from being rotated.
4. Copy the file to the Pi from PowerShell (use your Pi's username and IP):

   ```powershell
   scp "$HOME\Downloads\www.youtube.com_cookies.txt" youruser@192.168.1.16:.local/share/240-MP/youtube_cookies.txt
   ```

5. On the TV, open YouTube → **Sign In** → Select (Check Again).

Notes:

- **The file works like a password for that Google account.** 240-MWii makes
  it readable only by your user, but a second Google account is the safer
  choice. yt-dlp's documentation also warns that YouTube may restrict
  accounts used with automation tools.
- Cookies expire, often after a few weeks. When Recommended says your
  sign-in has expired, repeat steps 2–4.
- *Settings → YouTube → Sign Out* deletes the file from the Pi.
- Keep yt-dlp up to date (see the YouTube wiki). Old versions often stop
  working with YouTube.

## RetroArch (games)

RetroArch runs as a home-screen tile. 240-MP hands it the screen, and you
come back when you quit RetroArch. It's launched through 240-MP's Scripts
module in takeover mode.

### Install

```bash
cd ~/240-MWii && git pull && bash scripts/install-from-source.sh
bash scripts/setup-retroarch.sh              # ROMs in ~/roms
#   or, with an SSD (see below):
bash scripts/setup-retroarch.sh /mnt/ssd/roms
```

This installs RetroArch and Debian's emulator cores (NES, SNES, Game Boy,
GBA, Genesis/Master System/Game Gear, PC Engine, PlayStation, and N64/DS,
which are slow on a Pi 4). Where Debian has no PlayStation or N64 core
(Trixie on arm64), it downloads PCSX ReARMed and Mupen64Plus-Next from
libretro. N64 renders at 320x240 to keep it fast. It also creates one ROM folder per system and
adds the RetroArch tile. Reboot once afterwards so controller access
applies.

### Using it

- **Start + Select** opens RetroArch's menu during a game.
- **Load Content → Start Directory** browses your ROM folders.
- **Main Menu → Quit RetroArch** returns to 240-MP.
- PlayStation games need BIOS files (e.g. `scph5501.bin`) in
  `~/.config/retroarch/system`.
- **The screen mode follows the display.** The RetroArch and 240p Test Suite
  tiles check which output the Pi booted on (`240mp-display crt` / `hdmi`)
  and give RetroArch matching settings for that session, so `retroarch.cfg`
  never needs editing when you switch:
  - **CRT:** the TV's own 480i, integer scaling off.
  - **HDMI:** 640x480 when the screen offers it (otherwise the screen's own
    mode), integer scaling on.

  These three settings (fullscreen width/height, Integer Scale) are set each
  time a tile starts, so changing them in RetroArch's menu doesn't stick. They
  live in `~/.config/retroarch/240mp-output.cfg`, which the tiles rewrite.

### Where ROMs go

One folder per system: `~/roms/snes`, `~/roms/gba`, and so on. With an
SSD, use `/mnt/ssd/roms/...`. Only use games you own.

To copy ROMs from Windows over the network (PowerShell, using your Pi's
username and IP):

```powershell
scp -r "C:\path\to\snes\*" youruser@192.168.1.16:roms/snes/
```

### SSD on a USB-SATA adapter

Yes, this works well, and it's faster and more durable than the SD card.

1. Plug the adapter into a **blue USB 3 port**.
2. The easiest route: format the SSD as **exFAT** on your Windows PC and
   copy your ROMs into `roms\<system>` folders. Then plug it into the Pi.
3. On the Pi:

   ```bash
   cd ~/240-MWii
   bash scripts/mount-ssd.sh              # lists drives, find your SSD (e.g. sda1)
   bash scripts/mount-ssd.sh /dev/sda1    # mounts it at /mnt/ssd on every boot
   bash scripts/setup-retroarch.sh /mnt/ssd/roms
   ```

`mount-ssd.sh` never formats anything. The SSD is **hot-swappable**:
- it mounts by itself when something uses it (RetroArch, the 240p tile),
  including right after you plug it in;
- it unmounts by itself after 60 seconds unused. To unplug it, quit
  RetroArch, wait a minute, then pull it out;
- the Pi boots fine without it.

Already ran an older `mount-ssd.sh`? Run it again with the same partition
to switch to hot-swap mode. Most 2.5" SATA SSDs run fine from the
Pi 4's USB power with the official 3 A supply. If the drive disconnects
under load, use a powered USB hub or a different adapter.

### 240p Test Suite

[Artemio Urbina's 240p Test Suite](https://artemiourbina.itch.io/240p-test-suite)
(free, GPL-2.0) gets its own home tile. Selecting it starts the suite
directly in RetroArch.

1. Download it from the itch.io page above on your PC. The **Genesis/Mega
   Drive** version is the easiest choice. Unzip it to get the ROM (`.bin`).
2. Copy the ROM into the `240p` ROM folder (`~/roms/240p` or
   `/mnt/ssd/roms/240p`):

   ```powershell
   scp "$HOME\Downloads\240pSuite.bin" youruser@192.168.1.16:roms/240p/
   ```

3. Re-run `bash scripts/setup-retroarch.sh [your ROM folder]` once to add the
   tile.

The SNES (`.sfc`), NES (`.nes`) and PC Engine (`.pce`) versions work too.
The emulator is chosen from the file extension.

The Pi's composite output is currently interlaced 480i, so the suite tests
that signal, not true 240p.

## Movies and shows in Local Files (SSD)

### Point Local Files at the SSD

On the TV, open **Settings → Local Files → Media Directory**, browse to
`/mnt/ssd/media` and select it. The change applies straight away.

### How to organize

Local Files shows your folders exactly as they are, so the layout is the
menu:

```
media/
├── Movies/
│   ├── The Matrix (1999)/
│   │   ├── The Matrix (1999).mkv
│   │   └── poster.jpg                ← movie poster (optional)
│   └── Heat (1995)/
│       └── Heat (1995).mp4
└── TV Shows/
    └── Twin Peaks/
        ├── poster.jpg                ← show poster
        ├── season01-poster.jpg       ← season poster (or poster.jpg inside the season folder)
        └── Season 01/
            ├── Twin Peaks - S01E01 - Pilot.mkv
            └── Twin Peaks - S01E01 - Pilot-thumb.jpg   ← episode still
```

- Give each movie its own folder, so its poster sits beside it.
- Name season folders `Season 01`, `Season 02`, and so on. Episodes sort
  correctly when their names include `S01E01`.

### Thumbnails

In 240-MWii, folders and videos show as tiles using artwork found beside
them:

| Tile | Artwork file (jpg or png) |
|---|---|
| Movie / show / any folder | `poster.jpg`, `folder.jpg` or `cover.jpg` inside it |
| Season folder | `season01-poster.jpg` in the show folder, or `poster.jpg` inside the season folder |
| Video | `<video name>-thumb.jpg`, `<video name>.jpg` or `<video name>-poster.jpg` |

These are the names Kodi and **tinyMediaManager** use. tinyMediaManager is
a free Windows app that downloads posters and episode stills for your
library automatically: point it at the SSD on your PC and let it
"scrape". Artwork files are hidden from the Local Files menu.

For anything without artwork, the Pi can grab a frame from each video:

```bash
cd ~/240-MWii && bash scripts/make-thumbnails.sh          # whole /mnt/ssd/media
bash scripts/make-thumbnails.sh "/mnt/ssd/media/TV Shows"  # or one folder
```

It saves `<video>-thumb.jpg` beside each video that has no artwork, and
skips movies with a poster. Run it again after adding files: only new
videos are processed. Install ffmpeg once if asked.

### Controller not working in RetroArch / Scan makes no playlists

Debian's RetroArch lacks two sets of files its Online Updater normally
provides. `setup-retroarch.sh` (version from 2026-11-30 on) downloads both:

- **Controller profiles.** Without them RetroArch ignores pads, such as an
  8BitDo 2.4 GHz receiver, even though 240-MP's menus work.
- **Game databases.** *Scan Directory* needs them to recognise ROMs and
  build per-system playlists.

```bash
cd ~/240-MWii && git pull
bash scripts/setup-retroarch.sh /mnt/ssd/roms
bash scripts/retroarch-playlists.sh            # one playlist per system folder
```

`retroarch-playlists.sh` builds playlists from your folder names (`snes`,
`genesis`, `gba`, `psx`, and common alternatives like `megadrive` or
`sfc`) and sets each one's emulator. It needs no database match, so hacks
and translations are listed too. Run it again after adding games, and quit
RetroArch first.

If a controller still isn't recognised, bind it once using the remote's
keyboard. Arrows move, Enter selects, Backspace goes back. Go to
**Settings → Input → Port 1 Controls → Set All Controls** and press each
button as it asks. Then choose **Save Controller Profile**.

On 8BitDo controllers, X-input mode (hold **X** while turning it on)
matches the most common profile.

## TV Guide (always-on channels)

A **TV Guide** tile turns a folder of videos into channels that are always
"on", with a guide in 240-MP's style.

### Folders

```
Media/TV Shows/TV Guide/
├── 80s and 90s Cartoons/     ← one folder per channel (any names)
│   ├── bumpers/              ← this channel's bumpers
│   └── … shows, seasons, videos in any subfolders
├── Classic Cartoons/
└── Toonami/
```

By default it reads `<Local Files Media Directory>/TV Shows/TV Guide`. Use
**Settings → TV Guide → Channels Folder** to point it elsewhere.

### How the schedule works

- **Random per day.** Each channel gets a shuffled schedule from midnight.
  It's the same if you restart, and different every day. Shows are picked
  at random (a show with more episodes comes up more often), and the same
  show never airs twice in a row (a channel with only one show is the
  exception).
- **Episodes in order.** Each show starts the day at a random episode;
  when it comes back later that day, it plays the next one (S01E04, then
  S01E05…), wrapping round at the end. On the SSD, episodes go by file
  name in natural order ("Episode 9" before "Episode 10"; folders like
  `Season 1/` sort first); Jellyfin series go by season and episode
  number, playlists in playlist order.
- **Bumpers:** put them in a `bumpers` folder inside each channel (for
  example `Toonami/bumpers/`). They are never scheduled as programs; they
  fill the time between programs in random order.
- **4:3 commercials in widescreen files** (black bars left and right, common
  in YouTube copies) are found automatically and play with the bars cut off,
  filling a 4:3 screen. After the guide opens, it checks each new bumper in
  the background (about a second or two each with ffmpeg, once per file,
  saved in `tv_guide_crops.json`), so a new batch of bumpers is cropped once
  the check has reached them. Only bumpers in `bumpers/` folders on the SSD
  are checked, not shows, movies or Jellyfin bumpers; only solid black bars
  count, and the picture keeps its full height.
- **Nothing is cut.** Every video plays in full. Its slot runs to the next
  half-hour mark, and bumpers fill the rest: a 22-minute episode gets 8
  minutes of bumpers, a 31-minute special runs to the hour, and a
  95-minute movie runs to the 2-hour mark.
- **Mid-show breaks:** most of that spare time airs as commercial breaks
  inside the video, spread evenly through it: about every 7–8 minutes in a
  half-hour show, every 10–11 in an hour-long one and every 13–14 in a movie.
  About 2 minutes (a quarter of the spare time at most) plays after the
  video. No break runs longer than 4 minutes; time that doesn't fit in the
  breaks plays after the video too. The breaks use whole bumpers only, so
  none is cut off mid-show. For example, a 22-minute episode gets breaks of
  about 3 minutes at 7:20 and 14:40, then 2 minutes at the end; a 95-minute
  movie gets six breaks of about 3½ minutes, one every 13–14 minutes. If even one
  bumper won't fit (say, a 29½-minute episode), all of the spare time goes
  at the end.
- **Cable-style channels:** by default programs start on the half hour, so
  a 31-minute episode gets a 60-minute slot and ends with a long run of
  bumpers. Switch a channel to cable-style in **Settings → TV Guide → TV
  Guide Sources → (channel) → Schedule** and each program instead gets its
  own length plus about 25% for commercials, rounded up to 5 minutes, the
  way cable channels ran movies: a 31-minute episode gets 40 minutes, a
  44-minute one 55, a 95-minute movie 2 hours, so the next program may start
  at :40 or :55. Breaks are spread through it the same way. Shorts blocks
  stay 30 minutes. The last four hours before midnight are planned so the
  last program ends right at midnight (each one's ads stretch or shrink a
  little to fit) rather than leaving a long run of ads. Channels on
  cable-style show **CABLE** in the channel list. A change applies from the next time the guide opens.
- **Real break points:** put an `ad_breaks.json` in the TV Guide folder
  (next to the channel folders) to have breaks where the episode originally
  cut to commercial. Bumpers are shared out evenly between that episode's
  break points; episodes not in the file get evenly spaced breaks. The file looks like:

  ```json
  { "episodes": {
      "Toonami/Dragon Ball Z/Season 1/Episode 1.mp4":
        { "duration": 1434.2, "breaks": [727.1, 1132.0] } } }
  ```

  Times are in seconds. A path can be relative to the TV Guide folder, or
  the end of the file's path anywhere: `Futurama/Season 1/E01.mkv` matches
  any video whose path ends that way, including **Jellyfin episodes**, which
  are matched by the file's path on the Jellyfin server. An entry whose
  `duration` no longer matches the file (it was replaced) is ignored, and
  one with `"breaks": []` gets the usual evenly spaced breaks. Videos under
  12 minutes air in shorts blocks and don't use break points. If the TV
  Guide folder has no `ad_breaks.json`, the guide looks for one in 240-MP's
  data folder (`~/.local/share/240-MP/`, next to `config.json`). Reopen the
  guide after changing the file.

  **Finding break points automatically:** `scripts/find-ad-breaks.py FOLDER`
  (Python 3 and ffmpeg; run it on the computer that has the files, such as
  the Jellyfin server) checks every video in FOLDER and writes
  `FOLDER/ad_breaks.json`. A break where a broadcast went to commercial is a
  fade to black with silence at the same moment: the script finds the
  silences from the soundtrack, checks the picture at each for black (and at
  chapter marks, which on many discs sit at the act breaks), and keeps the
  strongest, spread through the episode. About 10–30 seconds per episode.
  Shows that cut straight between scenes (many DVD and streaming releases)
  get `"breaks": []`. Run it again after adding episodes: it only checks new
  or changed files (`--force` checks everything). Copy the file to the
  Pi's TV Guide folder or data folder, for example from the server:
  `scp "D:\Media\TV Shows\ad_breaks.json" sudobudo@<pi>:~/.local/share/240-MP/`.
- **Short videos** (under 12 minutes, like Classic Cartoons) are packed into
  **30-minute blocks**, and bumpers fill the end of each block.
- **Around midnight** only videos that finish by midnight are picked.
- The bumpers after a program (and at the end of a shorts block) are whole
  ones too, and the last 10 minutes before the next program get the
  combination of bumpers that fills them most exactly: a long one bookended
  by short ones, several short ones in place of a long one, whatever comes
  closest without running over. Only the seconds no combination can fill are
  left, shown as a **black screen**, so the next program starts on time and
  no bumper is cut off.
- A channel with **no bumpers** shows STAND BY in the gaps instead (any blank
  stretch over 5 minutes does).
- In the guide, bumpers count as part of the program before them. While
  they air, the info panel says **BREAK**. A program and its bumpers play
  as one continuous run, with no black gaps between bumpers.
- The first time, it measures every video's length with ffprobe, which can
  take a minute. Lengths are remembered, so later only new files are
  measured.

### Using it

- **The guide** shows what's airing on the highlighted channel, with a
  frame from the current point of the episode that refreshes every 10
  seconds. Below it is a grid of the next 90 minutes, whose channel rows
  scroll slowly and endlessly.
- **Up / Down** highlights a channel (scrolling pauses for a moment).
  **Select** or a click watches it.
- **Left / Right** looks ahead in the grid, half an hour per press, up to
  24 hours. The clock cell shows which day you're
  looking at; Left back to the start returns to now.
- **Re-roll:** press **Move** (X / Y on a controller, M on a keyboard),
  then again within 5 seconds, to deal every channel a new random
  schedule, today's included. The new schedule stays after a restart.
- **Re-roll without commercials:** press **Move**, then the *other* Move
  button (X then Y, or Y then X, on a controller; M then N on a keyboard).
  Each channel's videos then play back to back, with no commercials and
  no time slots, so programs start at odd times. The usual rules still
  apply: never the same show twice in a row, and a show's episodes in
  order (carrying on from one day to the next). The last video of the day
  can run past midnight; the next day starts when it ends. A normal
  re-roll brings the commercials back.
- **Watching** joins the program at the point it's airing, like live TV,
  then continues with the schedule. Blank time shows STAND BY with a
  countdown to the next program. **Back** returns to the guide.
- **Changing channel** while watching: **CH+ / CH-** on a remote (or
  Page Up / Page Down on a keyboard), **RB / LB** on a controller. The next
  channel joins live over black, with its number (top-right) and
  name (top-left) up until the picture comes in and for a second after, like
  a cable box. Between programs on the same channel there's no LOADING or
  play icon: the screen just stays black until the next one cuts in.
  Elsewhere in the app RB / LB still work as Right / Left.
- **Left** while watching flips back to the **last channel** you were on
  (press it again to flip back).
- **Up** while watching shows the **program info card**: the channel, the
  program and episode, its time slot with how far into it you are and the
  minutes left, what's on next, and the current audio and subtitle tracks.
  Its buttons: **AUDIO** and **SUBTITLE** (next track), **CROP** (zoom in on
  4:3 shows with bars) and **SLEEP** (power off in 20 / 40 / 60 minutes, or
  off). **Left / Right** (or turning the knob) pick a button, **Select**
  presses it; with the knob, a turn past the last (or first) button closes
  the card; **Up** or
  **Back** closes the card, and it closes by itself 8 seconds after the last
  key. It replaces the usual player controls: live TV can't be paused,
  rewound, skipped or stopped (the media keys don't either).
  **Back** while watching returns to the guide.
- **Down** while watching opens a mini guide along the bottom: three rows
  of the guide's grid (clock, the next 90 minutes) — the channel you're on
  with the ones either side. **Up /
  Down** go through every channel, **Select** changes to it, **Back**
  closes it. The video keeps playing underneath.
- Show titles stay still; episode titles (and channel names) too long for
  their space scroll in a loop (a pause, then round
  with four spaces between the end and the start).

### Time of day

Like real TV, shows can keep to a part of the day: cartoons in the morning,
cop shows in the evening. Put a `time_of_day.json` in the TV Guide folder:

```json
{ "shows": {
    "Sesame Street": "morning",
    "Cowboy Bebop":  ["evening", "night"],
    "The Price Is Right": "day"
} }
```

Use show names as the guide shows them (a show's folder name, or the series
name for a Jellyfin source), in any case. The parts of the day are
**morning** (6 AM – noon), **afternoon** (noon – 5 PM), **evening**
(5 – 10 PM) and **night** (10 PM – 6 AM); **day** means morning and
afternoon. A tagged show is only picked in its parts of the day; untagged
shows air any time. If nothing on a channel suits the time, anything airs
rather than nothing. Changes apply the next time the guide opens.

### Jellyfin sources

Channels can also pull from a Jellyfin server — for example, Toonami can
play your "Anime Series" playlist alongside (or instead of) its folder.

1. Sign in to Jellyfin from the Jellyfin module first (the guide uses that
   sign-in).
2. **Settings → TV Guide → TV Guide Sources**, pick a channel.
3. **+ Add Jellyfin Source**, browse to a playlist, library, folder,
   collection, series or season, and pick **+ Add "…"** at the top of it.
   Or add a single episode or movie: select it in the list and it's added
   right away (it then shows **ADDED**). You stay in that folder, so you can
   pick several in a row; Back when done. Single episodes show in the
   channel's source list as **Series · Episode**.

**+ Add Jellyfin Bumpers** works the same way, but that folder's videos
become the channel's bumpers (the filler between and inside programs), on top
of any in its `bumpers` folder on the SSD. Bumpers stream as the original
file whatever the Video Quality, so each one starts without a transcode
delay; keep them small. In the list they show as **BUMPERS · …**.

Select a source twice to remove it. Every channel needs its folder: for a
Jellyfin-only channel, leave its folder empty. Delete a channel's folder from
the SSD and the channel disappears from the guide and from this list the next
time they open; its sources are remembered, so putting the folder back brings
them back. (If the whole TV Guide folder is missing, e.g. the SSD isn't
mounted, channels with Jellyfin sources still air from Jellyfin alone.) Videos stream at
**Settings → TV Guide → Jellyfin Quality**: **480p**, **576p**, **720p** or
**1080p** has the server convert them to that size while they play (far less to send,
so fewer stalls over Wi-Fi, and 4K videos start quickly; 480p is all a CRT
shows), **Original** streams the file as it is, and **Same as Jellyfin**
(the default) follows the Jellyfin module's **Video Quality** (480p unless
changed; Plex's Video Quality likewise defaults to 2 Mbps / 480p, and
720p / 1080p suit an HD screen on HDMI). While a program plays, the info
card's **QUALITY** button (Up) opens a menu (480P, 576P, 720P, 1080P,
ORIGINAL); picking one tunes in again at the same spot; the guide goes back to the setting the next
time it opens. The Jellyfin and Plex players have the same **QUALITY** button
in their menu (Up / Down while playing): it starts at the module's Video
Quality, opens a menu of qualities up to DIRECT, carries on from the same point,
and lasts until you leave the player (next episodes included). A changed
setting applies the next time the guide opens. Streamed programs buffer 5
seconds before carrying on after a stall (rather than stopping again and
again), and `install-from-source.sh` turns off the Pi's Wi-Fi power saving,
which slows streams on a weaker signal. The guide asks Jellyfin for each source's videos every time
it opens and keeps the list in `tv_guide_remote.json`. If the server doesn't
answer within a few seconds, the guide uses the list it got last time, so the
schedule stays the same: those programs show COULD NOT PLAY THIS PROGRAM until
the server is back. Use Re-roll for a new schedule. Sources are saved
in `tv_guide_sources.json` in the data folder.

### Volume Leveling

**Settings → TV Guide → Volume Leveling** (ON by default) evens out the volume
jumps between shows, commercials and bumpers. mpv runs the TV Guide's audio
through ffmpeg's `dynaudnorm`, which turns quiet passages up and loud ones down
over a couple of seconds (looking about that far ahead, so a loud commercial
is turned down as it starts), then a limiter for sudden peaks. It applies to
the TV Guide only; other modules play as recorded. Turn it OFF if a show's
quiet scenes sound pumped up.

### Guide music

Music plays while the guide grid is on screen, like the old cable guide
channel, and stops when you tune to a channel (it starts again when you come
back to the guide). Settings → TV Guide → **Guide Music**:

- **Enabled**: on or off (on by default).
- **Music Folder**: where the music is. Default `/mnt/ssd/tvguidemusic`
  (subfolders count). Audio files (mp3, flac, m4a, ogg, opus, wav…) and
  `.m3u` playlists play from there.
- **Shuffle**: a new random order each time the guide opens (on
  by default); off plays the folder in name order.

**YouTube / YouTube Music:** put playlist, album or song links in any `.txt`
file in that folder, one per line, for example `youtube.txt`:

```
https://music.youtube.com/playlist?list=PL...
https://www.youtube.com/playlist?list=PL...
```

The guide lists the songs behind the links the first time it opens (a few
seconds, using yt-dlp, the same as the YouTube module) and mixes them with
the local files. Each YouTube song takes a moment to start, and needs the
internet. The links must be public or unlisted (yt-dlp isn't signed in, so
private playlists and Liked Music don't work).

**While the guide is on screen:**

- **Volume:** the remote's volume keys, or **LT / RT** on a controller (in
  steps of 5). The guide music keeps its own volume (saved), separate from
  the videos'; until you first change it, it matches the TV Guide player's.
- **Skip:** **RB** next song, **LB** previous (or a remote's CH+ / CH-,
  next / previous keys).
- A volume change shows **MUSIC VOLUME nn** for a moment.

## Phone app

A TV guide and remote that runs in a phone's browser, in the TV's color theme.

1. *Settings > Phone App > ON* on the TV (it's OFF by default). The row's help
   text shows the address, `http://<the Pi's IP>:2400`.
2. Open that address on a phone on the same network, tap **SHOW A CODE ON THE
   TV**, and type the 6 digits. The phone stays paired for a year.
3. In Chrome, *Add to Home screen* keeps it as an icon.

- **GUIDE:** what's on now on top, with the channel, volume, track, crop,
  quality and sleep buttons; the guide below, scrolling both ways. Tap a
  channel to watch it, or a program to read about it. **NEW SCHEDULE** re-rolls,
  with or without commercials.
- **REMOTE:** for Plex, Jellyfin and Local Files, seeking, pause, skip and the
  show's episode list, plus arrows / OK / BACK / HOME for the menus. It opens
  by itself when one of their videos starts.

**Who can use it.** Only devices on the home network, and only paired ones.
Turning Phone App OFF stops the server and unpairs every phone. It's plain
HTTP, so don't forward port 2400 to the internet.

**How it works.** `src/companion/CompanionServer.cpp` is a small web server
inside the app; `companion/` holds the phone's screens (edit them and reload,
no build needed when run from the source folder). An open phone asks for the
state about once a second and stops when its screen is off.
`scripts/mpv-companion.lua` reports the tracks, crop and mute from mpv.

## VCR Display (front-panel OLED)

`scripts/oled-clock.py` drives the 0.96" SSD1306 screen: a 12-hour clock with
an analog icon when idle, and a VHS tape with a VCR counter while a video
plays. It runs from `~/oled/clock.py` as the `oled-clock` service.

**Video output.** For 5 seconds after boot it shows the output the Pi started
on, **CRT** or **HDMI** (over "VIDEO OUTPUT"), then the clock. When the output
is switched (holding the knob button 8 s, or `240mp-display crt|hdmi`), it shows
**SWITCHING TO HDMI** / **CRT** and **REBOOTING** until the Pi goes down.

**Brightness:** Settings → **VCR Display Brightness**. Left/Right changes it
directly. Select it to adjust: turn the knob (clockwise is brighter) or use
the arrows, then Select or Back when done. The clock picks the change up from
`config.json` within a tenth of a second and shows its brightness bar.

**Orientation:** Settings → **VCR Display Orientation**, for whichever way up
the box sits. **NORMAL** draws with the panel's yellow strip at the bottom
(date under the clock), **FLIPPED** with it on top (date above the clock). The
screen turns over within a tenth of a second.

install-from-source.sh refreshes `~/oled/clock.py` and restarts the service
when the copy there is this script. To update it by hand after a `git pull`:

```
cp ~/240-MWii/scripts/oled-clock.py ~/oled/clock.py && sudo systemctl restart oled-clock
```

## Switching between the CRT and an HDMI screen

The Pi runs full KMS (`vc4-kms-v3d`) and picks its output at boot. Over SSH:

```
240mp-display hdmi     # HDMI (also VGA adapters), then reboots
240mp-display crt      # composite (480i), HDMI off, then reboots
240mp-display status   # which one is set, and which one the Pi booted on
```

**Knob on tile screens.** In the 240-MWII interface, turning the knob on a screen of tiles steps through them one at a time, left to right: at the end of a row it goes to the first tile of the next row. Past the last tile it moves on to the screen's other buttons (SETTINGS on the home screen), then back round to the first tile; turning the other way goes backwards. Pressing the knob selects. Lists, settings and the ORIGINAL interface still move up and down a row per click, as before. The app tells knob turns from arrow keys by also reading the knob's own input device (`240mp-knob`), so it needs read access to `/dev/input` (the `input` group); without it the knob just moves by rows. install-from-source.sh keeps the knob service's copy of the script (`/usr/local/bin/knob-keys.py`) up to date.

**Knob shortcut: hold the knob button for 8 seconds.** The Pi reboots on the other display (CRT to HDMI, or HDMI to CRT). It works with no picture, so it gets you back when the Pi has booted to a screen you can't see; wait for it to finish booting first. It runs `240mp-display toggle`, which you can also run yourself.

**HDMI resolution.** By default HDMI mode adds **640x480** to the screen's modes, even when the screen (or a VGA adapter) doesn't list it. 240-MP still starts in the screen's preferred mode; the RetroArch tiles switch to 640x480 by themselves (see RetroArch above), for line-doubled 240p games on a VGA CRT. Pick another with `240mp-display hdmi 1280x720@60`, or `240mp-display hdmi native` to add none. The choice is remembered.

**HD screens and projectors: Settings → HDMI Resolution** (720P, 1080P or AUTO), shown while the Pi is on HDMI. 240-MP and the videos it plays use this mode, so an HD projector gets 16:9. **It's remembered per screen:** each HDMI screen is told apart by the name and model it reports (its EDID; the row says which one, e.g. "For EPSON PJ"), so a projector can stay on 720P while a CRT on a VGA adapter stays on AUTO, with no switching by hand. A screen seen for the first time gets 720P if its own preferred mode is widescreen (projectors, HD TVs) and AUTO otherwise (4:3 monitors). 720P is the smoothest on a Pi 4 and works on nearly every projector and TV; AUTO is the screen's own preferred mode (which on a 4K screen is 4K, slow on a Pi). Videos play in the same mode, so the screen doesn't change mode (a moment of black) for each one. The mode is set when 240-MP starts, so changing it restarts the app (3 seconds after the last press, back in about 5). A screen that doesn't offer the chosen mode stays on its own. Some HDMI-to-VGA adapters report their own fixed list of modes, including 720p, rather than the monitor's: if the CRT gets a squeezed or unsupported picture, set it to AUTO for that adapter. The settings are kept in `config.json` under `app.hdmi_resolutions`. On the CRT (composite) nothing changes. The RetroArch tiles still switch to the 640x480 from `240mp-display hdmi` (above).

**Pixel shape on HDMI.** A `monitorpixelaspect` line in your mpv config, which corrects video for the CRT, only applies on composite. When the Pi is on HDMI, 240-MP tells mpv the pixels are square, so the same config works on both.

**How it works.** Each mode writes one complete setup, never a mix. (The Pi wouldn't boot with composite enabled in the driver while HDMI was the output.)
- **hdmi:** config.txt loads `vc4-kms-v3d` without composite and sets `hdmi_force_hotplug=1`. cmdline.txt adds `video=HDMI-A-1:640x480@60 video=HDMI-A-2:640x480@60`, one for each micro-HDMI port.
- **crt:** config.txt loads `vc4-kms-v3d` with `composite=1` and sets `enable_tvout=1` (the Pi 4 needs it for composite). cmdline.txt adds `video=Composite-1:720x480@60ie` (always on, since composite can't detect a TV) and `video=HDMI-A-1:d video=HDMI-A-2:d` (both HDMI ports off, so the picture goes to the CRT). With `sdtv_mode=2`, composite is PAL 576i.
- Either micro-HDMI port works. 240-MP, its videos and RetroArch use whichever port the screen is plugged into; if both have a screen, 240-MP uses the one that reports itself (its EDID) and turns the other off. After moving the screen to the other port, run `240mp-display hdmi` once so the boot line covers both ports.
- config.txt keeps the setting in a marked block at the end. Older `vc4-(f)kms-v3d`, `enable_tvout` and `hdmi_*` hotplug/EDID lines are commented out.
- Add `--no-reboot` to switch on the next boot instead.
- Auto mode (picking HDMI for remembered screens) isn't available with full KMS.
- `install-from-source.sh` installs it to `/usr/local/bin`.

**If a switch leaves the Pi unable to boot.** Every switch first copies both files to `config.txt.240mp-prev` and `cmdline.txt.240mp-prev` on the boot partition. Put the SD card in another computer, open the `bootfs` drive, and copy those two over `config.txt` and `cmdline.txt`. The very first run also keeps `config.txt.before-240mp-display` and `cmdline.txt.before-240mp-display`.

If 240-MP crashes within 5 minutes of boot (for example because it can't use the display), the Pi stays on instead of powering off, so you can still SSH in. Later crashes power off as before.

## Boot splash

Instead of scrolling boot text, the Pi shows 240-MP's tape logo (the
screensaver's, a bit under twice its size) in the middle of a black screen until
240-MP starts. It blinks (1 s on, 0.6 s off), coming back in the
next color each time: white, neon blue, neon green, neon peach.

```
./scripts/setup-boot-splash.sh
sudo reboot
```

`./scripts/setup-boot-splash.sh --undo` brings the boot text back. The theme
lives in `scripts/boot-splash/` (the images are drawn by `make-logo.py`).
