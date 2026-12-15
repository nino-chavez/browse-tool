#!/bin/bash
# Install or update the Page Feedback Chrome extension on a Mac, with no git,
# Homebrew or admin password. Run it with one line in Terminal:
#
#   curl -fsSL https://raw.githubusercontent.com/nino-chavez/browse-tool/main/scripts/install-page-feedback.sh | bash
#
# What it does, all inside your own user folders:
#   1. Downloads Node.js (current LTS, checksum verified) into
#      ~/Library/Application Support/Page Feedback/node, unless a copy is already there.
#   2. Downloads browse-tool into ~/browse-tool (replacing an earlier copy made by this script).
#   3. Installs its dependencies, prepares the extension and registers its helper with Chrome.
#   4. Opens chrome://extensions and copies the extension folder's path, for the last
#      three clicks Chrome requires you to make yourself.
#
# Settings (environment variables, all optional):
#   PF_BRANCH       browse-tool branch to install (default: main)
#   PF_DIR          where browse-tool goes (default: ~/browse-tool)
#   PF_INBOX        where comments are saved (default: ~/Documents/Page Feedback)
#   PF_NO_OPEN=1    do not open Chrome or touch the clipboard (for testing)
set -euo pipefail

BRANCH="${PF_BRANCH:-main}"
DIR="${PF_DIR:-$HOME/browse-tool}"
INBOX="${PF_INBOX:-$HOME/Documents/Page Feedback}"
SUPPORT="$HOME/Library/Application Support/Page Feedback"
NODE_DIR="$SUPPORT/node"
NODE="$NODE_DIR/bin/node"
MARKER=".installed-by-page-feedback-installer"

say() { printf '\n==> %s\n' "$*"; }
fail() { printf '\nStopped: %s\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || fail "this installer is for macOS."
[ "$(id -u)" != "0" ] || fail "do not run this with sudo; run it as yourself."
case "$(uname -m)" in
  arm64) ARCH=arm64 ;;
  x86_64) ARCH=x64 ;;
  *) fail "unsupported processor: $(uname -m)." ;;
esac
[ -d "/Applications/Google Chrome.app" ] || [ -d "$HOME/Applications/Google Chrome.app" ] ||
  fail "Google Chrome is not installed. Install it from google.com/chrome, then run this again."

if [ -e "$DIR" ] && [ ! -f "$DIR/$MARKER" ]; then
  fail "$DIR already exists and was not made by this installer (it may be your own copy). Move it, or set PF_DIR to another folder, then run this again."
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# 1. Node.js, kept at a fixed path so the Chrome helper keeps working.
if [ -x "$NODE" ] && "$NODE" -e 'process.exit(Number(process.versions.node.split(".")[0]) >= 20 ? 0 : 1)' 2>/dev/null; then
  say "Using Node.js $("$NODE" -v) already in $NODE_DIR"
else
  say "Downloading Node.js"
  curl -fsSL https://nodejs.org/dist/index.tab -o "$TMP/index.tab"
  VERSION="$(awk -F'\t' 'NR>1 && $10!="-" {print $1; exit}' "$TMP/index.tab")"
  [ -n "$VERSION" ] || fail "could not find the current Node.js LTS version."
  FILE="node-$VERSION-darwin-$ARCH.tar.gz"
  curl -fsSL "https://nodejs.org/dist/$VERSION/$FILE" -o "$TMP/$FILE"
  curl -fsSL "https://nodejs.org/dist/$VERSION/SHASUMS256.txt" -o "$TMP/SHASUMS256.txt"
  EXPECTED="$(awk -v f="$FILE" '$2==f {print $1}' "$TMP/SHASUMS256.txt")"
  ACTUAL="$(shasum -a 256 "$TMP/$FILE" | awk '{print $1}')"
  [ -n "$EXPECTED" ] && [ "$EXPECTED" = "$ACTUAL" ] || fail "the Node.js download did not match its published checksum."
  mkdir -p "$TMP/node"
  tar -xzf "$TMP/$FILE" -C "$TMP/node" --strip-components 1
  mkdir -p "$SUPPORT"
  rm -rf "$NODE_DIR"
  mv "$TMP/node" "$NODE_DIR"
  say "Installed Node.js $VERSION in $NODE_DIR"
fi
export PATH="$NODE_DIR/bin:$PATH"

# 2. browse-tool itself.
say "Downloading browse-tool ($BRANCH)"
curl -fsSL "https://github.com/nino-chavez/browse-tool/archive/refs/heads/$BRANCH.zip" -o "$TMP/browse-tool.zip"
mkdir -p "$TMP/src"
ditto -x -k "$TMP/browse-tool.zip" "$TMP/src"
NEW="$(find "$TMP/src" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
[ -f "$NEW/package.json" ] || fail "the download did not contain browse-tool."
touch "$NEW/$MARKER"

# 3. Dependencies and the extension package, built before the old copy is replaced.
say "Installing dependencies"
(cd "$NEW" && npm ci --omit=optional --no-audit --no-fund --no-update-notifier --loglevel=error)

if [ -e "$DIR" ]; then
  mv "$DIR" "$TMP/previous"
fi
mkdir -p "$(dirname "$DIR")"
mv "$NEW" "$DIR"

say "Preparing the extension"
mkdir -p "$INBOX"
(cd "$DIR" && "$NODE" scripts/prepare-feedback.mjs --out .page-feedback --root "$INBOX" >/dev/null)

say "Registering the helper with Chrome"
if ! (cd "$DIR" && ./.page-feedback/install-native-host); then
  fail "an earlier Page Feedback helper is registered with different settings (often from a manual install). Send this message to whoever shared the installer."
fi

"$DIR/.page-feedback/feedback" list >/dev/null || fail "the installed helper did not start."

EXT="$DIR/.page-feedback/chrome-extension"
say "Done. Comments will be saved in: $INBOX"
cat <<EOF

Three steps left in Chrome (Chrome requires you to do these yourself):

  1. In the Chrome tab that opens (chrome://extensions), turn on "Developer mode" (top right).
  2. Click "Load unpacked". In the window that opens, press Cmd+Shift+G, then Cmd+V
     (the folder path is already copied), press Return, then click "Select".
  3. Click the puzzle-piece icon in Chrome's toolbar and pin "Page Feedback".

If you installed it before, skip 1-3: just click the reload arrow on Page Feedback
in chrome://extensions.

Extension folder: $EXT
To hand comments to Claude Code or Codex, give it this launcher: $DIR/.page-feedback/feedback
EOF

if [ "${PF_NO_OPEN:-}" != "1" ]; then
  printf '%s' "$EXT" | pbcopy
  open -a "Google Chrome" "chrome://extensions" || true
fi
