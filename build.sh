#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="AuraPlay"
BUILD_CONFIG="release"
INSTALL_TO_APPLICATIONS=false

for arg in "$@"; do
  case "${arg}" in
    --debug)
      BUILD_CONFIG="debug"
      ;;
    --install)
      INSTALL_TO_APPLICATIONS=true
      ;;
    *)
      echo "未知の引数: ${arg} (利用可能: --debug, --install)" >&2
      exit 1
      ;;
  esac
done

ICONSET_DIR="${SCRIPT_DIR}/build/AppIcon.iconset"
ICON_PNG_1024="${SCRIPT_DIR}/build/AppIcon_1024.png"
ICNS_PATH="${SCRIPT_DIR}/build/Resources/AppIcon.icns"
APP_PATH="${SCRIPT_DIR}/build/${APP_NAME}.app"

mkdir -p "${ICONSET_DIR}" "${SCRIPT_DIR}/build/Resources"

echo "[1/4] アプリアイコン (1024x1024 -> .icns) を生成中..."
swift "${SCRIPT_DIR}/scripts/generate_icon.swift" "${ICON_PNG_1024}"

sips -z 16 16     "${ICON_PNG_1024}" --out "${ICONSET_DIR}/icon_16x16.png"      >/dev/null
sips -z 32 32     "${ICON_PNG_1024}" --out "${ICONSET_DIR}/icon_16x16@2x.png"   >/dev/null
sips -z 32 32     "${ICON_PNG_1024}" --out "${ICONSET_DIR}/icon_32x32.png"      >/dev/null
sips -z 64 64     "${ICON_PNG_1024}" --out "${ICONSET_DIR}/icon_32x32@2x.png"   >/dev/null
sips -z 128 128   "${ICON_PNG_1024}" --out "${ICONSET_DIR}/icon_128x128.png"    >/dev/null
sips -z 256 256   "${ICON_PNG_1024}" --out "${ICONSET_DIR}/icon_128x128@2x.png" >/dev/null
sips -z 256 256   "${ICON_PNG_1024}" --out "${ICONSET_DIR}/icon_256x256.png"    >/dev/null
sips -z 512 512   "${ICON_PNG_1024}" --out "${ICONSET_DIR}/icon_256x256@2x.png" >/dev/null
sips -z 512 512   "${ICON_PNG_1024}" --out "${ICONSET_DIR}/icon_512x512.png"    >/dev/null
cp "${ICON_PNG_1024}" "${ICONSET_DIR}/icon_512x512@2x.png"

iconutil -c icns "${ICONSET_DIR}" -o "${ICNS_PATH}"

echo "[2/4] Swift (${BUILD_CONFIG}) ビルド＆ .app バンドル構築..."
(
  cd "${SCRIPT_DIR}"
  swift build -c "${BUILD_CONFIG}"
)
BIN_PATH="$(cd "${SCRIPT_DIR}" && swift build -c "${BUILD_CONFIG}" --show-bin-path)"
EXECUTABLE_SRC="${BIN_PATH}/${APP_NAME}"

if [[ ! -f "${EXECUTABLE_SRC}" ]]; then
  echo "エラー: 実行ファイルが見つかりません: ${EXECUTABLE_SRC}" >&2
  exit 1
fi

rm -rf "${APP_PATH}"
mkdir -p "${APP_PATH}/Contents/MacOS" "${APP_PATH}/Contents/Resources"
cp "${EXECUTABLE_SRC}" "${APP_PATH}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_PATH}/Contents/MacOS/${APP_NAME}"
cp "${SCRIPT_DIR}/Info.plist" "${APP_PATH}/Contents/Info.plist"
printf 'APPL????' > "${APP_PATH}/Contents/PkgInfo"
cp "${ICNS_PATH}" "${APP_PATH}/Contents/Resources/AppIcon.icns"

echo "[3/4] Ad-hoc 署名と検証..."
codesign --force --deep --sign - "${APP_PATH}"
codesign --verify --deep --strict "${APP_PATH}"
echo "完了: ${APP_PATH}"

if [[ "${INSTALL_TO_APPLICATIONS}" == true ]]; then
  DEST_APP="/Applications/${APP_NAME}.app"
  echo "[4/4] ${DEST_APP} へインストール中..."
  pkill -x "${APP_NAME}" || true
  rm -rf "${DEST_APP}"
  ditto "${APP_PATH}" "${DEST_APP}"
  xattr -dr com.apple.quarantine "${DEST_APP}" 2>/dev/null || true
  codesign --verify --deep --strict "${DEST_APP}"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "${DEST_APP}" >/dev/null 2>&1 || true
  echo "インストール完了: ${DEST_APP}"
fi
