#!/bin/zsh
# Crée l'image disque avec sa fenêtre d'installation : scripts/image-disque.sh <app> <image.dmg>
set -euo pipefail
APP="${1:?app manquante}"; APP="${APP:A}"
DMG="${2:?image manquante}"; DMG="${DMG:A}"
cd "${0:A:h}/.."
arreter() { echo "✗ $1" >&2; exit 1 }
TRAVAIL=$(mktemp -d "${TMPDIR:-/tmp}/myactivities.XXXXXX")
trap 'rm -rf "${TRAVAIL:?}"' EXIT

VOLUME=/Volumes/Myactivities
[[ ! -e $VOLUME ]] || arreter "Une image Myactivities est déjà ouverte : éjecte-la, puis recommence."
mkdir -p "$TRAVAIL/image/.fond"
ditto "$APP" "$TRAVAIL/image/Myactivities.app"
ln -s /Applications "$TRAVAIL/image/Applications"
cp scripts/fond-dmg.tiff "$TRAVAIL/image/.fond/fond.tiff"
cp "$APP/Contents/Resources/AppIcon.icns" "$TRAVAIL/image/.VolumeIcon.icns"
hdiutil create -quiet -volname Myactivities -srcfolder "$TRAVAIL/image" -fs HFS+ -format UDRW "$TRAVAIL/brouillon.dmg"
hdiutil attach -quiet -noautoopen "$TRAVAIL/brouillon.dmg"
trap 'hdiutil detach -quiet -force "$VOLUME" 2>/dev/null || true; rm -rf "${TRAVAIL:?}"' EXIT
xcrun SetFile -a C "$VOLUME"
# Finder enregistre lui-même la disposition dans l'image. Sa fenêtre apparaît un instant.
osascript > /dev/null <<'FINDER' || arreter "Finder n'a pas pu disposer la fenêtre. Autorise le contrôle de Finder dans Réglages Système > Confidentialité et sécurité > Automatisation."
with timeout of 60 seconds
  tell application "Finder"
    tell disk "Myactivities"
      open
      set current view of container window to icon view
      set toolbar visible of container window to false
      set statusbar visible of container window to false
      set sidebar width of container window to 0
      set bounds of container window to {300, 200, 1060, 700}
      set options to icon view options of container window
      set arrangement of options to not arranged
      set icon size of options to 112
      set text size of options to 13
      set background picture of options to file ".fond:fond.tiff"
      set position of item "Myactivities.app" to {184, 243}
      set position of item "Applications" to {576, 243}
      set extension hidden of item "Myactivities.app" to true
      update without registering applications
      delay 1
      -- Finder élargit la fenêtre tant que sa barre d'outils n'a pas disparu : on refixe la taille.
      set bounds of container window to {300, 200, 1060, 700}
      delay 1
      close
      open
      set bounds of container window to {300, 200, 1060, 700}
      delay 1
      close
    end tell
  end tell
end timeout
FINDER
for essai in {1..20}; do [[ -s "$VOLUME/.DS_Store" ]] && break; sleep 0.5; done
[[ -s "$VOLUME/.DS_Store" ]] || arreter "Finder n'a pas enregistré la disposition de la fenêtre."
sync
rm -rf "${VOLUME:?}/.fseventsd" 2>/dev/null || true
for essai in {1..10}; do hdiutil detach -quiet "$VOLUME" && break; sleep 1; done
[[ ! -e $VOLUME ]] || arreter "L'image disque n'a pas pu être éjectée."
hdiutil convert -quiet "$TRAVAIL/brouillon.dmg" -format UDZO -o "$DMG"
