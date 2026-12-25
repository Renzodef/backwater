#!/bin/sh
# Changes a package of jpackage so that it installs everywhere: the menu entry, the icon and the command are files
# of the package. jpackage adds them with a script, which fails on systems without a classic desktop menu.
# Usage: finish-deb.sh <package.deb> <folder for the result>
set -eu
tools=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
dpkg-deb -R "$1" "$work"
rm -f "$work/DEBIAN/postinst" "$work/DEBIAN/prerm" "$work/DEBIAN/preinst" "$work/DEBIAN/postrm" "$work"/opt/backwater/lib/*.desktop
mkdir -p "$work/usr/bin" "$work/usr/share/applications" "$work/usr/share/icons/hicolor/512x512/apps"
ln -s /opt/backwater/bin/Backwater "$work/usr/bin/backwater"
cp "$tools/../desktopApp/icons/backwater.png" "$work/usr/share/icons/hicolor/512x512/apps/backwater.png"
cp "$tools/../desktopApp/icons/backwater.desktop" "$work/usr/share/applications/backwater.desktop"
chmod 755 "$work/usr" "$work/usr/bin" "$work/usr/share" "$work/usr/share/applications" "$work/usr/share/icons" \
  "$work/usr/share/icons/hicolor" "$work/usr/share/icons/hicolor/512x512" "$work/usr/share/icons/hicolor/512x512/apps"
chmod 644 "$work/usr/share/applications/backwater.desktop" "$work/usr/share/icons/hicolor/512x512/apps/backwater.png"
mkdir -p "$2"
dpkg-deb --root-owner-group -Zxz -b "$work" "$2/$(basename "$1")"
