#!/bin/bash
set -eu
cd "$(dirname "$0")"
folder=$(mktemp -d)
trap 'rm -rf "$folder"' EXIT
swiftc Core.swift Tests.swift -o "$folder/checks"
"$folder/checks"
swiftc Core.swift IrisBench.swift -o "$folder/iris-bench"
"$folder/iris-bench"
swiftc Core.swift Stability.swift FocusBench.swift -o "$folder/focus"
"$folder/focus"
swiftc Core.swift MotionBench.swift -o "$folder/bench"
"$folder/bench"
sed '/^@main struct Reach/,$d' UI.swift >"$folder/Views.swift"
swiftc Core.swift Stability.swift Iris.swift GazeTR.swift Passive.swift Camera.swift Driver.swift "$folder/Views.swift" PracticeTests.swift -o "$folder/practice"
"$folder/practice"
xcrun coremlcompiler compile GazeTR.mlpackage "$folder" >/dev/null
swiftc Core.swift Stability.swift Passive.swift GazeTR.swift PassiveTests.swift -o "$folder/passive"
"$folder/passive" "$folder/GazeTR.mlmodelc"
