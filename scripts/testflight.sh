#!/bin/bash
set -euo pipefail
umask 077
# Keep certificate details, build settings and distribution logs out of Actions.
exec 3>&1 >/dev/null 2>&1
phase="Initialization"
trap 'if (( $? != 0 )); then printf "::error::%s failed\n" "$phase" >&3; fi' EXIT

cd "$(dirname "$0")/.."
dir="${RUNNER_TEMP:?}/tvia-testflight"
keychain="$dir/signing.keychain-db"
profiles="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
archive="$dir/Tvia.xcarchive"

case "$1" in
prepare)
    phase="Provisioning profile installation"
    mkdir "$dir"
    printf %s "$APPLE_PROFILE_BASE64" | base64 -D > "$dir/profile.mobileprovision"
    security cms -D -i "$dir/profile.mobileprovision" > "$dir/profile.plist"
    uuid=$(plutil -extract UUID raw "$dir/profile.plist")
    team=$(plutil -extract TeamIdentifier.0 raw "$dir/profile.plist")
    [[ "$uuid" =~ ^[A-Fa-f0-9-]+$ && "$team" =~ ^[A-Z0-9]+$ ]]
    mkdir -p "$profiles"
    [[ ! -e "$profiles/$uuid.mobileprovision" ]]
    echo "$uuid" > "$dir/uuid"
    cp "$dir/profile.mobileprovision" "$profiles/$uuid.mobileprovision"

    # Repackage OpenSSL 4 PKCS#12 for Security.framework without a plaintext key file.
    phase="Homebrew OpenSSL selection"
    openssl=
    for formula in openssl@4 openssl openssl@3; do
        prefix=$(brew --prefix "$formula") || continue
        candidate="$prefix/bin/openssl"
        [[ -f "$candidate" && -x "$candidate" ]] || continue
        version=$("$candidate" version) || continue
        case "$version" in
            "OpenSSL 4."*|"OpenSSL 3."*) openssl=$candidate; break ;;
        esac
    done
    [[ -n "$openssl" ]]

    phase="PKCS#12 conversion"
    TEMP_PASSWORD=$("$openssl" rand -hex 32)
    export TEMP_PASSWORD
    printf %s "$APPLE_CERTIFICATE_BASE64" | base64 -D > "$dir/source.p12"
    p12=("$openssl" pkcs12 -in "$dir/source.p12" -passin env:APPLE_CERTIFICATE_PASSWORD)
    "${p12[@]}" -nokeys -out "$dir/certs.pem"
    "${p12[@]}" -nocerts -noenc |
        "$openssl" pkcs12 -export -inkey /dev/stdin -in "$dir/certs.pem" \
            -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES \
            -macalg sha1 -passout env:TEMP_PASSWORD -out "$dir/import.p12"
    rm -f "$dir/source.p12" "$dir/certs.pem"
    phase="Temporary keychain setup"
    security create-keychain -p "$TEMP_PASSWORD" "$keychain"
    security set-keychain-settings -lut 3600 "$keychain"
    security unlock-keychain -p "$TEMP_PASSWORD" "$keychain"
    phase="Signing identity import"
    security import "$dir/import.p12" -k "$keychain" -P "$TEMP_PASSWORD" -T /usr/bin/codesign
    rm -f "$dir/import.p12"
    phase="Keychain access setup"
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$TEMP_PASSWORD" "$keychain"
    # delete-keychain removes the temporary entry from this search list.
    security list-keychains -d user | xargs security list-keychains -d user -s "$keychain"

    phase="Profile team registration"
    echo "::add-mask::$team" >&3
    echo "team=$team" >> "$GITHUB_OUTPUT"
    ;;
archive)
    phase="iOS Release archive"
    team=$(plutil -extract TeamIdentifier.0 raw "$dir/profile.plist")
    uuid=$(cat "$dir/uuid")
    # Allocate under testflight-ios after CI, independent of workflow start order.
    # Ten-second slots since 2026-01-01 UTC, split into CFBundleVersion's 4.2.2 digits.
    slot=$(( ($(date +%s) - 1767225600) / 10 ))
    (( slot >= 0 && slot < 99980000 )) || exit 1
    build="$((2 + slot / 10000)).$((slot / 100 % 100)).$((slot % 100))"
    ./scripts/archive-ios.sh "$archive" CODE_SIGN_STYLE=Manual \
        DEVELOPMENT_TEAM="$team" CODE_SIGN_IDENTITY="Apple Distribution" \
        PROVISIONING_PROFILE_SPECIFIER="$uuid" \
        CURRENT_PROJECT_VERSION="$build"

    # Never release the upload slot within the same numbering interval.
    (( $(date +%s) >= 1767225600 + (slot + 1) * 10 )) || sleep 10

    phase="Export options generation"
    cat > "$dir/ExportOptions.plist" <<PLIST
<plist version="1.0">
<dict>
    <key>method</key><string>app-store-connect</string>
    <key>destination</key><string>upload</string>
    <key>testFlightInternalTestingOnly</key><true/>
    <key>manageAppVersionAndBuildNumber</key><false/>
    <key>signingStyle</key><string>manual</string>
    <key>signingCertificate</key><string>Apple Distribution</string>
    <key>teamID</key><string>$team</string>
    <key>provisioningProfiles</key>
    <dict><key>com.nhosoya.tvia</key><string>$uuid</string></dict>
</dict>
</plist>
PLIST
    ;;
upload)
    phase="API key preparation"
    [[ "${ASC_KEY_ID:?}" =~ ^[A-Za-z0-9]+$ ]]
    key="$dir/AuthKey_$ASC_KEY_ID.p8"
    printf %s "${ASC_API_KEY_BASE64:?}" | base64 -D > "$key"
    unset ASC_API_KEY_BASE64
    phase="TestFlight upload"
    xcodebuild -exportArchive -archivePath "$archive" -exportPath "$dir/export" \
        -exportOptionsPlist "$dir/ExportOptions.plist" -allowProvisioningUpdates \
        -authenticationKeyPath "$key" -authenticationKeyID "$ASC_KEY_ID" \
        -authenticationKeyIssuerID "${ASC_ISSUER_ID:?}"
    ;;
cleanup)
    phase="Signing file cleanup"
    [[ -d "$dir" ]] || exit 0
    status=0
    if [[ -f "$dir/uuid" ]]; then
        rm -f "$profiles/$(cat "$dir/uuid").mobileprovision" || status=1
    fi
    if [[ -f "$keychain" ]]; then
        security delete-keychain "$keychain" || status=1
    fi
    rm -rf "$dir"
    exit "$status"
    ;;
*) exit 1 ;;
esac
