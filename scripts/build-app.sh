#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="FlashNote"
CLI_NAME="FlashNoteCLI"
APP_BUNDLE="$ROOT_DIR/dist/${APP_NAME}.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
HELPERS_DIR="$CONTENTS/Helpers"
RESOURCES_DIR="$CONTENTS/Resources"
ICON_PATH="$ROOT_DIR/Resources/AppIcon.icns"
VERSION_FILE="$ROOT_DIR/VERSION"
INSTALL_PATH="/Applications/${APP_NAME}.app"
INSTALL_APP_EXEC="$INSTALL_PATH/Contents/MacOS/${APP_NAME}"
INSTALL_CLI_PATH="$INSTALL_PATH/Contents/Helpers/${CLI_NAME}"
CLI_LINK_DIR="$HOME/.local/bin"
CLI_LINK_PATH="$CLI_LINK_DIR/flashnote"
SHOULD_INSTALL=false

for arg in "$@"; do
  case "$arg" in
    --install)
      SHOULD_INSTALL=true
      ;;
    *)
      echo "Unknown option: $arg" >&2
      echo "Usage: $0 [--install]" >&2
      exit 1
      ;;
  esac
done

cd "$ROOT_DIR"

if [[ ! -f "$VERSION_FILE" ]]; then
  echo "Build failed: VERSION file not found at $VERSION_FILE" >&2
  exit 1
fi
APP_VERSION="$(tr -d '[:space:]' < "$VERSION_FILE")"
if [[ -z "$APP_VERSION" ]]; then
  echo "Build failed: VERSION file is empty" >&2
  exit 1
fi

if ! grep -Fq "static let current = \"$APP_VERSION\"" "$ROOT_DIR/Sources/FlashNoteCore/FlashNoteVersion.swift"; then
  echo "Build failed: FlashNoteVersion.swift does not match VERSION ($APP_VERSION)" >&2
  exit 1
fi

if [[ ! -f "$ICON_PATH" ]]; then
  echo "==> Generating AppIcon.icns..."
  swift "$ROOT_DIR/scripts/generate-icon.swift"
fi

echo "==> Building $APP_NAME and $CLI_NAME (release, v$APP_VERSION)..."
swift build -c release --product "$APP_NAME"
swift build -c release --product "$CLI_NAME"

BIN_DIR="$(swift build -c release --show-bin-path)"
APP_BIN_PATH="$BIN_DIR/$APP_NAME"
CLI_BIN_PATH="$BIN_DIR/$CLI_NAME"

if [[ ! -f "$APP_BIN_PATH" ]]; then
  echo "Build failed: GUI binary not found at $APP_BIN_PATH" >&2
  exit 1
fi
if [[ ! -f "$CLI_BIN_PATH" ]]; then
  echo "Build failed: CLI binary not found at $CLI_BIN_PATH" >&2
  exit 1
fi

APP_INODE="$(stat -f '%i' "$APP_BIN_PATH")"
CLI_INODE="$(stat -f '%i' "$CLI_BIN_PATH")"
if [[ "$APP_INODE" == "$CLI_INODE" ]]; then
  echo "Build failed: GUI and CLI binaries resolved to the same inode ($APP_INODE)" >&2
  exit 1
fi

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$HELPERS_DIR" "$RESOURCES_DIR" "$RESOURCES_DIR/zh-Hans.lproj"
cp "$APP_BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod 755 "$MACOS_DIR/$APP_NAME"
cp "$CLI_BIN_PATH" "$HELPERS_DIR/$CLI_NAME"
chmod 755 "$HELPERS_DIR/$CLI_NAME"
cp "$ICON_PATH" "$RESOURCES_DIR/AppIcon.icns"

cat > "$RESOURCES_DIR/zh-Hans.lproj/InfoPlist.strings" <<'EOF'
"CFBundleDisplayName" = "闪记";
"CFBundleName" = "闪记";
EOF

