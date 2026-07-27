#!/usr/bin/env bash
#
# Builds a universal (Apple Silicon + Intel) "Auto Clicker.app" into dist/ and signs it.
#
# Signing identity resolution, in order:
#   1. $SIGN_IDENTITY                          — explicit, used by CI
#   2. the first "Developer ID Application"    — the identity that allows distribution
#   3. ad-hoc ("-")                            — runs locally, but downloads will be blocked
#
# Usage: Scripts/build_app.sh [version]
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="Auto Clicker"
BUNDLE_ID="${BUNDLE_ID:-com.crosbybi.autoclicker}"
COPYRIGHT="Copyright © $(date +%Y) Brandon Crosby Reyes. MIT licensed."
DIST_DIR="dist"
APP_DIR="${DIST_DIR}/${APP_NAME}.app"

# Version: argument, else $VERSION, else the current git tag, else a dev placeholder.
VERSION="${1:-${VERSION:-$(git describe --tags --abbrev=0 2>/dev/null || echo "0.0.0-dev")}}"
VERSION="${VERSION#v}"
# Monotonic build number so macOS treats every release as newer than the last.
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"

echo "==> Building ${APP_NAME} ${VERSION} (build ${BUILD})"

# --- Compile -----------------------------------------------------------------
# Each slice is cross-compiled separately and lipo'd together, rather than using
# `swift build --arch arm64 --arch x86_64`: that path needs Xcode's xcbuild, and this
# project deliberately builds with Command Line Tools alone.
DEPLOYMENT_TARGET="13.0"
BINARY="${DIST_DIR}/AutoClicker-universal"
mkdir -p "${DIST_DIR}"

SLICES=()
for arch in arm64 x86_64; do
	echo "==> Compiling ${arch} slice"
	swift build -c release \
		--product AutoClicker \
		--scratch-path ".build/${arch}" \
		-Xswiftc -target -Xswiftc "${arch}-apple-macos${DEPLOYMENT_TARGET}"

	slice=".build/${arch}/release/AutoClicker"
	if [[ ! -f "${slice}" ]]; then
		echo "error: expected binary at ${slice}" >&2
		exit 1
	fi
	SLICES+=("${slice}")
done

lipo -create "${SLICES[@]}" -output "${BINARY}"

# --- Assemble the bundle -----------------------------------------------------
rm -rf "${APP_DIR}"
mkdir -p "${APP_DIR}/Contents/MacOS" "${APP_DIR}/Contents/Resources"

cp "${BINARY}" "${APP_DIR}/Contents/MacOS/AutoClicker"
chmod +x "${APP_DIR}/Contents/MacOS/AutoClicker"
rm -f "${BINARY}"

if [[ -f "Resources/AppIcon.icns" ]]; then
	cp "Resources/AppIcon.icns" "${APP_DIR}/Contents/Resources/AppIcon.icns"
else
	echo "warning: Resources/AppIcon.icns missing — run 'make icon'" >&2
fi

sed -e "s|__VERSION__|${VERSION}|g" \
	-e "s|__BUILD__|${BUILD}|g" \
	-e "s|__BUNDLE_ID__|${BUNDLE_ID}|g" \
	-e "s|__COPYRIGHT__|${COPYRIGHT}|g" \
	Resources/Info.plist.template >"${APP_DIR}/Contents/Info.plist"

printf 'APPL????' >"${APP_DIR}/Contents/PkgInfo"

# --- Sign --------------------------------------------------------------------
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
	# `|| true`: no Developer ID on this machine is a normal case (it falls back to ad-hoc),
	# not a build failure — without it, grep's exit 1 would trip `set -e`.
	SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null |
		grep "Developer ID Application" | head -1 |
		sed -E 's/.*"(.*)"/\1/' || true)"
fi

if [[ -z "${SIGN_IDENTITY:-}" ]]; then
	echo "==> No Developer ID found; signing ad-hoc (local use only)"
	SIGN_IDENTITY="-"
	TIMESTAMP_FLAG=""
else
	echo "==> Signing as: ${SIGN_IDENTITY}"
	# A secure timestamp is required for notarization.
	TIMESTAMP_FLAG="--timestamp"
fi

# The hardened runtime is mandatory for notarization. It does not interfere with
# posting CGEvents — that is gated by the Accessibility permission (TCC), not entitlements.
codesign --force --sign "${SIGN_IDENTITY}" \
	--options runtime \
	${TIMESTAMP_FLAG} \
	"${APP_DIR}/Contents/MacOS/AutoClicker"

codesign --force --sign "${SIGN_IDENTITY}" \
	--options runtime \
	${TIMESTAMP_FLAG} \
	"${APP_DIR}"

echo "==> Verifying signature"
codesign --verify --deep --strict --verbose=2 "${APP_DIR}"

echo "==> Architectures: $(lipo -archs "${APP_DIR}/Contents/MacOS/AutoClicker")"
echo "==> Built ${APP_DIR}"
