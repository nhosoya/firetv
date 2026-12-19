#!/bin/bash
set -euo pipefail
script="$PWD/scripts/testflight-changes.sh"
repo=$(mktemp -d)
trap 'rm -rf "$repo"' EXIT
cd "$repo"
git init -q
git config user.name Test
git config user.email test@example.invalid
git commit -qm base --allow-empty
base=$(git rev-parse HEAD)

check() {
    local expected=$1
    shift
    local actual
    actual=$(bash "$script" "$@")
    [[ $actual == "changed=$expected" ]] || { echo "Unexpected $actual for $*" >&2; exit 1; }
}
add() {
    mkdir -p "$(dirname "$1")"
    touch "$1"
    git add -- "$1"
    git commit -qm "$1"
    check "$2" HEAD^ HEAD
}

check false HEAD HEAD
for path in README.ja.md apps/apple/README.md docs/commands.md cmd/firetv/main.go \
    internal/adbexec/client.go internal/firetv/client_test.go bridge/apple/main_test.go \
    internal/firetv/testdata/example apps/apple/Tests/ConnectionTests.swift \
    scripts/check-apple.sh .github/workflows/ci.yml; do
    add "$path" false
done
check false "$base" HEAD
for path in apps/apple/App/FireTV.swift apps/apple/App/Bonjour.plist \
    apps/apple/App/AppIcon.icon/Assets/Television.svg apps/apple/FireTV.xcconfig \
    apps/apple/FireTV.xcodeproj/project.pbxproj \
    apps/apple/FireTV.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved \
    bridge/apple/main.go internal/firetv/client.go go.mod go.sum \
    scripts/build-apple-core.sh scripts/archive-ios.sh scripts/testflight.sh; do
    add "$path" true
done
git mv internal/firetv/client.go internal/adbexec/moved.go
git commit -qm move
check true HEAD^ HEAD
git rm -q go.sum
git commit -qm delete
check true HEAD^ HEAD
candidate=$(git rev-parse HEAD)
add docs/last.md false
add cmd/firetv/new.go false
check false "$candidate" HEAD
add apps/apple/App/New.swift true
add docs/after.md false
check true "$candidate" HEAD
check true "$base" HEAD
if bash "$script" missing HEAD 2>/dev/null; then exit 1; fi