cat > "$CONTENTS/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>
  <string>闪记</string>
  <key>CFBundleDisplayName</key>
  <string>闪记</string>
  <key>CFBundleIdentifier</key>
  <string>com.aurora.flashnote</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>CFBundleShortVersionString</key>
  <string>${APP_VERSION}</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleExecutable</key>
  <string>FlashNote</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSMultipleInstancesProhibited</key>
  <true/>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

echo "==> Ad-hoc signing $APP_BUNDLE (inside-out)..."
codesign --force --sign - "$HELPERS_DIR/$CLI_NAME"
codesign --force --sign - "$APP_BUNDLE"
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

echo "==> Built & verified: $APP_BUNDLE (CLI: $HELPERS_DIR/$CLI_NAME)"

query_running_flashnote() {
  local rc=0
  RUNNING_PIDS="$(pgrep -u "$CURRENT_UID" -x "$APP_NAME" 2>/dev/null)" || rc=$?
  if [[ "$rc" -eq 0 ]]; then
    return 0
  elif [[ "$rc" -eq 1 ]]; then
    RUNNING_PIDS=""
    return 1
  else
    echo "Install aborted: failed to query running $APP_NAME processes (pgrep exit=$rc)." >&2
    exit 1
  fi
}

if [[ "$SHOULD_INSTALL" == true ]]; then
  CURRENT_UID="$(id -u)"
  RUNNING_PIDS=""
  echo "==> Checking running $APP_NAME processes for uid $CURRENT_UID..."
  if query_running_flashnote; then
    echo "==> Requesting graceful quit of running $APP_NAME instances..."
    osascript -e 'tell application id "com.aurora.flashnote" to quit' >/dev/null 2>&1 || true
    for _ in $(seq 1 40); do
      if ! query_running_flashnote; then
        break
      fi
      sleep 0.25
    done
    if query_running_flashnote; then
      echo "Install aborted: running $APP_NAME process(es) did not exit within 10s:" >&2
      ps -p "$(printf '%s\n' "$RUNNING_PIDS" | paste -sd, -)" -o pid=,ppid=,command= >&2 || true
      echo "Please quit all running FlashNote instances manually and retry." >&2
      exit 1
    fi
  fi

  # 安装 CLI 软链前先检查目标是否被其他工具占用
  if [[ -L "$CLI_LINK_PATH" ]]; then
    EXISTING_TARGET="$(readlink "$CLI_LINK_PATH")"
    if [[ "$EXISTING_TARGET" != *"FlashNote"* ]]; then
      echo "Install aborted: $CLI_LINK_PATH already points to another tool ($EXISTING_TARGET)." >&2
      exit 1
    fi
  elif [[ -e "$CLI_LINK_PATH" ]]; then
    echo "Install aborted: $CLI_LINK_PATH already exists and is not a FlashNote symlink." >&2
    exit 1
  fi

  echo "==> Installing to $INSTALL_PATH..."
  rm -rf "$INSTALL_PATH"
  ditto "$APP_BUNDLE" "$INSTALL_PATH"
  touch "$INSTALL_PATH"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$INSTALL_PATH" >/dev/null 2>&1 || true

  echo "==> Linking CLI to $CLI_LINK_PATH..."
  mkdir -p "$CLI_LINK_DIR"
  ln -sfn "$INSTALL_CLI_PATH" "$CLI_LINK_PATH"

  INSTALLED_PLIST_VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INSTALL_PATH/Contents/Info.plist")"
  INSTALLED_CLI_VER="$("$CLI_LINK_PATH" --version)"
  if [[ "$INSTALLED_PLIST_VER" != "$APP_VERSION" || "$INSTALLED_CLI_VER" != "flashnote $APP_VERSION" ]]; then
    echo "Install verification failed: plist=$INSTALLED_PLIST_VER, cli='$INSTALLED_CLI_VER', expected=$APP_VERSION" >&2
    exit 1
  fi

  echo "==> Installed: $INSTALL_PATH (v$INSTALLED_PLIST_VER)"
  echo "==> CLI ready: $CLI_LINK_PATH -> $INSTALL_CLI_PATH ($INSTALLED_CLI_VER)"
fi
