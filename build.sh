#!/bin/bash
# Compila e monta o Portas.app nesta pasta
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
rm -rf Portas.app
mkdir -p Portas.app/Contents/MacOS Portas.app/Contents/Resources
cp "$(swift build -c release --show-bin-path)/Portas" Portas.app/Contents/MacOS/
cat > Portas.app/Contents/Info.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleName</key><string>Portas</string>
  <key>CFBundleIdentifier</key><string>dev.local.portas</string>
  <key>CFBundleExecutable</key><string>Portas</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
</dict></plist>
PLIST
Portas.app/Contents/MacOS/Portas --icon .build/AppIcon.iconset
iconutil -c icns .build/AppIcon.iconset -o Portas.app/Contents/Resources/AppIcon.icns
codesign --force --sign - Portas.app
echo "Pronto: $(pwd)/Portas.app"

# ./build.sh install  -> copia para /Applications
if [ "${1:-}" = "install" ]; then
  pkill -x Portas || true
  rm -rf /Applications/Portas.app
  cp -R Portas.app /Applications/
  echo "Instalado em /Applications/Portas.app"
fi
