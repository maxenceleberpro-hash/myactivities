# Signing, updating, distributing

## Signing with your own team

By default the app is signed for the Mac that builds it. To use your Apple team, copy `Config/Local.example.xcconfig` to `Config/Local.xcconfig`, which Git ignores, and fill in the team.

## Updating the installed app

`scripts/publier.sh` runs the tests, builds the next version and leaves it on this Mac. The installed app then offers to replace itself. Nothing goes through the Internet. This needs an Apple team, because the app only accepts an update signed by the same team as itself. Without one, run `scripts/installer-app.sh` again.

## Distributing

`scripts/distribuer.sh` builds a notarized disk image in `dist/`, so that people can install Myactivities without Xcode. The app in it also contains the command line, in `Myactivities.app/Contents/Helpers/myactivities`.

It needs a paid Apple Developer membership and:

1. A **Developer ID Application** certificate. In Xcode: Settings, Apple Accounts, your team, Manage Certificates, then `+`. Only the account holder can create it. If Xcode refuses although you are the account holder, create it on developer.apple.com, under Certificates, with a request made in Keychain Access.
2. Access to notarization, in one of two ways.
   - An App Store Connect API key, given by the environment variables `ASC_KEY_PATH`, `ASC_KEY_ID` and `ASC_ISSUER_ID`.
   - A profile saved in the keychain: `xcrun notarytool store-credentials myactivities --team-id YOURTEAMID`

`scripts/distribuer.sh --essai` makes the same image with a development certificate, without contacting Apple. It must not be distributed.
