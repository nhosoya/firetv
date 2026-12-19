#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
unset FIRETV_TARGET FIRETV_HOST FIRETV_TEST TVIA_TIMING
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

echo "Archiving iOS Release without signing"
./scripts/archive-ios.sh "$apple/build/Tvia.xcarchive" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM=

cd "$apple"
products=build/DerivedData/Build/Products/Debug
core=Frameworks/FireTVCore.xcframework/macos-arm64
link=(-framework SystemConfiguration -lresolv)

# Each suite has its own @main. Fail on new suites without a build recipe.
for source in Tests/*Tests.swift; do
    suite=$(basename "$source" .swift)
    echo "Testing $suite"
    case "$suite" in
        ConnectionTests)
            # Replace the app entry point and link the SwiftPM products from the macOS build.
            args=(-D CONNECTION_TESTS -I "$products" -I "$products/include"
                -L "$products" -lFireTVCore "${link[@]}" "$products"/*.o App/*.swift) ;;
        GuideTimeTests) args=(App/ProgramGuide.swift) ;;
        HTTPSRemoteTests) args=(App/{ProgramGuide,RemoteAction,HTTPSRemote}.swift) ;;
        RemoteActionTests)
            args=(-I "$core/Headers" -L "$core" -lFireTVCore "${link[@]}"
                App/{ProgramGuide,RemoteAction,Probe}.swift) ;;
        VIERATunerTests) args=(App/VIERATuner.swift) ;;
        *) echo "Unknown Swift test suite: $suite" >&2; exit 1 ;;
    esac
    xcrun --sdk macosx swiftc -swift-version 6 -target arm64-apple-macos14.0 \
        "${args[@]}" "$source" -o "build/$suite"
    "build/$suite"
done
