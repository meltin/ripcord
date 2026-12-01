#!/bin/sh
# Makes a release's files in build/release: Ripcord.zip, appcast.xml and Ripcord.dmg, all to
# attach to the GitHub release v<version>. Needs the certificate from
# scripts/create-signing-certificate.sh and Sparkle's EdDSA key (generate_keys) in the keychain,
# and Nix for dmgbuild. Publishing is left to you; see CONTRIBUTING.md.
set -eu
cd "$(dirname "$0")/.."

version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)"
sh scripts/build-app.sh >&2
app=build/Ripcord.app
# An ad hoc build would make every update drop the Accessibility grant.
if ! codesign -dvv "$app" 2>&1 | grep -qF 'Authority=Ripcord Self-Signed'; then
  echo "Not signed with \"Ripcord Self-Signed\"; run scripts/create-signing-certificate.sh." >&2
  exit 1
fi

out=build/release
rm -rf "$out"
mkdir -p "$out"
# No version in the name, so releases/latest/download/Ripcord.zip is always the newest, for
# install.sh; the appcast reaches each version's through its tag.
zip="$out/Ripcord.zip"
ditto -c -k --keepParent "$app" "$zip"
# What's in the zip must still verify, or Sparkle refuses to install it.
check="$(mktemp -d)"
ditto -x -k "$zip" "$check"
codesign --verify --deep --strict "$check/Ripcord.app"
rm -rf "$check"

generate_appcast="$(find .build/artifacts -path '*/Sparkle/bin/generate_appcast' -type f | head -1)"
"$generate_appcast" \
  --download-url-prefix "https://github.com/ripcordapp/ripcord/releases/download/v$version/" "$out"

# For downloading by hand: opening the zip leaves Ripcord.app in Downloads, where App Translocation
# runs a read-only copy that can't update itself; the disk image asks to drag it to Applications.
# Made after the appcast: generate_appcast refuses a second archive of the same version.
background="$(mktemp -d)"
sips -s format png -z 400 660 packaging/dmg/background.svg --out "$background/background.png" >/dev/null
sips -s format png -z 800 1320 packaging/dmg/background.svg --out "$background/background@2x.png" >/dev/null
# 1x and 2x in one TIFF, so Finder picks the sharp one.
tiffutil -cathidpicheck "$background/background.png" "$background/background@2x.png" \
  -out "$background/background.tiff" >&2
dmg="$out/Ripcord.dmg"
nix shell --inputs-from . nixpkgs#python3Packages.dmgbuild --command dmgbuild \
  -s packaging/dmg/settings.py -D app="$app" -D background="$background/background.tiff" Ripcord "$dmg" >&2
rm -rf "$background"
codesign --force --sign "Ripcord Self-Signed" "$dmg"
echo "$out"
