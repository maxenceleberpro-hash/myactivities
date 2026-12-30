# Signing, updating, distributing

## Signing with your own team

By default the app is signed for the Mac that builds it. To use your Apple team, copy `Config/Local.example.xcconfig` to `Config/Local.xcconfig`, which Git ignores, and fill in the team.

## Updating the installed app

`scripts/publier.sh` runs the tests, builds the next version and leaves it on this Mac. The installed app then offers to replace itself. Nothing goes through the Internet. This needs an Apple team, because the app only accepts an update signed by the same team as itself. Without one, run `scripts/installer-app.sh` again.

## Distributing

`scripts/distribuer.sh` builds a notarized disk image in `dist/`. It needs a paid Apple Developer membership, a **Developer ID Application** certificate and notarization access:

```bash
xcrun notarytool store-credentials myactivities --team-id YOURTEAMID
```

`scripts/distribuer.sh --essai` makes the same image with a development certificate, without contacting Apple. It must not be distributed.
