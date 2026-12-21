#!/bin/sh
# Builds MatrixFixed.m in a temporary folder and runs MatrixFixedTest.m against it. It doesn't touch build/.
# Usage: ./test.sh

set -eu

SCRIPTS=$(dirname "$0")
MATRIX="${SCRIPTS}/Matrix.saver"

if [ ! -d "${MATRIX}" ]; then
	echo "Matrix.saver not found at ${MATRIX}. Restore it with: git checkout -- Matrix.saver" >&2
	exit 1
fi
if ! xcrun --find clang > /dev/null 2>&1; then
	echo "No compiler found. Install the command line tools with: xcode-select --install" >&2
	exit 1
fi

TEMP=$(mktemp -d "${TMPDIR:-/tmp}/matrixfixed.XXXXXX")
trap 'rm -rf "${TEMP}"' EXIT
OUT="${TEMP}/MatrixFixed.saver"

mkdir -p "${OUT}/Contents/MacOS" "${OUT}/Contents/Resources"
cp "${SCRIPTS}/Info.plist" "${OUT}/Contents/Info.plist"
cp -R "${MATRIX}" "${OUT}/Contents/Resources/Matrix.saver"
xcrun clang -bundle -fobjc-arc -Wall -Wextra -Wno-unused-parameter -mmacosx-version-min=14.0 \
	-framework Cocoa -framework ScreenSaver -framework QuartzCore \
	-o "${OUT}/Contents/MacOS/MatrixFixed" "${SCRIPTS}/MatrixFixed.m"
xcrun clang -fobjc-arc -Wall -Wextra -mmacosx-version-min=14.0 \
	-framework Cocoa -framework ScreenSaver -framework QuartzCore \
	-o "${TEMP}/test" "${SCRIPTS}/MatrixFixedTest.m"

"${TEMP}/test" "${OUT}"
