#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
dir="${RUNNER_TEMP:?}/tvia-testflight"
keychain="$dir/signing.keychain-db"
profiles="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
archive="$dir/Tvia.xcarchive"

# Keep certificate details, build settings and distribution logs out of Actions.
exec 3>&1 >/dev/null 2>&1
case "$1" in
prepare)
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
    echo "::add-mask::$team" >&3
    echo "team=$team" >> "$GITHUB_OUTPUT"

    # Repackage OpenSSL 4 PKCS#12 for Security.framework without a plaintext key file.
    openssl="$(brew --prefix openssl@3)/bin/openssl"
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
    security create-keychain -p "$TEMP_PASSWORD" "$keychain"
    security set-keychain-settings -lut 3600 "$keychain"
    security unlock-keychain -p "$TEMP_PASSWORD" "$keychain"
    security import "$dir/import.p12" -k "$keychain" -P "$TEMP_PASSWORD" -T /usr/bin/codesign
    rm -f "$dir/import.p12"
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$TEMP_PASSWORD" "$keychain"
    # delete-keychain removes the temporary entry from this search list.
    security list-keychains -d user | xargs security list-keychains -d user -s "$keychain"
    ;;
archive)
    team=$(plutil -extract TeamIdentifier.0 raw "$dir/profile.plist")
    uuid=$(cat "$dir/uuid")
    ./scripts/archive-ios.sh "$archive" CODE_SIGN_STYLE=Manual \
        DEVELOPMENT_TEAM="$team" CODE_SIGN_IDENTITY="Apple Distribution" \
        PROVISIONING_PROFILE_SPECIFIER="$uuid" \
        CURRENT_PROJECT_VERSION="$GITHUB_RUN_NUMBER.$GITHUB_RUN_ATTEMPT"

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
    [[ "${ASC_KEY_ID:?}" =~ ^[A-Za-z0-9]+$ ]]
    key="$dir/AuthKey_$ASC_KEY_ID.p8"
    printf %s "${ASC_API_KEY_BASE64:?}" | base64 -D > "$key"
    unset ASC_API_KEY_BASE64
    xcodebuild -exportArchive -archivePath "$archive" -exportPath "$dir/export" \
        -exportOptionsPlist "$dir/ExportOptions.plist" -allowProvisioningUpdates \
        -authenticationKeyPath "$key" -authenticationKeyID "$ASC_KEY_ID" \
        -authenticationKeyIssuerID "${ASC_ISSUER_ID:?}"
    ;;
cleanup)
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
