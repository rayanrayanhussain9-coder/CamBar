#!/bin/bash
set -e
cd "$(dirname "$0")"

if pkill -x CamBar 2>/dev/null; then
    while pgrep -x CamBar >/dev/null; do sleep 0.1; done
fi

APP="${CAMBAR_OUT:-CamBar.app}"
mkdir -p "$(dirname "$APP")"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -swift-version 5 -target arm64-apple-macos14.0 \
    Models.swift \
    PhotoStore.swift \
    FaceTracker.swift \
    FilterEngine.swift \
    MetalPreviewView.swift \
    CameraPipeline.swift \
    CameraCanvasView.swift \
    PhotoCardWindow.swift \
    GalleryWindow.swift \
    AppDelegate.swift \
    main.swift \
    -o "$APP/Contents/MacOS/CamBar"

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>CamBar</string>
  <key>CFBundleIdentifier</key><string>com.rayan.cambar</string>
  <key>CFBundleName</key><string>CamBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>4</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSCameraUsageDescription</key><string>CamBar shows and captures a live enhanced camera preview.</string>
</dict>
</plist>
EOF

xattr -cr "$APP" 2>/dev/null || true
codesign --force --sign - "$APP"
open "$APP"
echo "Done. CamBar installed at $APP and running in the menu bar."
