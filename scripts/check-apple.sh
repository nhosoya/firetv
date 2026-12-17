#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
unset FIRETV_TARGET FIRETV_HOST FIRETV_TEST
export FIRETV_ADB=/usr/bin/false GOTOOLCHAIN=local GOWORK=off
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

go version
xcodebuild -version
./scripts/build-apple-core.sh

apple="$PWD/apps/apple"
for platform in macOS 'iOS Simulator'; do
    echo "Building for $platform"
    xcodebuild -quiet -project "$apple/FireTV.xcodeproj" -scheme FireTV \
        -configuration Debug -destination "generic/platform=$platform" \
        -derivedDataPath "$apple/build/DerivedData" \
        -onlyUsePackageVersionsFromResolvedFile \
        CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= build
done

# Link only the synthetic probes and the freshly built macOS slice.
core="$apple/Frameworks/FireTVCore.xcframework/macos-arm64"
xcrun --sdk macosx swiftc -swift-version 6 -target arm64-apple-macos14.0 \
    -I "$core/Headers" "$apple/App/Probe.swift" "$apple/Tests/RunProbes.swift" \
    "$core/libFireTVCore.a" -framework Security -framework SystemConfiguration \
    -framework CoreFoundation -lresolv -o "$apple/build/RunProbes"
"$apple/build/RunProbes"
