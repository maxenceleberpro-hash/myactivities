# Contributing

Thank you for looking. Bug reports, ideas and pull requests are welcome, in English or in French.

## Set up

You need macOS 27, Xcode 27 and `xcodegen` (`brew install xcodegen`).

```bash
swift test --package-path Packages/MyactivitiesCore
```

```bash
xcodegen generate && open Myactivities.xcodeproj
```

No Apple account is needed. **A Debug build never stops anything**: it writes what it would have done, so you can click everywhere.

## Good places to start

- **Recognise one more tool.** Runtimes, launchers and compilers are short lists at the top of `Classifier` in `Items.swift`. Add a name and a test.
- **Explain one more macOS process.** Add it to `SystemTask` in the same file.
- **Improve the English, or add a language.** The app's texts are in `App/Localizable.xcstrings`, those of the diagnosis in `Localization/EnglishText.swift`. The French text is the key.
- **Improve an MCP tool or a command.** See `Sources/MyactivitiesTools`.

For anything larger, open an issue first so nobody works for nothing.

## Rules of the project

They are in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). The ones that decide most reviews:

- Nothing stops without a person's click. The command line and the MCP server stay read-only.
- No network request, no analytics, no file deletion.
- Say what was measured. Don't present a guess as a fact.
- Texts are sober, in the style of macOS. No jokes, no exclamation marks.
- Native components first. No dependency without a good reason: there are none today.

## Code style

Comments are in French and explain *why*. English comments are fine in new code. Keep functions short and match the file you are editing.

## Seeing a state without causing it

Debug builds accept launch options, which show made-up data:

```bash
~/Library/Developer/Xcode/DerivedData/claude-myactivities/Build/Products/Debug/Myactivities.app/Contents/MacOS/Myactivities -etat memoire -theme sombre -capture /tmp/memory.png
```

`-etat processeur|memoire|stockage|normal`, `-ecran sessions|redemarrage|reglages|journal|stockage`, `-theme clair|sombre`. The rest is in `App/DebugOptions.swift`. `scripts/captures.sh` remakes the app's images in the README (it needs ImageMagick).

## Pull requests

1. Fork, then create a branch.
2. Add a test when you change what is measured or decided.
3. Run the tests. CI runs them again and builds the app.
4. Add a capture if the interface changes. Use the options above, **never your own data**: real captures show the names of your projects.

AI-assisted contributions are welcome. You are responsible for what you submit, so read it, run it, and say in the pull request what you checked. [AGENTS.md](AGENTS.md) contains what an assistant needs to know.
