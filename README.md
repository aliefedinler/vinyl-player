# Vinyl

A pixel-art turntable in a small floating window for the Spotify desktop app on macOS. It shows what Spotify is playing and swaps the record when the song changes.

![Vinyl playing a demo song](docs/screenshot.png)

![The wood turntable style](docs/wood.png)

The songs in these pictures are made up: they come from the demo mode in `web/index.html`.

Vinyl is not affiliated with, endorsed by or sponsored by Spotify. Spotify is a trademark of Spotify AB.

## Download

1. Download `Vinyl.zip` from the [latest release](../../releases/latest) and unzip it.
2. Move `Vinyl.app` to your Applications folder.
3. Open it. Vinyl is free and not notarized by Apple, so macOS blocks it the first time. Open System Settings > Privacy & Security, scroll down and click Open Anyway next to the message about Vinyl. Then open Vinyl again.
4. macOS asks whether Vinyl may control Spotify. Click OK.
5. A short tips card shows how to play. Click anywhere to close it. Right-click > Show tips brings it back.

If Spotify is not installed, closed or not allowed, the player shows one button that fixes it: Get Spotify, Open Spotify or Allow Access.

Needs macOS 13 or later and the Spotify desktop app. Works on Apple silicon and Intel Macs.

If you prefer not to run a downloaded app, build it yourself from the source (below). It only takes the Xcode command line tools.

## Build from source

```bash
./build.sh
open build/Vinyl.app
```

The first time it runs, macOS asks whether Vinyl may control Spotify. Click OK. If you said no, turn it back on in System Settings > Privacy & Security > Automation.

## Controls

- Click the record: play or pause.
- Hold the record and turn it: clockwise moves forward in the song, counter-clockwise moves back. The faster you turn, the further it goes. The time shows while you turn and the song jumps there when you let go. To cancel, press Esc before you let go, let go outside the window, or turn back to where you started.
- Swipe two fingers on the trackpad, or press Left/Right: next or previous song.
- Drag the tonearm, or click the progress bar: jump within the song. Esc, or letting go outside the window, cancels a tonearm drag.
- Click a sleeve under Recent: it turns over and shows the song, album and artist. Click it again to play that song. It turns back after a few seconds, or when you click elsewhere.
- Volume knob (bottom right of the turntable): drag up or down, or scroll over it. Up and Down arrows also work.
- Shuffle and repeat switches (top left of the turntable): click to turn on or off. A lit lamp means on.
- Drag anywhere else on the window: move it.
- Resize: drag the dots in the bottom-right corner, pinch on the trackpad, or press Cmd + and Cmd -. Each screen remembers its own size, so the player can be big on a large monitor and small on the laptop.
- Lost the window? Click Vinyl in the Dock: it blinks where it is. Click again within 4 seconds and it comes to the screen under your pointer. Right-click the Dock icon for Bring Window Here.
- While you hold and turn the record, it stops under your hand. Vinyl makes no scratch sound.
- Right-click the player: update (when a new version is out), bigger, smaller, bring window here, mini mode, turntable style, sounds (off, soft, loud), keep on top, open at login, menu bar mode, open Spotify, show tips, check for updates, quit.
- Mini mode shows only the turntable.
- Turntable styles: album colors (follows the record), wood, chrome or black.
- Menu bar mode: Vinyl leaves the Dock and puts a small record in the menu bar that spins while music plays. Click it to bring the player to the screen you are on, or to hide it when it is already there; right-click it for the menu. The X on the player hides it instead of quitting.
- Open at login: starts Vinyl when you log in. macOS may ask you to approve it in System Settings > General > Login Items.
- Keys: Space play/pause, Left/Right skip, Up/Down volume, S shuffle, R repeat, I mini mode, T turntable style, Esc cancel a turn or tonearm drag, M sound level (crackle and needle drop).

## Privacy

Vinyl has no account, no analytics and no server. It reads what is playing from the Spotify app on your Mac and keeps your last few songs and window settings on your Mac only. It downloads album art from Spotify's image servers. About twice a day it asks GitHub for the latest Vinyl release, to tell you when there is an update; that request sends nothing about you or your music. The title font ships with the app.

## Files

- `web/index.html`: the player (drawing, animation, sound). Open it in a browser to see a demo with fake songs.
- `Sources/main.swift`: the Mac app. It reads and controls Spotify with AppleScript and hosts the page.
- `web/fonts/`: the title font, Pixelify Sans, under the SIL Open Font License (`web/fonts/OFL.txt`).
- `tools/make_icon.swift`: draws the app icon.
- `docs/`: the pictures in this file.

Demo mode options (add to the page address): `mode=closed`, `mode=denied` or `mode=missing` show the Spotify set-up button, `hint=1` shows the tips card, `update=9.9` shows the update notice, `style=wood` and `mini=1` pick a look.

## License

MIT. See [LICENSE](LICENSE).
