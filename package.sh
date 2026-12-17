#!/bin/bash
# Builds and zips everything another Mac needs. Result: build/Jota-Delay.zip
set -euo pipefail
cd "$(dirname "$0")"; ./build.sh
d="build/pkg/Jota Delay"; rm -rf build/pkg build/Jota-Delay.zip; mkdir -p "$d"
cp -R "build/Jota Delay.component" "build/Jota Delay.app" "$d/"
cat > "$d/instala.sh" <<'I'
#!/bin/bash
# Installs Jota Delay for this user. The quarantine mark is removed because the plugin is not notarized.
set -e
here="$(cd "$(dirname "$0")" && pwd)"; dest="$HOME/Library/Audio/Plug-Ins/Components"
mkdir -p "$dest" "$HOME/Applications"
# "DJ Delay" was the first name of this same plugin: both at once would clash.
rm -rf "$dest/Jota Delay.component" "$HOME/Applications/Jota Delay.app" "$dest/DJ Delay.component" "$HOME/Applications/Prova DJ Delay.app" "$HOME/Applications/Prova Jota Delay.app"
cp -R "$here/Jota Delay.component" "$dest/"; cp -R "$here/Jota Delay.app" "$HOME/Applications/"
xattr -dr com.apple.quarantine "$dest/Jota Delay.component" "$HOME/Applications/Jota Delay.app" 2>/dev/null || true
killall -9 AudioComponentRegistrar 2>/dev/null || true
if auval -v aufx DJdl JoBe >/dev/null 2>&1; then echo "Instal·lat. L'app Jota Delay és a la carpeta Aplicacions del teu usuari. Per al Logic o l'Ableton, tanca'ls i torna'ls a obrir."; open -R "$HOME/Applications/Jota Delay.app"; else echo "Copiat, però la validació ha fallat."; exit 1; fi
I
ditto -ck --keepParent "$d" build/Jota-Delay.zip
