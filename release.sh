#!/bin/bash
# Publica a versão do arquivo VERSION no GitHub. Uso: ./release.sh "o que mudou"
set -euo pipefail
cd "$(dirname "$0")"
VERSION=$(cat VERSION)
NOTES=${1:?diga o que mudou: ./release.sh \"...\"}
[ -z "$(git status --porcelain)" ] || { echo "Faça commit antes."; exit 1; }
git fetch -q origin
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || { echo "Faça push antes."; exit 1; }
./build.sh
ditto -c -k --keepParent Portas.app .build/Portas.zip
gh release create "v$VERSION" .build/Portas.zip --target "$(git rev-parse HEAD)" --title "Portas $VERSION" --notes "$NOTES"
