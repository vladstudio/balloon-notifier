#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

INSTALL_DIR="${INSTALL_DIR:-${HOME}/.local/bin}"

echo "Building balloon-notifier (release)..."
swift build -c release

BIN_PATH=".build/release/balloon-notifier"
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application:/ {print $2; exit}')}"

if [[ -n "${IDENTITY}" ]]; then
  codesign --force --options runtime --sign "${IDENTITY}" "${BIN_PATH}"
else
  codesign --force --sign - "${BIN_PATH}"
fi

mkdir -p "${INSTALL_DIR}"
rm -f "${INSTALL_DIR}/balloon-notifier"
cp -f "${BIN_PATH}" "${INSTALL_DIR}/balloon-notifier"
chmod 755 "${INSTALL_DIR}/balloon-notifier"
echo "Installed: ${INSTALL_DIR}/balloon-notifier"
