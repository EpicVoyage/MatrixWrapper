#!/bin/sh
# Builds build/MatrixFixed.saver from MatrixFixed.m and Matrix.saver, plus a zip of it for a release download.
# Usage: ./build.sh [path/to/Matrix.saver]
# The default is the unmodified Matrix.saver included in this repository.

set -eu

SCRIPTS=$(dirname "$0")
MATRIX="${1:-${SCRIPTS}/Matrix.saver}"
OUT="${SCRIPTS}/build/MatrixFixed.saver"
ZIP="${SCRIPTS}/build/MatrixFixed.zip"
TESTED_VERSION="Matrix 1.1.5"

if [ ! -d "${MATRIX}" ]; then
	echo "Matrix.saver not found at ${MATRIX}." >&2
	echo "Download it from https://github.com/monroewilliams/MatrixDownload/releases and pass its path (build.sh /path/to/Matrix.saver)." >&2
	exit 1
fi
if ! xcrun --find clang > /dev/null 2>&1; then
	echo "No compiler found. Install the command line tools with: xcode-select --install" >&2
	exit 1
fi
# A modified or damaged copy would be wrapped and shipped as if it were the original, so stop here.
if ! codesign --verify "${MATRIX}" 2> /dev/null; then
	echo "${MATRIX} fails its signature check. Use an unmodified download." >&2
	exit 1
fi
# The strings file is UTF-16, which plutil reads and sed does not.
VERSION=$(plutil -extract CFBundleShortVersionString raw -o - "${MATRIX}/Contents/Resources/en.lproj/InfoPlist.strings" \
	2> /dev/null || true)
if [ "${VERSION}" != "${TESTED_VERSION}" ]; then
	echo "Warning: this was tested with ${TESTED_VERSION}, and you have '${VERSION}'. Building anyway." >&2
fi

rm -rf "${OUT}" "${ZIP}"
mkdir -p "${OUT}/Contents/MacOS" "${OUT}/Contents/Resources"
cp "${SCRIPTS}/Info.plist" "${OUT}/Contents/Info.plist"
cp -R "${MATRIX}" "${OUT}/Contents/Resources/Matrix.saver"

xcrun clang -arch arm64 -arch x86_64 -bundle -fobjc-arc -Wall -Wextra -Wno-unused-parameter \
	-mmacosx-version-min=14.0 \
	-framework Cocoa -framework ScreenSaver -framework QuartzCore \
	-o "${OUT}/Contents/MacOS/MatrixFixed" "${SCRIPTS}/MatrixFixed.m"

# An ad hoc signature is enough to run it. Matrix.saver inside keeps its own signature.
codesign --force --sign - "${OUT}"

# ditto keeps the bundle's layout and permissions intact. Local attributes, such as the quarantine flag
# from downloading Matrix, stay out of the zip.
ditto -c -k --norsrc --noextattr --keepParent "${OUT}" "${ZIP}"
echo "Built ${OUT}"
echo "Packaged ${ZIP}"
