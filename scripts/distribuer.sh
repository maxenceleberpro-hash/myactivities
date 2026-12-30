#!/bin/zsh
# Prépare Myactivities pour une distribution hors App Store.
#   scripts/distribuer.sh          signe, fait valider par Apple et crée dist/Myactivities-<version>.dmg
#   scripts/distribuer.sh --essai  même fabrication avec le certificat de développement, sans rien envoyer à Apple
# Accès à la validation : le profil « myactivities » du trousseau, ou une clé d'API App Store Connect donnée par
# les variables ASC_KEY_PATH, ASC_KEY_ID et ASC_ISSUER_ID. Voir docs/RELEASING.md.
set -euo pipefail
cd "${0:A:h}/.."

EQUIPE=$(sed -n 's/^ *DEVELOPMENT_TEAM *= *\([A-Z0-9]\{10\}\) *$/\1/p' Config/Local.xcconfig 2>/dev/null || true)
PROFIL=${PROFIL:-myactivities}
if [[ -n ${ASC_KEY_PATH:-} && -n ${ASC_KEY_ID:-} && -n ${ASC_ISSUER_ID:-} ]]; then
  ACCES=(--key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
else
  ACCES=(--keychain-profile "$PROFIL")
fi
ESSAI=0
case "${1:-}" in
  "") ;;
  --essai) ESSAI=1 ;;
  *) echo "Usage : $0 [--essai]" >&2; exit 2 ;;
esac

arreter() { echo "✗ $1" >&2; exit 1 }

# 1. Vérifier ce qu'il faut avant de compiler.
[[ -n $EQUIPE ]] || arreter "Équipe Apple absente : copier Config/Local.example.xcconfig en Config/Local.xcconfig et la renseigner."
command -v xcodegen >/dev/null || arreter "xcodegen est introuvable."
if (( ESSAI )); then
  NOM="Apple Development"; HORODATAGE=--timestamp=none
else
  NOM="Developer ID Application"; HORODATAGE=--timestamp
fi
identites=$(security find-identity -v -p codesigning)
IDENTITE=$(awk -v nom="\"$NOM" 'index($0, nom) { print $2; exit }' <<< "$identites")
[[ -n $IDENTITE ]] || arreter "Certificat « $NOM » absent. Voir docs/RELEASING.md."
if (( ! ESSAI )); then
  xcrun notarytool history "${ACCES[@]}" >/dev/null 2>&1 \
    || arreter "L'accès à la validation d'Apple ne répond pas (absent, refusé ou pas de réseau). Voir docs/RELEASING.md."
fi

TRAVAIL=$(mktemp -d "${TMPDIR:-/tmp}/myactivities.XXXXXX")
trap 'rm -rf "${TRAVAIL:?}"' EXIT

# 2. Compiler, à part du dossier build/ pour ne pas toucher à une app ouverte.
echo "• Compilation"
xcodegen generate --quiet
xcodebuild -project Myactivities.xcodeproj -scheme Myactivities -configuration Release -derivedDataPath "$TRAVAIL/build" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$IDENTITE" DEVELOPMENT_TEAM=$EQUIPE PROVISIONING_PROFILE_SPECIFIER= \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO OTHER_CODE_SIGN_FLAGS="$HORODATAGE" \
  build > "$TRAVAIL/compilation.log" 2>&1 || { grep -E "error:" "$TRAVAIL/compilation.log" >&2 || tail -20 "$TRAVAIL/compilation.log" >&2; arreter "La compilation a échoué." }
APP="$TRAVAIL/build/Build/Products/Release/Myactivities.app"
echo "• Ligne de commande"
scripts/ajouter-cli.sh "$APP" "$IDENTITE" "$HORODATAGE"

