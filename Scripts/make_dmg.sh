#!/usr/bin/env bash
#
# Packages dist/Auto Clicker.app into a compressed DMG with the usual
# drag-to-Applications layout.
#
# Usage: Scripts/make_dmg.sh [version]
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="Auto Clicker"
DIST_DIR="dist"
APP_DIR="${DIST_DIR}/${APP_NAME}.app"

VERSION="${1:-${VERSION:-$(git describe --tags --abbrev=0 2>/dev/null || echo "0.0.0-dev")}}"
VERSION="${VERSION#v}"
DMG_PATH="${DIST_DIR}/AutoClicker-${VERSION}.dmg"

if [[ ! -d "${APP_DIR}" ]]; then
	echo "error: ${APP_DIR} not found — run Scripts/build_app.sh first" >&2
	exit 1
fi

STAGING="$(mktemp -d)"
trap 'rm -rf "${STAGING}"' EXIT

cp -R "${APP_DIR}" "${STAGING}/"
# The Applications alias is what makes the window a drag-and-drop installer.
ln -s /Applications "${STAGING}/Applications"

rm -f "${DMG_PATH}"
hdiutil create \
	-volname "${APP_NAME}" \
	-srcfolder "${STAGING}" \
	-ov -format UDZO \
	-fs HFS+ \
	"${DMG_PATH}" >/dev/null

echo "==> Built ${DMG_PATH} ($(du -h "${DMG_PATH}" | cut -f1))"
