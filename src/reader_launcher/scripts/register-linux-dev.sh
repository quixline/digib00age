#!/bin/sh
# Points digib00age:// links at this code folder, for testing on Linux before the
# installer exists. Run `npm install && npm run build` first.
set -e
app=$(cd "$(dirname "$0")/.." && pwd)
electron="$app/node_modules/electron/dist/electron"
[ -x "$electron" ] || { echo "Electron not found: run npm install in $app" >&2; exit 1; }

apps="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
name=digib00age-reader-dev.desktop
mkdir -p "$apps"
cat > "$apps/$name" <<ENTRY
[Desktop Entry]
Type=Application
Name=digib00age Reader Launcher (dev)
Exec="$electron" "$app" %u
Terminal=false
NoDisplay=true
MimeType=x-scheme-handler/digib00age;
ENTRY

xdg-mime default "$name" x-scheme-handler/digib00age
update-desktop-database "$apps"
echo "digib00age:// links now open $app"
