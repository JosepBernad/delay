#!/bin/bash
# Builds the Audio Unit for Apple Silicon and Intel, installs it for this user and validates it.
set -euo pipefail
cd "$(dirname "$0")"
out="build/Jota Delay.component"; dest="$HOME/Library/Audio/Plug-Ins/Components"
rm -rf "$out"; mkdir -p "$out/Contents/MacOS" "$dest"
(cd src && xxd -i phone.html > ../build/phone_html.h)
clang++ -std=c++17 -O3 -ffast-math -fno-finite-math-only -fobjc-arc -fvisibility=hidden -Wall -Wno-deprecated-declarations \
  -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -bundle -Ibuild src/Plugin.mm src/Midi.mm src/View.mm -o "$out/Contents/MacOS/DJDelay" \
  -framework AudioToolbox -framework CoreAudio -framework CoreMIDI -framework Cocoa -framework CoreImage
cp src/Info.plist "$out/Contents/Info.plist"
codesign --force --sign - "$out"
rm -rf "$dest/Jota Delay.component" "$dest/DJ Delay.component";   # second one: name before 17 Dec 2026, same plugin codes
cp -R "$out" "$dest/"
killall -9 AudioComponentRegistrar 2>/dev/null || true
auval -v aufx DJdl JoBe > build/auval.txt 2>&1 && echo "auval: passed" || { tail -40 build/auval.txt; exit 1; }
# The app: the same plugin on everything the Mac plays, without a DAW.
app="build/Jota Delay.app"; rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp host/AppIcon.icns "$app/Contents/Resources/"
clang++ -std=c++17 -O2 -fobjc-arc -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -Wall -Wno-deprecated-declarations host/App.mm -o "$app/Contents/MacOS/JotaDelay" \
  -framework AVFoundation -framework AudioToolbox -framework CoreAudio -framework Cocoa -framework UniformTypeIdentifiers
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>JotaDelay</string><key>CFBundleIdentifier</key><string>com.josepbernad.jotadelay.app</string><key>CFBundleIconFile</key><string>AppIcon</string><key>CFBundleName</key><string>Jota Delay</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>0.3.0</string><key>CFBundleVersion</key><string>0.3.0</string><key>NSAudioCaptureUsageDescription</key><string>Per posar el delay a tot el que sona al Mac.</string><key>NSHighResolutionCapable</key><true/><key>LSMinimumSystemVersion</key><string>11.0</string></dict></plist>
P
codesign --force --sign - "$app" 2>/dev/null
