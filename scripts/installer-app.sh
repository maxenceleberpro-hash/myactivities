#!/bin/zsh
# Compile l'app et l'installe : scripts/installer-app.sh [dossier]
# Builds the app and installs it (default: /Applications). No Apple account needed.
set -euo pipefail
cd "${0:A:h}/.."
stop() { echo "✗ $1" >&2; exit 1 }
command -v xcodegen >/dev/null || stop "xcodegen is missing: brew install xcodegen"
FOLDER="${1:-/Applications}"; TARGET="${FOLDER:A}/Myactivities.app"
[[ -d $FOLDER && -w $FOLDER ]] || stop "This folder is missing or not writable: $FOLDER"
if pgrep -fq "^$TARGET/Contents/MacOS/"; then stop "Myactivities is running. Quit it from its settings, then try again."; fi

WORK=$(mktemp -d "${TMPDIR:-/tmp}/myactivities.XXXXXX")
trap 'rm -rf "${WORK:?}"' EXIT
echo "• Building, this can take a few minutes"
xcodegen generate --quiet
xcodebuild -project Myactivities.xcodeproj -scheme Myactivities -configuration Release -derivedDataPath "$WORK/build" build > "$WORK/build.log" 2>&1 \
  || { grep -E "error:" "$WORK/build.log" >&2 || tail -20 "$WORK/build.log" >&2; stop "The build failed." }
APP="$WORK/build/Build/Products/Release/Myactivities.app"
scripts/ajouter-cli.sh "$APP" || stop "The command line build failed."
codesign --verify --strict --deep "$APP" || stop "The signature is not valid."

# L'ancienne version ne disparaît qu'une fois la nouvelle en place.
ditto "$APP" "$TARGET.new"
if [[ -e $TARGET ]]; then mv "$TARGET" "$WORK/previous.app"; fi
mv "$TARGET.new" "$TARGET"
if [[ $FOLDER == /Applications ]]; then open "$TARGET"; fi
echo "✓ $TARGET — look for the gauge in the menu bar"
