# Contributing

Bug reports and pull requests are welcome, especially from people with a Cheerdots variant or macOS version that hasn't been tried.

## Build and test

```sh
./Install.command   # build, install and open the app
./scripts/test.sh   # tests that need no mouse
```

There is no Xcode project. `Install.command` compiles every `.swift` file under `Sources/`.

## Rules

- **Never write to channel `2b12`.** It updates the mouse's firmware.
- Speech stays on the Mac unless the user chooses otherwise. Don't log or upload what people say.
- API keys live in the Keychain. They never reach the window or the log.
- Keep it dependency-free where you can.

## Reporting a problem

Include your macOS version, the mouse model shown on the Home page, and the log (**Help > Copy log**). Read the log before posting it.
