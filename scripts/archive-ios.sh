#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
archive=$1
shift
xcodebuild -quiet -project apps/apple/FireTV.xcodeproj -scheme FireTV \
    -configuration Release -destination 'generic/platform=iOS' \
    -onlyUsePackageVersionsFromResolvedFile -archivePath "$archive" \
    -derivedDataPath "${archive%/*}/ArchiveDerivedData" "$@" archive
