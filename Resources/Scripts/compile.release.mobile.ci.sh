#!/bin/zsh

set -euo pipefail

# This script starts with `git clean -fdx` and `git reset --hard`: it deletes
# uncommitted changes and ignored files such as Configuration/Developer.xcconfig.
# It runs on CI (CI=true). For a local release build, commit or stash first and
# set APPSTORM_ALLOW_CLEAN=1.
if [ "${CI:-}" != "true" ] && [ "${APPSTORM_ALLOW_CLEAN:-}" != "1" ]; then
    echo "[-] refusing to run outside CI: this script discards uncommitted and ignored files." >&2
    echo "[-] Commit or stash your work, then rerun with APPSTORM_ALLOW_CLEAN=1." >&2
    exit 1
fi

SRCROOT=$(realpath "$1")
TARGET_IPA=$2

WORKSPACE="$SRCROOT/AppStorm.xcworkspace"
SCHEME="AppStorm"
BUILD_PRODUCT="AppStorm.app"

cd $SRCROOT

git clean -fdx -f
git reset --hard

# Generate Developer.xcconfig for CI (codesign completely disabled)
cat >"$SRCROOT/Configuration/Developer.xcconfig" <<'EOF'
// CI-generated Developer.xcconfig
// Code signing is completely disabled for CI builds
DEVELOPMENT_TEAM =
CODE_SIGN_STYLE = Manual
CODE_SIGN_IDENTITY =
CODE_SIGN_IDENTITY[sdk=macosx*] =
CODE_SIGNING_REQUIRED = NO
CODE_SIGNING_ALLOWED = NO
EOF

# Store AMD proofs and kbsync downloads come from the ipatool bridge. Set
# APPSTORM_IPATOOL=0 to build the ApplePackage-only app instead.
if [ "${APPSTORM_IPATOOL:-${ASSPP_IPATOOL:-1}}" != "0" ]; then
    bash "$SRCROOT/Resources/Scripts/build.ipatool.sh" "$SRCROOT"
fi

read -r APP_VERSION APP_BUILD < <(bash "$SRCROOT/Resources/Scripts/version.sh" "$SRCROOT")
echo "[*] building App Storm $APP_VERSION ($APP_BUILD)"

# CI keeps Swift package checkouts outside the repository so they can be cached
# across builds (`git clean -fdx` above would delete them otherwise).
SPM_DIR="${APPSTORM_SPM_DIR:-${ASSPP_SPM_DIR:-}}"
SPM_ARGS=()
if [ -n "$SPM_DIR" ]; then
    mkdir -p "$SPM_DIR"
    SPM_ARGS=(-clonedSourcePackagesDirPath "$SPM_DIR")
fi

xcodebuild -workspace "$WORKSPACE" \
    -scheme "$SCHEME" \
    -configuration Release \
    -derivedDataPath "$SRCROOT/build/DerivedDataApp" \
    -destination 'generic/platform=iOS' \
    "${SPM_ARGS[@]}" \
    build \
    MARKETING_VERSION="$APP_VERSION" CURRENT_PROJECT_VERSION="$APP_BUILD" \
    DEVELOPMENT_TEAM="" CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGN_ENTITLEMENTS="" CODE_SIGNING_ALLOWED="NO" \
    GCC_GENERATE_DEBUGGING_SYMBOLS=YES STRIP_INSTALLED_PRODUCT=NO \
    COPY_PHASE_STRIP=NO UNSTRIPPED_PRODUCT=NO \
    | xcbeautify

BUILD_PRODUCT_PATH=""
for i in $(find "$SRCROOT/build/DerivedDataApp" -name "$BUILD_PRODUCT"); do
    BUILD_PRODUCT_PATH=$i
    break
done
BUILD_PRODUCT_PATH=$(realpath "$BUILD_PRODUCT_PATH")

if [ -z "$BUILD_PRODUCT_PATH" ]; then
    echo "[-] build product not found"
    exit 1
fi

echo "[+] build product path: $BUILD_PRODUCT_PATH"

echo "[+] packaging..."
pushd "$SRCROOT/build"
mkdir -p Payload
cp -r "$BUILD_PRODUCT_PATH" Payload
zip -r "$TARGET_IPA" Payload
rm -rf Payload
popd

echo "[+] done"
