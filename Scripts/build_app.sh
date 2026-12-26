#!/bin/zsh
# Builds HiDinosaur.app (universal binary) and packages it into a .dmg.
#
#   ./Scripts/build_app.sh            # build + package
#   VERSION=2.4.0 ./Scripts/build_app.sh
#
# Signing: the build machine has no Developer ID identity, so the app is ad-hoc signed.
# Gatekeeper will therefore ask the user to confirm on first launch (see README).

set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-2.4.0}"
BUILD_DIR="build"
DIST_DIR="dist"
APP="$BUILD_DIR/HiDinosaur.app"
DMG="$DIST_DIR/HiDinosaur-$VERSION.dmg"

mkdir -p "$BUILD_DIR" "$DIST_DIR"
STAGE=$(mktemp -d "$BUILD_DIR/pack.XXXXXX")
if [[ -d "$APP" ]]; then mv "$APP" "$STAGE/previous.app"; fi

echo "==> 构建通用二进制 (arm64 + x86_64)"
swift build -c release --product HiDinosaurApp --arch arm64 --arch x86_64
PRODUCTS=".build/apple/Products/Release"

echo "==> 组装 .app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/ModelsHD" "$APP/Contents/Resources/Sounds"
cp "$PRODUCTS/HiDinosaurApp" "$APP/Contents/MacOS/HiDinosaur"
rsync -a Sources/HiDinosaurCore/Resources/ModelsHD/ "$APP/Contents/Resources/ModelsHD/"
cp Sources/HiDinosaurCore/Resources/Sounds/*.wav "$APP/Contents/Resources/Sounds/"
cp Sources/HiDinosaurCore/Resources/Sounds/*.m4a "$APP/Contents/Resources/Sounds/"

echo "==> 生成图标"
swift Scripts/icon.swift
ICONSET="$BUILD_DIR/icon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 64 128 256 512; do
  sips -z $size $size "$BUILD_DIR/icon.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) "$BUILD_DIR/icon.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

echo "==> 写入 Info.plist"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
  <key>CFBundleExecutable</key><string>HiDinosaur</string>
  <key>CFBundleIdentifier</key><string>com.hidinosaur.island.mac</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>HiDinosaur</string>
  <key>CFBundleDisplayName</key><string>HiDinosaur</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.entertainment</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSMicrophoneUsageDescription</key><string>进入互动时使用麦克风听取「拍照」「跳舞」等指令，可在舞台关闭。应用不保存录音。</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>识别你的普通话指令来控制恐龙。优先在设备上处理，设备不支持时可能将语音发送给 Apple 识别。</string>
  <key>NSCameraUsageDescription</key><string>HiDinosaur 需要使用摄像头来识别你的面部表情、头部姿态和手部动作，并把它们实时映射到恐龙身上。画面只在本机处理，不会上传或保存。</string>
  <key>NSCameraUseContinuityCameraDeviceType</key><true/>
  <key>NSHumanReadableCopyright</key><string>HiDinosaur · Blender Edition</string>
</dict>
</plist>
PLIST

echo "==> 签名（ad-hoc）"
codesign --force --sign - --timestamp=none "$APP" >/dev/null 2>&1 || codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP" && echo "签名校验通过"

echo "==> 生成 dmg"
DMG_STAGE="$STAGE/dmg"
mkdir -p "$DMG_STAGE"
cp -R "$APP" "$DMG_STAGE/"
ln -s /Applications "$DMG_STAGE/Applications"
cat > "$DMG_STAGE/安装说明.txt" <<'TXT'
HiDinosaur 安装说明
===================

1. 把 HiDinosaur.app 拖到「Applications」文件夹。
2. 本地构建采用临时签名，未经 Apple 公证。首次启动时，macOS 可能提示无法验证开发者。
3. 选择恐龙后，点「演示模式」即可体验，点「三人同台」可以加入两位伙伴。
4. 点「开始互动」会请求摄像头授权。可以在「系统设置 › 隐私与安全性 › 摄像头」中更改。
5. 点「玩法」可以直接下雨、下雪、放烟花或召唤伙伴，也可以弹跳、跳舞，设置四季自动切换、互动音效和音乐。
6. 拖动恐龙可旋转，滚轮或捏合可缩放。点场景名切换背景，点「拍照」可在倒计时后保存舞台合影。
7. 点左下角照片或「玩法」旁的相册图标打开预览，左右方向键切换照片，按 Esc 关闭。

系统要求为 macOS 13.0 或更高版本，支持 Apple 芯片与 Intel。
TXT

hdiutil create -volname "HiDinosaur" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG" >/dev/null

echo "==> 完成"
ls -lh "$DMG"
echo "app: $APP"
shasum -a 256 "$DMG"
