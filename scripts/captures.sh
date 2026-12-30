#!/bin/zsh
# Refait les images de l'app pour le README, avec des données fictives. La version Debug doit être compilée.
# Remakes the app's images from made-up data. Build the Debug app first. Panels appear on screen for a moment.
set -euo pipefail
cd "${0:A:h}/.."
APP="${1:-$HOME/Library/Developer/Xcode/DerivedData/claude-myactivities/Build/Products/Debug/Myactivities.app}/Contents/MacOS/Myactivities"
[[ -x $APP ]] || { echo "✗ Debug app not found: $APP" >&2; exit 1 }
command -v magick >/dev/null || { echo "✗ ImageMagick is missing: brew install imagemagick" >&2; exit 1 }
WORK=$(mktemp -d "${TMPDIR:-/tmp}/myactivities.XXXXXX")
trap 'rm -rf "${WORK:?}"' EXIT
IMAGES=docs/images; mkdir -p $IMAGES
shoot() { local name=$1; shift; "$APP" "$@" -capture "$WORK/$name.png" > /dev/null }

shoot normal -etat normal -theme clair -hauteur 740
shoot processor -etat processeur -theme clair -hauteur 740
shoot memory -etat memoire -theme clair -hauteur 740
shoot memory-dark -etat memoire -theme sombre -hauteur 700
shoot journal -etat normal -theme clair -ecran journal -deplier cloud -hauteur 700
shoot storage -etat normal -theme clair -ecran stockage
magick() { command magick "$@" 2> >(grep -v iCCP >&2) }
for name in memory-dark journal storage; do magick "$WORK/$name.png" -strip -resize 1600x\> "$IMAGES/$name.png"; done
magick App/Assets.xcassets/AppIcon.appiconset/icone-256@1x.png -strip "$IMAGES/icon.png"

# Chaque état reste affiché, avec un fondu court vers le suivant.
for name in normal processor memory; do magick "$WORK/$name.png" -strip -resize 600x "$WORK/$name-s.png"; done
fade() { for step in 25 50 75; do magick "$WORK/$1-s.png" "$WORK/$2-s.png" -define compose:args=$step -compose blend -composite "$WORK/$1-$step.png"; done }
fade normal processor; fade processor memory; fade memory normal
magick -loop 0 \
  -delay 200 "$WORK/normal-s.png" -delay 6 "$WORK"/normal-{25,50,75}.png \
  -delay 300 "$WORK/processor-s.png" -delay 6 "$WORK"/processor-{25,50,75}.png \
  -delay 300 "$WORK/memory-s.png" -delay 6 "$WORK"/memory-{25,50,75}.png \
  -dither FloydSteinberg -colors 200 -layers optimize "$IMAGES/app.gif"
ls -lh $IMAGES
