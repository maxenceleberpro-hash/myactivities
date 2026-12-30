#!/bin/zsh
# Prépare une mise à jour pour l'app installée sur ce Mac. L'app la propose ensuite dans son menu et ses réglages.
#   scripts/publier.sh         version suivante : 1.1 devient 1.2
#   scripts/publier.sh 2.0     version choisie
# Rien n'est envoyé sur Internet. Pour distribuer l'app à d'autres personnes : scripts/distribuer.sh
set -euo pipefail
cd "${0:A:h}/.."
arreter() { echo "✗ $1" >&2; exit 1 }

DEPOT="$HOME/Library/Application Support/Myactivities/mise-a-jour"
COMPILATION="$HOME/Library/Developer/Xcode/DerivedData/claude-myactivities"
lire() { sed -n "s/^ *$1: \"\(.*\)\"$/\1/p" project.yml }
numero() { plutil -extract "$2" raw "$1" 2>/dev/null || echo 0 }

ACTUELLE=$(lire MARKETING_VERSION); N=$(lire CURRENT_PROJECT_VERSION)
[[ $ACTUELLE == <->.<->* && $N == <-> ]] || arreter "Version illisible dans project.yml."
VERSION=${1:-${ACTUELLE%.*}.$(( ${ACTUELLE##*.} + 1 ))}
[[ $VERSION =~ '^[0-9]+(\.[0-9]+){1,2}$' ]] || arreter "Version attendue sous la forme 1.2."
# Le numéro dépasse toujours celui de l'app installée et celui de la dernière mise à jour préparée.
for autre in $(numero /Applications/Myactivities.app/Contents/Info.plist CFBundleVersion) $(numero "$DEPOT/version.json" build); do (( autre > N )) && N=$autre; done
N=$(( N + 1 ))

TRAVAIL=$(mktemp -d "${TMPDIR:-/tmp}/myactivities.XXXXXX")
APP="$COMPILATION/Build/Products/Release/Myactivities.app"
# Aucune app finale ne reste dans le dossier de compilation : elle pourrait être lancée à la place de celle d'Applications.
# Le numéro de la ligne de commande change avant la compilation : il est remis si la suite échoue.
SOURCE_CLI=Packages/MyactivitiesCore/Sources/MyactivitiesTools/CommandLineTool.swift
trap '[[ ! -f "$TRAVAIL/cli.swift" ]] || cp "$TRAVAIL/cli.swift" "$SOURCE_CLI"; rm -rf "${TRAVAIL:?}" "${APP:?}"' EXIT

echo "• Tests"
swift test --package-path Packages/MyactivitiesCore > "$TRAVAIL/tests.log" 2>&1 || { tail -20 "$TRAVAIL/tests.log" >&2; arreter "Un test échoue." }
echo "• Compilation de la version $VERSION"
xcodegen generate --quiet
xcodebuild -project Myactivities.xcodeproj -scheme Myactivities -configuration Release -derivedDataPath "$COMPILATION" \
  MARKETING_VERSION=$VERSION CURRENT_PROJECT_VERSION=$N build > "$TRAVAIL/compilation.log" 2>&1 \
  || { grep -E "error:" "$TRAVAIL/compilation.log" >&2 || tail -20 "$TRAVAIL/compilation.log" >&2; arreter "La compilation a échoué." }
cp "$SOURCE_CLI" "$TRAVAIL/cli.swift"
sed -i '' "s/static let version = \".*\"/static let version = \"$VERSION\"/" "$SOURCE_CLI"
scripts/ajouter-cli.sh "$APP"
codesign --verify --strict --deep "$APP" || arreter "La signature n'est pas valide."
[[ $(numero "$APP/Contents/Info.plist" CFBundleVersion) == $N ]] || arreter "Le numéro de version n'a pas été pris en compte."

# La description arrive en dernier : l'app ne voit jamais une mise à jour incomplète.
mkdir -p "$DEPOT"
ARCHIVE="Myactivities-$VERSION-$N.zip"
ditto -c -k --keepParent "$APP" "$DEPOT/$ARCHIVE"
printf '{"version":"%s","build":%d,"archive":"%s"}\n' "$VERSION" $N "$ARCHIVE" > "$DEPOT/version.tmp"
mv -f "$DEPOT/version.tmp" "$DEPOT/version.json"
for ancienne in "$DEPOT"/Myactivities-*.zip(N); do [[ ${ancienne:t} == $ARCHIVE ]] || rm -f "$ancienne"; done
sed -i '' -e "s/MARKETING_VERSION: \".*\"/MARKETING_VERSION: \"$VERSION\"/" -e "s/CURRENT_PROJECT_VERSION: \".*\"/CURRENT_PROJECT_VERSION: \"$N\"/" project.yml
rm -f "$TRAVAIL/cli.swift"
echo "✓ Version $VERSION prête : ouvrir le menu de Myactivities, puis « Installer »."