# 3. Contrôler ce qu'Apple refuserait, et ce qui ne doit pas sortir du Mac.
echo "• Contrôles"
codesign --verify --strict --deep "$APP" || arreter "La signature n'est pas valide."
signature=$(codesign -dvv "$APP" 2>&1)
droits=$(codesign -d --entitlements - --xml "$APP" 2>/dev/null)
grep -q "flags=.*runtime" <<< "$signature" || arreter "L'exécution renforcée est absente."
grep -q "TeamIdentifier=$EQUIPE" <<< "$signature" || arreter "L'app est signée par une autre équipe."
grep -q "Authority=$NOM" <<< "$signature" || arreter "L'app n'est pas signée avec « $NOM »."
commande=$(codesign -dvv "$APP/Contents/Helpers/myactivities" 2>&1)
grep -q "flags=.*runtime" <<< "$commande" && grep -q "TeamIdentifier=$EQUIPE" <<< "$commande" || arreter "La ligne de commande n'est pas signée comme l'app."
if grep -q "get-task-allow" <<< "$droits"; then arreter "L'app autorise encore le débogage."; fi
grep -q "automation.apple-events" <<< "$droits" || arreter "L'autorisation de redémarrage est absente."
if (( ! ESSAI )); then grep -q "^Timestamp=" <<< "$signature" || arreter "La signature n'est pas horodatée."; fi
if grep -rqaF "$HOME" "$APP"; then arreter "L'app contient un chemin de ton dossier personnel."; fi

# 4. Validation automatique de l'app par Apple. Le ticket est attaché à l'app elle-même : copiée depuis l'image, elle s'ouvre
#    aussi sans connexion.
valider() {
  xcrun notarytool submit "$1" "${ACCES[@]}" --wait --output-format json > "$TRAVAIL/reponse.json" || { cat "$TRAVAIL/reponse.json" >&2; arreter "L'envoi a échoué." }
  [[ $(plutil -extract status raw "$TRAVAIL/reponse.json") == Accepted ]] && return
  xcrun notarytool log "$(plutil -extract id raw "$TRAVAIL/reponse.json")" "${ACCES[@]}" >&2
  arreter "Apple a refusé l'app, voir les raisons ci-dessus."
}
attacher() {
  xcrun stapler staple "$1" > "$TRAVAIL/ticket.log" 2>&1 || { cat "$TRAVAIL/ticket.log" >&2; arreter "Le ticket de validation n'a pas pu être attaché à ${1:t}." }
}
if (( ! ESSAI )); then
  echo "• Validation de l'app par Apple"
  ditto -c -k --keepParent "$APP" "$TRAVAIL/app.zip"
  valider "$TRAVAIL/app.zip"
  # macOS empêche d'écrire dans l'app là où Xcode l'a compilée (erreur 73) : le ticket est attaché à une copie.
  ditto "$APP" "$TRAVAIL/validee/Myactivities.app"
  APP="$TRAVAIL/validee/Myactivities.app"
  attacher "$APP"
  syspolicy_check distribution "$APP" > "$TRAVAIL/controle.log" 2>&1 || { cat "$TRAVAIL/controle.log" >&2; arreter "L'app n'est pas prête à être distribuée." }
fi

# 5. Image disque.
echo "• Image disque"
VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
mkdir -p dist
DMG="$TRAVAIL/Myactivities.dmg"
scripts/image-disque.sh "$APP" "$DMG"
codesign --sign "$IDENTITE" $HORODATAGE "$DMG"

if (( ESSAI )); then
  mv -f "$DMG" "dist/Myactivities-$VERSION-essai.dmg"
  echo "✓ dist/Myactivities-$VERSION-essai.dmg — essai seulement, à ne pas distribuer"
  exit 0
fi

# 6. Validation de l'image.
echo "• Validation de l'image par Apple"
valider "$DMG"
attacher "$DMG"
spctl --assess --type open --context context:primary-signature "$DMG" || arreter "macOS refuse l'image disque."
mv -f "$DMG" "dist/Myactivities-$VERSION.dmg"
echo "✓ dist/Myactivities-$VERSION.dmg — prêt à distribuer"
