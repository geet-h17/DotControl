# DotControl

An open-source Mac menu bar app for the **Cheerdots 2** mouse. Hold the voice button, talk, and your words are typed where your cursor is. It also records, writes notes and changes the mouse's settings.

It's an independent project, not made or endorsed by the makers of Cheerdots.

![The Home page](docs/images/home.png)

## Features

- **Dictation** with Apple speech or Whisper on your Mac, or your own key for OpenAI, Groq, ElevenLabs or an OpenAI-compatible server
- **Spells:** say a short phrase and a saved block of text is typed
- **Lock while dictating:** freezes the pointer and ignores clicks, scrolling and keys, so a stray touch changes nothing (Esc unlocks)
- **Recordings** with transcripts, short headlines and template notes (Claude Code, Ollama, Anthropic or OpenAI)
- **Menu bar panel** with a live waveform, your last dictation, quick settings
- **Mouse settings:** button actions for desk and air, pointer speed, touchpad gestures, presentation pointer effects

| Menu bar panel | Recordings |
|---|---|
| ![Menu bar panel](docs/images/menu.png) | ![Recordings](docs/images/recordings.png) |

## What you need

- A Cheerdots 2 mouse. It has been tried with **one Recording-model unit (CHP04)**. Other variants may behave differently.
- macOS 13 or later. It has been run on macOS 27 on Apple silicon only.
- Xcode, or Apple's Command Line Tools (`xcode-select --install`)

## Install

```sh
git clone https://github.com/geet-h17/DotControl.git DotControl
cd DotControl
./Install.command
```

This builds the app, puts it in `~/Applications/DotControl.app` and opens it. You can also double-click `Install.command` in Finder. If you downloaded a ZIP and macOS blocks it, open **System Settings > Privacy & Security** and choose **Open Anyway**.

Then:

1. Quit the official Cheerdots app if it's running.
2. Switch the mouse on. DotControl looks for it by itself.
3. Allow **Bluetooth**, **Speech Recognition** and **Accessibility** when asked. Allow access to the **Documents** folder, where recordings are saved.

### Keep permissions across rebuilds (optional)

Without a signing certificate, macOS treats each rebuild as a new app and you must allow Accessibility again. To avoid that:

1. Open **Keychain Access**.
2. Choose **Keychain Access > Certificate Assistant > Create a Certificate…**
3. Name it `DotControl Local Signing`, with identity type **Self-Signed Root** and certificate type **Code Signing**.
4. Run `./Install.command` again. If asked about the key, choose **Always Allow**.

## Use

| Do this | By default |
|---|---|
| Hold the voice button | Types what you say |
| Press it twice | Types what you say; press once to stop |
| Press the laser button twice | Steps through pointer effects |

Change any of these on the **Mouse** page, separately for desk and air. Click the menu bar icon for the panel; right-click it for a plain menu.

### Whisper (optional)

Whisper handles mixed Hindi and English. It runs on your Mac.

1. Install its program with [Homebrew](https://brew.sh): `brew install whisper-cpp`
2. Choose **Whisper** under **Voice > Dictation** and click **Download** (about 574 MB).

### Notes and headlines (optional)

Choose who writes notes under **Recordings > Settings**. Headlines for recordings are written only by a local [Ollama](https://ollama.com) model. Without one, the first few words are shown.

## Privacy

- With Apple speech or Whisper, your voice stays on your Mac.
- With a cloud engine, your audio goes to the provider you chose.
- For a saved recording, audio or a transcript is sent out only if you choose a cloud service for it.
- API keys are kept in the macOS Keychain.
- The log records buttons, connections and errors, never what you said.

## Troubleshooting

| Problem | Try |
|---|---|
| Build fails | Read `build log.txt`. Open Xcode once and accept its licence. |
| Mouse not found | Quit the official app, switch the mouse off and on, check Bluetooth is allowed. |
| Text is copied but not typed | Allow Accessibility. If it looks on already, turn it off and on. |
| No words appear | Allow Speech Recognition, and check the language under **Voice**. |
| Something else | **Help > Copy log**, or see `~/Documents/Cheerdots Recordings/DotControl log.txt`. |

## Uninstall

Quit DotControl, then delete `~/Applications/DotControl.app`. Your data is in `~/Documents/Cheerdots Recordings` and `~/Library/Application Support/DotControl`. Settings are removed with `defaults delete local.dotcontrol.app`.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). How it works is in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), and the Bluetooth protocol in [docs/PROTOCOL.md](docs/PROTOCOL.md).

## Credits and licence

The Bluetooth audio channel was confirmed by [muratangin187/cheerdots-linux](https://github.com/muratangin187/cheerdots-linux) (MIT). None of its code is included.

Released under the [MIT licence](LICENSE).
