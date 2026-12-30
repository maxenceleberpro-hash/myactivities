# Instructions for AI agents

Myactivities is a macOS 27 menu bar app in Swift 6 and SwiftUI, with a command line and an MCP server. Read `docs/ARCHITECTURE.md` before changing a rule.

## Commands

- Test: `swift test --package-path Packages/MyactivitiesCore`
- Run the command line: `swift run --package-path Packages/MyactivitiesCore myactivities status --demo`
- Build the app: `xcodegen generate && xcodebuild -project Myactivities.xcodeproj -scheme Myactivities -configuration Debug build`

`Myactivities.xcodeproj` is generated. Edit `project.yml` instead.

## Must hold

- The command line and MCP server are read-only. Don't add a command or tool that stops, deletes or writes.
- `App/Actions.swift` is the only place that stops something, after a click.
- No network request, no new dependency.
- In MCP mode, nothing but protocol messages goes to stdout.
- A short observation must stay `undetermined`. Never report `normal` without a minute of measurements.
- The command line must not write to `~/Library/Application Support/Myactivities`: the running app owns it.
- JSON keys and codes are in English and stable. Removing one means raising `schemaVersion`.
- App texts are written in French and translated into English, both sober, without exclamation marks. A new text needs both: `App/Localizable.xcstrings` for the app, `Localization/EnglishText.swift` for the core. Command line texts are in English.

## Never commit

Real project names, home folder paths, captures of a real Mac, or an Apple team identifier. Use `--demo`, the `-etat` options and the fictional names already present (Atlas, Nimbus, Orbit, Lumen).

## Before finishing

Run the tests, and add one for any change in what is measured or decided. Say what you could not verify.
