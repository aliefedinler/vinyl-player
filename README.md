# Vinyl

A pixel-art turntable in a small floating window. It shows what the Spotify desktop app is playing and swaps the record when the song changes.

## Build and run

```bash
./build.sh
open build/Vinyl.app
```

The first time it runs, macOS asks whether Vinyl may control Spotify. Click OK. If you said no, turn it back on in System Settings > Privacy & Security > Automation.

## Controls

- Click the record: play or pause.
- Drag the record sideways, or swipe two fingers on the trackpad: next or previous song.
- Drag the tonearm, or click the progress bar: jump within the song.
- Click a sleeve under Recent: play that song again.
- Drag anywhere else on the window: move it.
- Resize: drag the dots in the bottom-right corner, pinch on the trackpad, or press Cmd + and Cmd -. Each screen remembers its own size, so the player can be big on a large monitor and small on the laptop.
- Lost the window? Click Vinyl in the Dock: it blinks where it is. Click again within 4 seconds and it comes to the screen under your pointer. Right-click the Dock icon for Bring Window Here.
- Scratch: hold the record and move it back and forth. The record stops under your hand and scratches with your movement (the sound is made by the app; Spotify's audio does not change). Let go more than a few pixels to the side to skip. Skips from the keys, the trackpad or Spotify itself get a short scratch too.
- Right-click the player: bigger, smaller, bring window here, sounds (off, soft, loud), keep on top, quit.
- Keys: Space play/pause, Left/Right skip, M changes the sound level (crackle and scratches).

## Files

- `web/index.html`: the player (drawing, animation, sound). Open it in a browser to see a demo with fake songs.
- `Sources/main.swift`: the Mac app. It reads Spotify with AppleScript and hosts the page.
- `tools/make_icon.swift`: draws the app icon.

The title font (Pixelify Sans) loads from Google Fonts. Offline, the player falls back to its built-in tiny font.
