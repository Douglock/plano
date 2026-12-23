#!/bin/bash
# Turns build/Plano-macOS.zip into build/Plano.dmg, with a shortcut to
# Applications and a note on opening an app that isn't notarized by Apple.
set -euo pipefail
cd "$(dirname "$0")"
build="$PWD/build"
zip="${1:-$build/Plano-macOS.zip}"
[[ -f "$zip" ]] || { echo "Run ./build-plano.sh first" >&2; exit 1; }
staging="$(mktemp -d "${TMPDIR:-/tmp}/plano-dmg.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
mkdir -p "$staging/Plano" "$build"
ditto -x -k "$zip" "$staging/Plano"
codesign --verify --strict --deep "$staging/Plano/Plano.app"
ln -s /Applications "$staging/Plano/Applications"
cat > "$staging/Plano/How to open - Como abrir.txt" <<'TXT'
ENGLISH
1. Drag Plano to Applications and open it.
2. macOS says it can't check the app. Close the message (don't move Plano to the Trash).
3. Open System Settings > Privacy & Security, scroll down and click Open Anyway.
4. Plano then asks for permission to arrange your windows.

PORTUGUÊS
1. Arraste o Plano para Aplicativos e abra.
2. O macOS avisa que não pôde verificar o app. Feche o aviso (não mova o Plano para o Lixo).
3. Abra Ajustes do Sistema > Privacidade e Segurança, role até o fim e clique em Abrir Mesmo Assim.
4. Depois disso, o Plano pede permissão para organizar as janelas.

Why / Por quê: https://github.com/Douglock/plano#install
TXT
dmg="$build/Plano.dmg"
hdiutil create -quiet -ov -volname "Plano" -srcfolder "$staging/Plano" -fs HFS+ -format UDZO "$dmg"
hdiutil verify -quiet "$dmg"
printf '%s\n' "$dmg"
