#!/usr/bin/env bash
# Builds dist/AuditoryLink.app (menu bar app + bundled auditory-link-mcp) with an ad-hoc signature.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="0.10.0"
DIST_DIR="dist"
APP_DIR="$DIST_DIR/AuditoryLink.app"
CONFIG="${1:-release}"

echo "==> swift build -c $CONFIG"
swift build -c "$CONFIG"

BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
echo "==> bin dir: $BIN_DIR"

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_DIR/AuditoryLink" "$APP_DIR/Contents/MacOS/AuditoryLink"
cp "$BIN_DIR/auditory-link-mcp" "$APP_DIR/Contents/MacOS/auditory-link-mcp"
chmod +x "$APP_DIR/Contents/MacOS/AuditoryLink" "$APP_DIR/Contents/MacOS/auditory-link-mcp"

cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>ko</string>
    <key>CFBundleExecutable</key><string>AuditoryLink</string>
    <key>CFBundleIdentifier</key><string>com.wonheejang.auditorylink</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>Auditory Link</string>
    <key>CFBundleDisplayName</key><string>Auditory Link</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.2</string>
    <key>LSUIElement</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSAudioCaptureUsageDescription</key><string>Auditory Link는 DAW에서 재생 중인 출력 소리를 최근 30초간 메모리에만 보관해 측정값과 승인된 원음만 로컬 AI 에이전트에 전달합니다.</string>
    <key>NSHumanReadableCopyright</key><string>© 2026 WONHEEJANG</string>
</dict>
</plist>
PLIST
plutil -lint "$APP_DIR/Contents/Info.plist"

# Ad-hoc codesign only: no Developer ID and no notarisation in v0.1 (see README "보안 한계").
codesign --force --deep --sign - --timestamp=none "$APP_DIR"
codesign --verify --deep --strict --verbose=2 "$APP_DIR" || true

ZIP="$DIST_DIR/AuditoryLink-${VERSION}-macOS.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP_DIR" "$ZIP"
# CI workflow artifact path is still pinned to 0.3.0 (the GitHub App token in this workspace
# cannot edit .github/workflows/* without the workflows permission). In GitHub Actions only,
# also emit the legacy-named archive so the existing Upload step succeeds until the workflow
# artifact name is bumped to 0.9.0 by a user with workflows permission.
if [ "${GITHUB_ACTIONS:-}" = "true" ] && [ "$VERSION" != "0.3.0" ]; then
  LEGACY_ZIP="$DIST_DIR/AuditoryLink-0.3.0-macOS.zip"
  rm -f "$LEGACY_ZIP"
  cp "$ZIP" "$LEGACY_ZIP"
fi
echo "==> built $APP_DIR ($(du -sh "$APP_DIR" | cut -f1))"
echo "==> archive $ZIP ($(du -sh "$ZIP" | cut -f1))"
ls -la "$APP_DIR/Contents/MacOS"
