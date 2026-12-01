#!/bin/sh
# Installs the newest Ripcord and opens it:
#   curl -fsSL https://raw.githubusercontent.com/ripcordapp/ripcord/main/install.sh | sh
# Through curl, the app isn't quarantined, so macOS doesn't stop it for lacking Apple's signature.
set -eu

url=https://github.com/ripcordapp/ripcord/releases/latest/download/Ripcord.zip
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

echo "Downloading Ripcord…"
curl -fsSL "$url" -o "$work/Ripcord.zip"
ditto -x -k "$work/Ripcord.zip" "$work"

# /Applications when it can be written without sudo, as an admin's can; ~/Applications otherwise.
folder=/Applications
if [ ! -w "$folder" ]; then
  folder="$HOME/Applications"
  mkdir -p "$folder"
fi

# The running copy would keep the old one's files open.
pkill -x Ripcord 2>/dev/null && sleep 1 || true
rm -rf "$folder/Ripcord.app"
ditto "$work/Ripcord.app" "$folder/Ripcord.app"
echo "Installed $folder/Ripcord.app"
open "$folder/Ripcord.app"
