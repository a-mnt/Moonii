#!/bin/bash
# Compile Moonii et crée le fichier DMG à côté de ce script.
set -euo pipefail
cd "$(dirname "$0")"
RACINE="$PWD"

arret() { printf '\nÉchec : %s\n' "$1" >&2; exit 1; }

# Xcode complet, même si seuls les outils en ligne de commande sont sélectionnés.
if ! xcodebuild -version >/dev/null 2>&1; then
    XCODE="$(mdfind "kMDItemCFBundleIdentifier == 'com.apple.dt.Xcode'" | head -n 1)"
    [ -n "$XCODE" ] || arret "Xcode est introuvable sur ce Mac."
    export DEVELOPER_DIR="$XCODE/Contents/Developer"
    xcodebuild -version >/dev/null 2>&1 || arret "ouvrez Xcode une fois pour terminer son installation, puis relancez ce script."
fi

TRAVAIL="$(mktemp -d "${TMPDIR:-/tmp}/moonii-dmg.XXXXXX")"
trap 'rm -rf "$TRAVAIL"' EXIT
JOURNAL="$RACINE/creer-dmg.log"

# Avec un certificat « Developer ID Application », l'app est signée pour les autres Mac. Avec en plus un accès enregistré sous le nom
# « moonii » (xcrun notarytool store-credentials moonii), elle est certifiée par Apple et s'ouvre sans avertissement.
IDENTITE="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -n 1)"
NUMERO="$(date +%Y%m%d.%H%M)"

echo "1/3  Compilation de Moonii (quelques minutes)…"
if ! xcodebuild -project Moonii.xcodeproj -scheme Moonii -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$TRAVAIL/build" \
    ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= CURRENT_PROJECT_VERSION="$NUMERO" \
    build >"$JOURNAL" 2>&1; then
    grep -E "error:" "$JOURNAL" | sort -u | head -n 20 >&2 || true
    arret "la compilation n'a pas abouti. Détails dans creer-dmg.log."
fi
APP="$TRAVAIL/build/Build/Products/Release/Moonii.app"
[ -d "$APP" ] || arret "Moonii.app n'a pas été produite. Détails dans creer-dmg.log."

echo "2/3  Vérification de l'application…"
if [ -n "$IDENTITE" ]; then
    codesign --force --deep --options runtime --timestamp --entitlements Config/Moonii.entitlements --sign "$IDENTITE" "$APP" >>"$JOURNAL" 2>&1 \
        || arret "la signature avec votre certificat n'a pas abouti. Détails dans creer-dmg.log."
fi
codesign --verify --deep --strict "$APP" || arret "la signature de l'application est incorrecte."
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
echo "     Version $VERSION ($NUMERO), processeurs : $(lipo -archs "$APP/Contents/MacOS/Moonii")"

echo "3/3  Création du DMG…"
mkdir "$TRAVAIL/contenu"
ditto "$APP" "$TRAVAIL/contenu/Moonii.app"
ln -s /Applications "$TRAVAIL/contenu/Applications"
DMG="$RACINE/Moonii-$VERSION.dmg"
hdiutil create -volname "Moonii" -srcfolder "$TRAVAIL/contenu" -fs HFS+ -format UDZO -ov "$DMG" >>"$JOURNAL" 2>&1 \
    || arret "le DMG n'a pas pu être créé. Détails dans creer-dmg.log."
hdiutil verify "$DMG" >>"$JOURNAL" 2>&1 || arret "le DMG est abîmé. Relancez ce script."
if [ -n "$IDENTITE" ] && xcrun notarytool history --keychain-profile moonii >/dev/null 2>&1; then
    echo "     Certification par Apple (quelques minutes)…"
    codesign --sign "$IDENTITE" --timestamp "$DMG" >>"$JOURNAL" 2>&1 || arret "la signature du DMG n'a pas abouti."
    xcrun notarytool submit "$DMG" --keychain-profile moonii --wait >>"$JOURNAL" 2>&1 || arret "l'envoi à Apple a échoué. Détails dans creer-dmg.log."
    xcrun stapler staple "$DMG" >>"$JOURNAL" 2>&1 || arret "Apple n'a pas certifié l'application. Détails dans creer-dmg.log."
    echo "     Certifié : l'app s'ouvrira sans avertissement."
else
    echo "     Non certifié par Apple : au premier lancement sur un autre Mac, passer par Réglages Système, Confidentialité et sécurité, « Ouvrir quand même »."
fi
rm -f "$JOURNAL"

printf '\nTerminé : %s\n' "$DMG"
open -R "$DMG"
