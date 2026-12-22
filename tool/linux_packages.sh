#!/usr/bin/env bash
# Turns the release bundle into yfdm-linux-x64.{tar.gz,deb,AppImage}.
# Usage: tool/linux_packages.sh [path to appimagetool]   (no path: no AppImage)
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(sed -n 's/^version: *\([0-9.]*\).*/\1/p' pubspec.yaml)
BUNDLE=build/linux/x64/release/bundle
ID=io.github.qap1.yfdm
OUT=build/packages
rm -rf "$OUT" && mkdir -p "$OUT"

# Portable folder
cp -a "$BUNDLE" "$OUT/yfdm"
cp linux/packaging/$ID.desktop LICENSE THIRD_PARTY_NOTICES.md "$OUT/yfdm/"
cp assets/icon/icon_rounded.png "$OUT/yfdm/$ID.png"
tar -C "$OUT" -czf yfdm-linux-x64.tar.gz yfdm

# Debian, Ubuntu, Mint
D=$OUT/deb
mkdir -p "$D/DEBIAN" "$D/opt" "$D/usr/bin" "$D/usr/share/applications" "$D/usr/share/icons/hicolor/512x512/apps" "$D/usr/share/doc/yfdm"
cp -a "$BUNDLE" "$D/opt/yfdm"
ln -s /opt/yfdm/yfdm "$D/usr/bin/yfdm"
cp linux/packaging/$ID.desktop "$D/usr/share/applications/"
cp linux/packaging/icon-512.png "$D/usr/share/icons/hicolor/512x512/apps/$ID.png"
cat LICENSE THIRD_PARTY_NOTICES.md > "$D/usr/share/doc/yfdm/copyright"
cat > "$D/DEBIAN/control" <<C
Package: yfdm
Version: $VERSION
Architecture: amd64
Maintainer: yfdm <noreply@github.com>
Installed-Size: $(du -sk "$D/opt" | cut -f1)
Depends: libgtk-3-0t64 | libgtk-3-0, libjson-glib-1.0-0, libx11-6, libxi6, libstdc++6, zlib1g, xdg-utils
Section: net
Priority: optional
Homepage: https://github.com/qa-p1/yfdm
Description: Download anything from any link
 Videos, songs, files and whole pages: paste a link and pick what you want.
C
chmod -R u+rwX,go+rX,go-w "$D"
dpkg-deb --root-owner-group -Zxz --build "$D" yfdm-linux-x64.deb

# One file that runs anywhere
if [ -n "${1:-}" ]; then
  A=$OUT/AppDir
  mkdir -p "$A"
  cp -a "$BUNDLE"/. "$A/"
  cp linux/packaging/$ID.desktop "$A/"
  cp linux/packaging/icon-512.png "$A/$ID.png"
  cp LICENSE THIRD_PARTY_NOTICES.md "$A/"
  ln -s yfdm "$A/AppRun"
  ARCH=x86_64 VERSION=$VERSION "$1" --appimage-extract-and-run --no-appstream "$A" yfdm-linux-x64.AppImage
fi
