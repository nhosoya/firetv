#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "$here/.."
root="$PWD"
here="$root/apps/apple"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export GOPROXY=off GOWORK=off GOTOOLCHAIN=local
unset FIRETV_TARGET FIRETV_HOST FIRETV_TEST TVIA_TIMING
export FIRETV_ADB=/usr/bin/false
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
build_slice() {
 local sdk=$1 os=$2 target=$3
 mkdir -p "$tmp/$sdk/include"
 local flags="-isysroot $(xcrun --sdk "$sdk" --show-sdk-path) -target $target"
 GOOS="$os" GOARCH=arm64 CGO_ENABLED=1 CC="$(xcrun --sdk "$sdk" -f clang)" CGO_CFLAGS="$flags" CGO_LDFLAGS="$flags" go build -trimpath -buildvcs=false -buildmode=c-archive -o "$tmp/$sdk/libFireTVCore.a" ./bridge/apple
 cp "$tmp/$sdk/libFireTVCore.h" "$tmp/$sdk/include/"
 echo 'module FireTVCore { header "libFireTVCore.h" export * }' > "$tmp/$sdk/include/module.modulemap"
}
build_slice iphoneos ios arm64-apple-ios17.0 & a=$!
build_slice iphonesimulator ios arm64-apple-ios17.0-simulator & b=$!
build_slice macosx darwin arm64-apple-macos14.0 & c=$!
wait "$a"; wait "$b"; wait "$c"
args=()
for sdk in iphoneos iphonesimulator macosx; do
 args+=(-library "$tmp/$sdk/libFireTVCore.a" -headers "$tmp/$sdk/include")
done
xcodebuild -create-xcframework "${args[@]}" -output "$tmp/FireTVCore.xcframework"
mkdir -p "$here/Frameworks"
ditto "$tmp/FireTVCore.xcframework" "$here/Frameworks/FireTVCore.xcframework"
