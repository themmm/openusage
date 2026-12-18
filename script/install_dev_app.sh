#!/usr/bin/env bash
set -euo pipefail

# Builds the development app and installs it as ~/Applications/OpenUsage Dev.app, the copy that
# Launch at Login starts. Run it after updating this branch: it replaces the installed copy and
# relaunches it. The copy keeps the dev bundle id, so its accounts and settings carry over.
#
# Usage: script/install_dev_app.sh

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_APP="$ROOT_DIR/dist/OpenUsage.app"
TARGET_APP="$HOME/Applications/OpenUsage Dev.app"
TARGET_BINARY="$TARGET_APP/Contents/MacOS/OpenUsage"

"$ROOT_DIR/script/build_and_run.sh" build

# Quit only the installed copy, never another OpenUsage.
if pkill -f "^$TARGET_BINARY" >/dev/null 2>&1; then
  for _ in $(seq 1 50); do
    pgrep -f "^$TARGET_BINARY" >/dev/null || break
    sleep 0.1
  done
fi

mkdir -p "$HOME/Applications"
rm -rf "$TARGET_APP"
/usr/bin/ditto "$SOURCE_APP" "$TARGET_APP"
/usr/bin/open "$TARGET_APP"

sleep 1
if ! pgrep -f "^$TARGET_BINARY" >/dev/null; then
  echo "error: $TARGET_APP is not running; quit any other OpenUsage dev build and run this again" >&2
  exit 1
fi
echo "==> installed and launched $TARGET_APP"
