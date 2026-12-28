#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
build="$PWD/build"
staging="$(mktemp -d "${TMPDIR:-/tmp}/plano.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
app="$staging/Plano.app"
mkdir -p "$app/Contents/"{MacOS,Resources} "$build"

for architecture in arm64 x86_64; do
    swift build -c release --arch "$architecture" --scratch-path "$build/swift-$architecture"
    bin="$(swift build -c release --arch "$architecture" --scratch-path "$build/swift-$architecture" --show-bin-path)"
    cp "$bin/Rooms" "$build/Plano-$architecture"
done
lipo -create "$build/Plano-arm64" "$build/Plano-x86_64" -output "$app/Contents/MacOS/Plano"
strip -S -x "$app/Contents/MacOS/Plano"
cp Support/Info.plist "$app/Contents/Info.plist"
# Sparkle (automatic updates) ships inside the app.
sparkle="$build/swift-arm64/artifacts/sparkle/Sparkle"
framework="$app/Contents/Frameworks/Sparkle.framework"
mkdir -p "$app/Contents/Frameworks"
ditto --norsrc --noextattr --noacl "$sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$framework"
xattr -cr "$framework"
# A public channel (see release.sh): the appcast URL and the public key that update
# packages must match. Without one, Plano only looks for updates when asked.
if [[ -n "${PLANO_UPDATE_FEED_URL:-}" ]]; then
    [[ "$PLANO_UPDATE_FEED_URL" == https://*/appcast.xml ]] || { echo "Update feed must be an HTTPS URL ending in /appcast.xml" >&2; exit 1; }
    : "${PLANO_UPDATE_PUBLIC_KEY:?Sparkle public EdDSA key required (generate_keys -p)}"
    plutil -insert SUFeedURL -string "$PLANO_UPDATE_FEED_URL" "$app/Contents/Info.plist"
    plutil -insert SUPublicEDKey -string "$PLANO_UPDATE_PUBLIC_KEY" "$app/Contents/Info.plist"
    plutil -insert SUEnableAutomaticChecks -bool true "$app/Contents/Info.plist"
    # Installing is always your call: no "install future updates automatically".
    plutil -insert SUAllowsAutomaticUpdates -bool false "$app/Contents/Info.plist"
fi
cat LICENSE THIRD_PARTY_NOTICES.md > "$app/Contents/Resources/LICENSE.txt"
swift -target "$(uname -m)-apple-macosx14.0" -module-cache-path "$build/icon-cache" \
    Support/DrawIcon.swift "$app/Contents/Resources/Plano.icns"

sign_options=()
if [[ "${PLANO_DISTRIBUTION:-0}" == 1 ]]; then
    : "${PLANO_SIGN_IDENTITY:?Developer ID Application identity required}"
    : "${PLANO_NOTARY_PROFILE:?Notary keychain profile required}"
    : "${PLANO_UPDATE_FEED_URL:?Public update channel required}"
    sign_options=(--options runtime --timestamp)
fi
# Sparkle's helpers are signed from the inside out, then the framework, then the app.
sign() { codesign ${sign_options[@]+"${sign_options[@]}"} --force --sign "${PLANO_SIGN_IDENTITY:--}" "$@"; }
sign "$framework/Versions/B/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$framework/Versions/B/XPCServices/Downloader.xpc"
sign "$framework/Versions/B/Autoupdate"
sign "$framework/Versions/B/Updater.app"
sign "$framework"
sign "$app"
codesign --verify --strict --deep "$app"
ditto -c -k --norsrc --noextattr --noacl --keepParent "$app" "$build/Plano-macOS.zip"
if [[ "${PLANO_DISTRIBUTION:-0}" == 1 ]]; then
    xcrun notarytool submit "$build/Plano-macOS.zip" --keychain-profile "$PLANO_NOTARY_PROFILE" --wait
    xcrun stapler staple "$app"
    spctl -a -t execute "$app"
    rm "$build/Plano-macOS.zip"
    ditto -c -k --norsrc --noextattr --noacl --keepParent "$app" "$build/Plano-macOS.zip"
fi
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
# What goes on the server: the package and the appcast that announces it, signed
# with the private key kept in this Mac's keychain.
if [[ -n "${PLANO_UPDATE_FEED_URL:-}" ]]; then
    release="$build/release"
    rm -rf "$release" && mkdir -p "$release"
    cp "$build/Plano-macOS.zip" "$release/Plano-$version.zip"
    # The release notes are this version's section of the changelog.
    awk -v v="## $version " 'index($0, "## ") == 1 { on = index($0, v) == 1; next } on' CHANGELOG.md \
        | sed -E 's#</?kbd>##g' > "$release/Plano-$version.md"
    "$sparkle/bin/generate_appcast" --account "${PLANO_UPDATE_KEY_ACCOUNT:-ed25519}" --embed-release-notes \
        --link "https://plano.theds.com.br" \
        --download-url-prefix "${PLANO_UPDATE_DOWNLOAD_PREFIX:-${PLANO_UPDATE_FEED_URL%appcast.xml}}" "$release"
    printf '%s\n' "$release"
fi
printf '%s\n' "$build/Plano-macOS.zip"
