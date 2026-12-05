#!/bin/bash
#
# Builds SpaceLens.app from source.
#
#   ./build.sh            build for this Mac
#   ./build.sh --run      build, then launch the app
#   ./build.sh --install  build, copy to ~/Applications, then launch
#
# Requires: Xcode Command Line Tools (xcode-select --install)

set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="SpaceLens"
APP="${APP_NAME}.app"

if ! command -v swift >/dev/null 2>&1; then
  echo "error: 'swift' not found. Install the Xcode Command Line Tools:"
  echo "         xcode-select --install"
  exit 1
fi

FREE_KB=$(df -k . | awk 'NR==2 {print $4}')
if [ "${FREE_KB}" -lt 700000 ]; then
  echo "warning: only $((FREE_KB / 1024)) MB free. The build needs roughly 300-600 MB."
  echo "         If it fails with 'No space left on device', empty the Trash"
  echo "         or run:  rm -rf ~/Library/Developer/Xcode/DerivedData"
fi

echo "==> Compiling (release)..."
swift build -c release
BIN=$(swift build -c release --show-bin-path)

if [ ! -x "${BIN}/${APP_NAME}" ]; then
  echo "error: build produced no executable at ${BIN}/${APP_NAME}"
  exit 1
fi

echo "==> Assembling ${APP}..."
rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"
cp "${BIN}/${APP_NAME}" "${APP}/Contents/MacOS/${APP_NAME}"
cp Info.plist "${APP}/Contents/Info.plist"
printf 'APPL????' > "${APP}/Contents/PkgInfo"

# Sign with a stable local certificate so macOS keeps the Full Disk Access
# grant across rebuilds (an ad-hoc signature changes every build, and TCC
# silently stops honouring the old grant even though the switch stays on).
SIGN_ID="SpaceLens Local Signing"
if ! security find-identity -p codesigning 2>/dev/null | grep -q "${SIGN_ID}"; then
  echo "==> Creating local code-signing certificate '${SIGN_ID}' (one time)..."
  TMPD=$(mktemp -d)
  cat > "${TMPD}/cert.cnf" <<CNF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = ${SIGN_ID}
[ ext ]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "${TMPD}/key.pem" -out "${TMPD}/cert.pem" -config "${TMPD}/cert.cnf" >/dev/null 2>&1
  /usr/bin/openssl pkcs12 -export -inkey "${TMPD}/key.pem" -in "${TMPD}/cert.pem" \
    -out "${TMPD}/id.p12" -passout pass:spacelens >/dev/null 2>&1
  security import "${TMPD}/id.p12" -k "${HOME}/Library/Keychains/login.keychain-db" \
    -P spacelens -T /usr/bin/codesign >/dev/null 2>&1 || true
  rm -rf "${TMPD}"
fi

echo "==> Signing..."
if security find-identity -p codesigning 2>/dev/null | grep -q "${SIGN_ID}" \
   && codesign --force --sign "${SIGN_ID}" --timestamp=none "${APP}" >/dev/null 2>&1; then
  echo "    signed with '${SIGN_ID}' (Full Disk Access survives rebuilds)"
else
  echo "    falling back to ad-hoc signature (re-add Full Disk Access after each rebuild)"
  codesign --force --sign - --timestamp=none "${APP}" >/dev/null 2>&1 || true
fi

xattr -dr com.apple.quarantine "${APP}" 2>/dev/null || true

# The .build folder can be a few hundred MB; free it on a nearly full disk.
if [ "${FREE_KB}" -lt 2000000 ]; then
  echo "==> Low disk: removing build cache (.build)..."
  rm -rf .build
fi

TARGET="$(pwd)/${APP}"
if [ "${1:-}" = "--install" ]; then
  mkdir -p "${HOME}/Applications"
  rm -rf "${HOME}/Applications/${APP}"
  cp -R "${APP}" "${HOME}/Applications/${APP}"
  TARGET="${HOME}/Applications/${APP}"
fi

echo ""
echo "Built: ${TARGET}"
echo ""
echo "To see System Data, give SpaceLens Full Disk Access:"
echo "  System Settings > Privacy & Security > Full Disk Access > + > ${APP}"
echo "  then quit and reopen SpaceLens."

echo ""
echo "MCP server: \"${TARGET}/Contents/MacOS/${APP_NAME}\" --mcp"
echo "  (or open SpaceLens > Connect to AI > Add to Claude Desktop)"

if [ "${1:-}" = "--run" ] || [ "${1:-}" = "--install" ]; then
  open "${TARGET}"
fi
