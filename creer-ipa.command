#!/bin/bash
# Compile Moonii pour iPhone et iPad et crée le fichier .ipa à côté de ce script.
#   ./creer-ipa.command                   signé avec votre compte Apple : s'installe sur vos appareils enregistrés
#   ./creer-ipa.command --sans-signature  non signé : à signer ensuite avec un autre outil
# Pour une autre équipe que celle du projet : EQUIPE=ABCDE12345 ./creer-ipa.command
set -euo pipefail
cd "$(dirname "$0")"
RACINE="$PWD"

arret() { printf '\nÉchec : %s\n' "$1" >&2; exit 1; }

SIGNER=oui
case "${1:-}" in
    "") ;;
    --sans-signature) SIGNER=non ;;
    *) arret "option inconnue « $1 ». La seule option est --sans-signature." ;;
esac

# Xcode complet, même si seuls les outils en ligne de commande sont sélectionnés.
if ! xcodebuild -version >/dev/null 2>&1; then
    XCODE="$(mdfind "kMDItemCFBundleIdentifier == 'com.apple.dt.Xcode'" | head -n 1)"
    [ -n "$XCODE" ] || arret "Xcode est introuvable sur ce Mac."
    export DEVELOPER_DIR="$XCODE/Contents/Developer"
    xcodebuild -version >/dev/null 2>&1 || arret "ouvrez Xcode une fois pour terminer son installation, puis relancez ce script."
fi
xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1 \
    || arret "la plateforme iOS n'est pas installée. Dans Xcode : Settings, Components, puis iOS."

TRAVAIL="$(mktemp -d "${TMPDIR:-/tmp}/moonii-ipa.XXXXXX")"
trap 'rm -rf "$TRAVAIL"' EXIT
JOURNAL="$RACINE/creer-ipa.log"
NUMERO="$(date +%Y%m%d.%H%M)"

if [ "$SIGNER" = oui ]; then
    # Xcode crée ou renouvelle lui-même le certificat et le profil.
    REGLAGES=(-allowProvisioningUpdates)
    if [ -n "${EQUIPE:-}" ]; then REGLAGES+=("DEVELOPMENT_TEAM=$EQUIPE"); fi
else
    REGLAGES=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= DEVELOPMENT_TEAM=)
fi

echo "1/3  Compilation de Moonii pour iPhone et iPad (quelques minutes)…"
if ! xcodebuild -project Moonii.xcodeproj -scheme Moonii -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath "$TRAVAIL/build" \
    CURRENT_PROJECT_VERSION="$NUMERO" "${REGLAGES[@]}" \
    build >"$JOURNAL" 2>&1; then
    grep -E "error:" "$JOURNAL" | sort -u | head -n 20 >&2 || true
    if [ "$SIGNER" = oui ] && grep -qiE "provisioning profile|signing certificate|No Account|requires a development team|no devices" "$JOURNAL"; then
        arret "la signature n'a pas abouti. Vérifiez votre compte dans Xcode (Settings, Accounts), lancez une fois Moonii sur votre iPhone avec ⌘R, puis recommencez. Détails dans creer-ipa.log."
    fi
    arret "la compilation n'a pas abouti. Détails dans creer-ipa.log."
fi
APP="$TRAVAIL/build/Build/Products/Release-iphoneos/Moonii.app"
[ -d "$APP" ] || arret "Moonii.app n'a pas été produite. Détails dans creer-ipa.log."

echo "2/3  Vérification de l'application…"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Info.plist")"
echo "     Version $VERSION ($NUMERO)"
if [ "$SIGNER" = oui ]; then
    codesign --verify --deep --strict "$APP" >>"$JOURNAL" 2>&1 || arret "la signature de l'application est incorrecte. Détails dans creer-ipa.log."
    PROFIL="$APP/embedded.mobileprovision"
    [ -f "$PROFIL" ] || arret "l'application n'a pas de profil d'installation. Lancez une fois Moonii sur votre iPhone avec ⌘R, puis recommencez."
    if security cms -D -i "$PROFIL" >"$TRAVAIL/profil.plist" 2>>"$JOURNAL"; then
        FIN="$(/usr/libexec/PlistBuddy -c 'Print :ExpirationDate' "$TRAVAIL/profil.plist" 2>/dev/null || true)"
        NOMBRE="$(/usr/libexec/PlistBuddy -c 'Print :ProvisionedDevices' "$TRAVAIL/profil.plist" 2>/dev/null | grep -c '^ ' || true)"
        echo "     Appareils autorisés : ${NOMBRE:-0}. Valable jusqu'au : ${FIN:-date inconnue}"
    fi
    IPA="$RACINE/Moonii-$VERSION.ipa"
else
    IPA="$RACINE/Moonii-$VERSION-non-signe.ipa"
fi

echo "3/3  Création du fichier .ipa…"
mkdir "$TRAVAIL/Payload"
ditto "$APP" "$TRAVAIL/Payload/Moonii.app"
(cd "$TRAVAIL" && zip -qry Moonii.ipa Payload) || arret "le fichier .ipa n'a pas pu être créé."
unzip -tq "$TRAVAIL/Moonii.ipa" >>"$JOURNAL" 2>&1 || arret "le fichier .ipa est abîmé. Relancez ce script."
mv -f "$TRAVAIL/Moonii.ipa" "$IPA"
rm -f "$JOURNAL"

printf '\nTerminé : %s\n' "$IPA"
if [ "$SIGNER" = oui ]; then
    echo "Pour l'installer : dans Xcode, Window, Devices and Simulators, choisissez l'appareil, puis glissez le fichier dans « Installed Apps »."
    echo "Ne publiez pas ce fichier : il contient les identifiants de vos appareils. Pour GitHub, utilisez --sans-signature."
else
    echo "Ce fichier ne s'installe pas tel quel : il doit d'abord être signé."
fi
open -R "$IPA"
