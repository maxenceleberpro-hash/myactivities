#!/bin/zsh
# Compile la commande `myactivities` et l'installe : scripts/installer-cli.sh [dossier]
# Builds the `myactivities` command and installs it (default: ~/.local/bin).
set -euo pipefail
cd "${0:A:h}/.."
DOSSIER="${1:-$HOME/.local/bin}"
swift build -c release --package-path Packages/MyactivitiesCore --product myactivities
mkdir -p "$DOSSIER"
install -m 755 "$(swift build -c release --package-path Packages/MyactivitiesCore --show-bin-path)/myactivities" "$DOSSIER/myactivities"
echo "✓ $DOSSIER/myactivities"
[[ ":$PATH:" == *":$DOSSIER:"* ]] || echo "  Add it to your PATH: export PATH=\"$DOSSIER:\$PATH\""
