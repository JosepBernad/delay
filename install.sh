#!/bin/bash
# One-line installer for Jota Delay, for anyone:
#   curl -fsSL https://github.com/JosepBernad/delay/releases/latest/download/install.sh | bash
# Downloads the latest release and runs the installer inside it. A file fetched with curl carries
# no quarantine mark, so macOS does not stop the plugin, which is not notarized.
set -euo pipefail
url="https://github.com/JosepBernad/delay/releases/latest/download/Jota-Delay.zip"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
echo "Baixant Jota Delay..."
curl -fsSL "$url" -o "$tmp/Jota-Delay.zip"
ditto -xk "$tmp/Jota-Delay.zip" "$tmp"
bash "$tmp/Jota Delay/Instal·la Jota Delay.command"
