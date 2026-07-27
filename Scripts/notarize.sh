#!/usr/bin/env bash
#
# Submits a signed artifact to Apple for notarization and staples the ticket.
# Stapling matters: it lets a downloaded app launch cleanly even offline.
#
# Requires:
#   AC_APPLE_ID   Apple ID email of the developer account
#   AC_TEAM_ID    10-character team identifier
#   AC_PASSWORD   app-specific password (appleid.apple.com → Sign-In and Security)
#
# Usage: Scripts/notarize.sh <path to .app or .dmg>
set -euo pipefail

TARGET="${1:?usage: notarize.sh <path to .app or .dmg>}"

for var in AC_APPLE_ID AC_TEAM_ID AC_PASSWORD; do
	if [[ -z "${!var:-}" ]]; then
		echo "error: ${var} is not set" >&2
		exit 1
	fi
done

SUBMISSION="${TARGET}"
CLEANUP=""

# notarytool takes a .zip, .dmg, or .pkg — an .app bundle must be zipped first,
# with ditto so the signature and symlinks survive the round trip.
if [[ "${TARGET}" == *.app ]]; then
	SUBMISSION="$(mktemp -d)/upload.zip"
	CLEANUP="$(dirname "${SUBMISSION}")"
	ditto -c -k --keepParent "${TARGET}" "${SUBMISSION}"
fi

echo "==> Submitting $(basename "${TARGET}") for notarization (this can take a few minutes)"
set +e
xcrun notarytool submit "${SUBMISSION}" \
	--apple-id "${AC_APPLE_ID}" \
	--team-id "${AC_TEAM_ID}" \
	--password "${AC_PASSWORD}" \
	--wait
STATUS=$?
set -e

[[ -n "${CLEANUP}" ]] && rm -rf "${CLEANUP}"

if [[ ${STATUS} -ne 0 ]]; then
	echo "error: notarization failed. Inspect the log with:" >&2
	echo "  xcrun notarytool log <submission-id> --apple-id ... --team-id ... --password ..." >&2
	exit ${STATUS}
fi

echo "==> Stapling ticket"
xcrun stapler staple "${TARGET}"
xcrun stapler validate "${TARGET}"

echo "==> Notarized: ${TARGET}"
