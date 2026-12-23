#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="$PWD/Reach Pointer.app"
mkdir -p "$app/Contents/MacOS"
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" Core.swift Stability.swift Iris.swift GazeTR.swift Passive.swift Camera.swift Driver.swift UI.swift -o "$app/Contents/MacOS/ReachPointer"
cp Info.plist "$app/Contents/"
mkdir -p "$app/Contents/Resources"
xcrun coremlcompiler compile Iris.mlmodel "$app/Contents/Resources" >/dev/null
xcrun coremlcompiler compile GazeTR.mlpackage "$app/Contents/Resources" >/dev/null
cp GazeTR-NOTICE MediaPipe-LICENSE "$app/Contents/Resources/"
mkdir -p "$app/Contents/Resources"
cp Artwork/AppIcon.icns "$app/Contents/Resources/"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
