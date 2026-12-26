#!/bin/zsh
# Builds the iOS app and packages an .ipa.
#
#   ./Scripts/build_ios_ipa.sh                       # device build; unsigned ipa + blockers
#   IOS_SIGNING_IDENTITY="Apple Development: ..." \
#   IOS_PROVISIONING_PROFILE=/path/xxx.mobileprovision \
#     ./Scripts/build_ios_ipa.sh                    # signed, device-installable ipa
#
# Signing requires BOTH an installed signing identity and a provisioning profile whose
# bundle id / device list match the target. Without them the script deliberately produces
# an artifact named `-unsigned.ipa` and reports the blockers; it never claims the result is
# installable on a device.

set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-2.4.0}"
IOS_DIR="iOS"
PROJECT="$IOS_DIR/HiDinosaurIOS.xcodeproj"
IDENTITY="${IOS_SIGNING_IDENTITY:-}"
PROFILE="${IOS_PROVISIONING_PROFILE:-}"
DEVICE_APP="$IOS_DIR/build/Release-iphoneos/HiDinosaur.app"
DIST="dist"
mkdir -p "$DIST"

echo "==> 生成 Xcode 工程"
if command -v xcodegen >/dev/null 2>&1; then
  (cd "$IOS_DIR" && xcodegen generate)
else
  echo "xcodegen 未安装；使用已有工程：$PROJECT"
fi

echo "==> 构建 iOS Release (iphoneos, arm64)"
if [ -n "$IDENTITY" ] && [ -n "$PROFILE" ]; then
  xcodebuild -project "$PROJECT" -target HiDinosaurIOS -configuration Release \
    -sdk iphoneos build CODE_SIGNING_ALLOWED=YES \
    CODE_SIGN_IDENTITY="$IDENTITY" PROVISIONING_PROFILE_SPECIFIER="$(basename "$PROFILE")"
  cp "$PROFILE" "$DEVICE_APP/embedded.mobileprovision"
  codesign --force --sign "$IDENTITY" --timestamp=none "$DEVICE_APP"
  codesign --verify --deep --strict "$DEVICE_APP"
  echo "签名校验通过：$DEVICE_APP"
  IPA="$DIST/HiDinosaur-$VERSION-ios.ipa"
  SIGNED=1
else
  xcodebuild -project "$PROJECT" -target HiDinosaurIOS -configuration Release \
    -sdk iphoneos build CODE_SIGNING_ALLOWED=NO
  IPA="$DIST/HiDinosaur-$VERSION-ios-unsigned.ipa"
  SIGNED=0
fi

echo "==> 打包 ipa"
mkdir -p build
STAGE=$(mktemp -d build/ipa.XXXXXX)
mkdir -p "$STAGE/Payload"
cp -R "$DEVICE_APP" "$STAGE/Payload/"
(cd "$STAGE" && zip -q -r -y app.ipa Payload)
mv "$STAGE/app.ipa" "$IPA"
echo "产物：$IPA"
shasum -a 256 "$IPA"

if [ "$SIGNED" = "1" ]; then
  echo "==> 已签名。安装范围：描述文件内登记的设备，iOS 16.0+，iPhone / iPad (arm64)。"
else
  echo "==> 未签名产物（不可安装到真机）"
  echo "本次未提供签名身份和描述文件。可用 Xcode 选择设备与开发团队进行签名。"
fi
