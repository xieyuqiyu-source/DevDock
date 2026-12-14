#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
args=(-c release -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
output="$PWD/dist"
case "${1:-}" in
  --universal)
    output="$output/universal"
    ;;
  "") ;;
  *) echo "Usage: $0 [--universal]" >&2; exit 2 ;;
esac
if [[ "${1:-}" == --universal ]]; then
  # Build slices independently so Command Line Tools alone are sufficient.
  for arch in arm64 x86_64; do
    swift build "${args[@]}" --arch "$arch"
  done
  bin_dir=$(swift build "${args[@]}" --arch arm64 --show-bin-path)
  intel_dir=$(swift build "${args[@]}" --arch x86_64 --show-bin-path)
else
  swift build "${args[@]}"
  bin_dir=$(swift build "${args[@]}" --show-bin-path)
fi
APP="$output/DevDock.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
framework="$APP/Contents/Frameworks/Sparkle.framework"
rm -rf "$framework"
ditto "$bin_dir/Sparkle.framework" "$framework"
cp .build/artifacts/sparkle/Sparkle/LICENSE "$APP/Contents/Resources/Sparkle-LICENSE.txt"
ICONSET="$PWD/.build/DevDock.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" assets/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z "$((size * 2))" "$((size * 2))" assets/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
if [[ "${1:-}" == --universal ]]; then
  lipo -create "$bin_dir/DevDock" "$intel_dir/DevDock" -output "$APP/Contents/MacOS/DevDock.new"
else
  cp "$bin_dir/DevDock" "$APP/Contents/MacOS/DevDock.new"
fi
# 在签名前移除调试符号中记录的本机构建路径。
xcrun strip -S -x "$APP/Contents/MacOS/DevDock.new"
mv -f "$APP/Contents/MacOS/DevDock.new" "$APP/Contents/MacOS/DevDock"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>DevDock</string>
<key>CFBundleIdentifier</key><string>cn.xieyuqiyu.devdock</string>
<key>CFBundleName</key><string>DevDock</string>
<key>CFBundleDisplayName</key><string>DevDock</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.3.2</string>
<key>CFBundleVersion</key><string>10</string>
<key>SUFeedURL</key><string>https://github.com/xieyuqiyu-source/DevDock/releases/latest/download/appcast.xml</string>
<key>SUPublicEDKey</key><string>F8DS7sb7owx5SeGwQBLQucdXRUMFbo5laMvn2P5M6oA=</string>
<key>SUVerifyUpdateBeforeExtraction</key><true/>
<key>SURequireSignedFeed</key><true/>
<key>SURequireFeedBundleIdentifier</key><true/>
<key>SUAllowsPackageUpdates</key><false/>
<key>SUAllowsKeyRotationBeforeExtraction</key><false/>
<key>SUEnableAutomaticChecks</key><true/>
<key>SUScheduledCheckInterval</key><integer>86400</integer>
<key>SUAllowsAutomaticUpdates</key><false/>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><false/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
codesign --verify --deep --strict --all-architectures "$APP"
printf '已构建：%s\n' "$APP"
if [[ "${1:-}" == --universal ]]; then
  lipo "$APP/Contents/MacOS/DevDock" -verify_arch arm64
  lipo "$APP/Contents/MacOS/DevDock" -verify_arch x86_64
  ditto -c -k --norsrc --noextattr --keepParent "$APP" "$output/DevDock-macOS-universal.zip"
fi
