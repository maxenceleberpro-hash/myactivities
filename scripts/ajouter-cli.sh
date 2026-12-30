#!/bin/zsh
# Range la commande `myactivities` dans l'app, puis la signe à nouveau : scripts/ajouter-cli.sh <app> [identité] [option d'horodatage]
# Puts the `myactivities` command inside the app, then signs it again. By default, keeps the identity the app is already signed with.
set -euo pipefail
APP="${1:?app manquante}"; APP="${APP:A}"
cd "${0:A:h}/.."
IDENTITE="${2:-$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=//p' | head -1)}"
IDENTITE="${IDENTITE:--}"
HORODATAGE="${3:---timestamp=none}"
TRAVAIL=$(mktemp -d "${TMPDIR:-/tmp}/myactivities.XXXXXX")
trap 'rm -rf "${TRAVAIL:?}"' EXIT

compiler() { swift build -c release --package-path Packages/MyactivitiesCore --scratch-path "$TRAVAIL/cli" --product myactivities "$@" }
compiler > "$TRAVAIL/cli.log" 2>&1 || { tail -20 "$TRAVAIL/cli.log" >&2; echo "✗ La compilation de la commande a échoué." >&2; exit 1 }
# Dans Helpers et non MacOS : à côté de « Myactivities », le nom serait le même sur un disque qui ignore la casse.
mkdir -p "$APP/Contents/Helpers"
CLI="$APP/Contents/Helpers/myactivities"
install -m 755 "$(compiler --show-bin-path)/myactivities" "$CLI"
# Retire les informations de débogage, qui contiennent des chemins du dossier personnel.
strip -S -x "$CLI"
codesign --force --sign "$IDENTITE" $HORODATAGE --options runtime --identifier com.maxence.myactivities.cli "$CLI"
# Le contenu de l'app a changé : sa signature est refaite, avec les mêmes autorisations.
codesign --force --sign "$IDENTITE" $HORODATAGE --options runtime --preserve-metadata=identifier,entitlements "$APP"
VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
[[ "$("$CLI" version)" == "myactivities $VERSION" ]] || { echo "✗ La commande ne démarre pas ou n'annonce pas la version $VERSION." >&2; exit 1 }
