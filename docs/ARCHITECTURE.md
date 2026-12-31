# How DotControl works

```
mouse mic ─ Bluetooth LE ─ decoder ─ speech engine ─ Spells ─ typed at your cursor
                                  └─ or saved as a WAV (recording)
```

## Folders

| Folder | What's in it |
|---|---|
| `Sources/App` | Startup, settings, and `Controller`, split by area into `Controller+…` files |
| `Sources/Mouse` | CoreBluetooth, packet parsing, commands, the SBC decoder, talk sessions |
| `Sources/Speech` | Apple, Whisper and cloud engines, model download, text clean-up |
| `Sources/Recordings` | Files, notes, re-transcription, headlines, playback |
| `Sources/UI` | Menu bar icon and panel, floating bar, typing, pointer effects |
| `Sources/Support` | Folders, Keychain, web requests, log, WAV writer |
| `Resources` | `window.html` (main window), `menu.html` (panel), icon, `Info.plist` |

## The two web pages

The window and panel are single HTML files in `WKWebView`, with no network access (`default-src 'none'`). Swift sends state with `app.state(…)`; the page sends actions with `webkit.messageHandlers`.

## Choices worth knowing

- `TalkSession` has no timers of its own, so presses and audio timing can be tested.
- Typing puts text on the clipboard, presses ⌘V, then restores your clipboard.
- The menu bar panel never takes keyboard focus, so dictation goes to your app.
