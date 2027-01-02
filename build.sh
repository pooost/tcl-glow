#!/bin/sh
# builds "TCL Glow.app" next to this file, or with "./build.sh any" the version for every screen, "AnyGlow Screen.app"
set -e; cd "$(dirname "$0")"; A="TCL Glow.app"; X=tclglow; F=; I=tcl-glow; [ "$1" = any ] && { A="AnyGlow Screen.app"; X=anyglowscreen; F="-D ANY"; I=anyglow-screen; }; mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"; cp "icons/$I.icns" "$A/Contents/Resources/icon.icns"
cat > "$A/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>local.tclglow</string><key>CFBundleName</key><string>TCL Glow</string><key>CFBundleExecutable</key><string>tclglow</string><key>CFBundleIconFile</key><string>icon</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>1.2.4</string><key>LSMinimumSystemVersion</key><string>15.0</string><key>LSUIElement</key><true/><key>NSCameraUsageDescription</key><string>Your iPhone looks at both screens to match their colours. Nothing is saved or sent.</string><key>NSCameraUseContinuityCameraDeviceType</key><true/></dict></plist>
P
[ "$1" = any ] && sed -i '' -e 's/local.tclglow/local.anyglow.screen/; s/TCL Glow/AnyGlow Screen/; s/>tclglow</>anyglowscreen</' "$A/Contents/Info.plist"
swiftc $F -O -swift-version 5 -target arm64-apple-macos15.0 main.swift calib.swift shot.swift monitor.swift curve.swift -o "$A/Contents/MacOS/$X"; # a certificate of your own keeps the macOS permissions when you rebuild; without one it is signed ad hoc and macOS asks again each time
ID="TCL Glow local signing"; security find-identity -p codesigning | grep -q "$ID" || ID=-
codesign --force -s "$ID" "$A"
