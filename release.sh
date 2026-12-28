#!/bin/bash
# Builds what a public version needs: the DMG people download, and the package and
# appcast that installed copies update from. It publishes nothing.
#
# Two secrets stay in the maintainer's keychain: the Sparkle key (account app.plano.mac)
# that signs update packages, and the certificate that signs the app. The certificate is
# self-signed, so macOS still warns on the first open, but it's the same in every
# version, and that is how macOS recognizes Plano after an update.
set -euo pipefail
cd "$(dirname "$0")"
version=$(plutil -extract CFBundleShortVersionString raw Support/Info.plist)
export PLANO_SIGN_IDENTITY="${PLANO_SIGN_IDENTITY:-Plano Release Signing}"
export PLANO_UPDATE_FEED_URL="https://plano.theds.com.br/appcast.xml"
export PLANO_UPDATE_PUBLIC_KEY="I3QU8tMaGF/AEoh4VMV+9yBi/XpeF7NdsyAMJ1DQB6M="
export PLANO_UPDATE_KEY_ACCOUNT="app.plano.mac"
export PLANO_UPDATE_DOWNLOAD_PREFIX="https://github.com/Douglock/plano/releases/download/v$version/"
./build-plano.sh
./build-dmg.sh
echo "Attach to the v$version release: build/Plano.dmg and build/release/Plano-$version.zip"
echo "Then, on the site: build/release/appcast.xml"
