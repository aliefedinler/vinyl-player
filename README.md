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
- Click a sleeve under Recent: it turns over and shows the song, album and artist. Click it again to play that song. It turns back after a few seconds, or when you click elsewhere.
- Volume knob (bottom right of the turntable): drag up or down, or scroll over it. Up and Down arrows also work.
- Shuffle and repeat switches (top left of the turntable): click to turn on or off. A lit lamp means on.
- Heart (between the times): like the song, which saves it to Liked Songs. See Likes below.
- Drag anywhere else on the window: move it.
- Resize: drag the dots in the bottom-right corner, pinch on the trackpad, or press Cmd + and Cmd -. Each screen remembers its own size, so the player can be big on a large monitor and small on the laptop.
- Lost the window? Click Vinyl in the Dock: it blinks where it is. Click again within 4 seconds and it comes to the screen under your pointer. Right-click the Dock icon for Bring Window Here.
- Scratch: hold the record and move it back and forth. The record stops under your hand and scratches with your movement (the sound is made by the app; Spotify's audio does not change). Let go more than a few pixels to the side to skip. Skips from the keys, the trackpad or Spotify itself get a short scratch too.
- Right-click the player: bigger, smaller, bring window here, mini mode, turntable style, sounds (off, soft, loud), keep on top, open at login, menu bar mode, likes, quit.
- Mini mode shows only the turntable.
- Turntable styles: album colors (follows the record), wood, chrome or black.
- Menu bar mode: Vinyl leaves the Dock and puts a small record in the menu bar that spins while music plays. Click it to show or hide the player; right-click it for the menu. The X on the player hides it instead of quitting.
- Open at login: starts Vinyl when you log in. macOS may ask you to approve it in System Settings > General > Login Items.
- Keys: Space play/pause, Left/Right skip, Up/Down volume, S shuffle, R repeat, L like, I mini mode, T turntable style, M sound level (crackle and scratches).

## Likes

Spotify's AppleScript cannot like a song, so the heart uses the Spotify Web API. That needs a developer app of your own:

1. Open https://developer.spotify.com/dashboard and create an app. Tick Web API.
2. Add this redirect URI to the app: `http://127.0.0.1:43117/callback`
3. Right-click the player, choose Connect Spotify for likes, paste the app's Client ID and click Connect. Your browser opens so you can approve.

Spotify requires the developer app's owner to have Premium. Other people who use your app must be added under User Management in the dashboard.

Vinyl uses the PKCE sign-in, so there is no client secret. The sign-in comes back to a one-time listener on 127.0.0.1 that closes after one use. The refresh token is kept in your Keychain. Disconnect likes in the right-click menu removes it.

## Files

- `web/index.html`: the player (drawing, animation, sound). Open it in a browser to see a demo with fake songs.
- `Sources/main.swift`: the Mac app. It reads and controls Spotify with AppleScript and hosts the page.
- `Sources/SpotifyWeb.swift`: the Spotify sign-in and the Liked Songs calls for the heart.
- `tools/make_icon.swift`: draws the app icon.

The title font (Pixelify Sans) loads from Google Fonts. Offline, the player falls back to its built-in tiny font.
