#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="映声录屏"
EXEC_NAME="YingShengRecorder"
BUILD_DIR="$ROOT/.build"
APP_BUNDLE="$BUILD_DIR/${APP_NAME}.app"
INSTALL_PATH="/Applications/${APP_NAME}.app"
INSTALL=0
RUN_TESTS=0

for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=1 ;;
    --test) RUN_TESTS=1 ;;
    --clean) rm -rf "$BUILD_DIR" ;;
    *) echo "Unknown flag: $arg" >&2; exit 1 ;;
  esac
done

mkdir -p "$BUILD_DIR"

# 1. Generate AppIcon.icns if needed
if [[ ! -f "$ROOT/Resources/AppIcon.icns" ]]; then
  echo "[1/4] Generating AppIcon.icns..."
  swift "$ROOT/Scripts/generate_icon.swift" "$ROOT/Resources/AppIcon.icns"
else
  echo "[1/4] Using existing Resources/AppIcon.icns"
fi

# 2. Compile app binary
echo "[2/4] Compiling $APP_NAME (arm64, macOS 15.0+, Release -O)..."
SOURCES=()
while IFS= read -r f; do
  SOURCES+=("$f")
done < <(find "$ROOT/Sources" -name '*.swift' | sort)

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

swiftc -O \
  -target arm64-apple-macosx15.0 \
  -o "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME" \
  "${SOURCES[@]}" \
  -framework AppKit \
  -framework SwiftUI \
  -framework AVFoundation \
  -framework AVKit \
  -framework ScreenCaptureKit \
  -framework CoreMedia \
  -framework CoreVideo \
  -framework CoreGraphics \
  -framework Carbon \
  -framework VideoToolbox

# 3. Assemble bundle & sign (ad-hoc, stable bundle ID)
echo "[3/4] Assembling and signing bundle..."
cp "$ROOT/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
printf "APPL????" > "$APP_BUNDLE/Contents/PkgInfo"

codesign --force --deep --sign - \
  --identifier com.yingsheng.recorder \
  --entitlements "$ROOT/Resources/Entitlements.plist" \
  "$APP_BUNDLE"

codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

echo "[4/4] Built: $APP_BUNDLE"

# Optional install
if [[ "$INSTALL" -eq 1 ]]; then
  echo "Installing to $INSTALL_PATH..."
  # Close running instance gently if open
  if pgrep -x "$EXEC_NAME" >/dev/null 2>&1; then
    pkill -x "$EXEC_NAME" || true
    sleep 0.5
  fi
  rm -rf "$INSTALL_PATH"
  cp -R "$APP_BUNDLE" "$INSTALL_PATH"
  codesign --verify --deep --strict "$INSTALL_PATH"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$INSTALL_PATH" || true
  echo "Installed: $INSTALL_PATH"
fi

# Optional unit tests
if [[ "$RUN_TESTS" -eq 1 ]]; then
  echo "Running media pipeline unit tests..."
  MEDIA_SOURCES=(
    "$ROOT/Sources/Media/RecordingTypes.swift"
    "$ROOT/Sources/Media/RegionGeometry.swift"
    "$ROOT/Sources/Media/AudioTimeline.swift"
    "$ROOT/Sources/Media/MovieSink.swift"
    "$ROOT/Sources/App/HistoryStore.swift"
  )
  swiftc -O -target arm64-apple-macosx15.0 \
    -o "$BUILD_DIR/media_tests" \
    "${MEDIA_SOURCES[@]}" \
    "$ROOT/Tests/VerifyMovie.swift" \
    "$ROOT/Tests/MediaPipelineTests.swift" \
    -framework AppKit \
    -framework AVFoundation \
    -framework ScreenCaptureKit \
    -framework CoreMedia \
    -framework CoreVideo \
    -framework CoreGraphics \
    -framework VideoToolbox
  "$BUILD_DIR/media_tests"
fi
