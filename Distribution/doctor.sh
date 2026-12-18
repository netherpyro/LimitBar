#!/bin/sh

set -u

package_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
failures=0
warnings=0

pass() {
  printf 'PASS  %s\n' "$1"
}

warn() {
  warnings=$((warnings + 1))
  printf 'WARN  %s\n' "$1"
}

fail() {
  failures=$((failures + 1))
  printf 'FAIL  %s\n' "$1"
}

if [ "$(uname -s)" = "Darwin" ]; then
  pass "macOS detected"
else
  fail "LimitBar.app requires macOS"
fi

if [ "$(uname -m)" = "arm64" ]; then
  pass "Apple Silicon detected"
else
  fail "This package requires Apple Silicon"
fi

macos_version=$(sw_vers -productVersion 2>/dev/null || printf 'unknown')
macos_major=${macos_version%%.*}
case "$macos_major" in
  ''|*[!0-9]*) warn "Could not determine macOS version" ;;
  *)
    if [ "$macos_major" -ge 14 ]; then
      pass "macOS $macos_version is supported"
    else
      fail "macOS 14 or newer is required; found $macos_version"
    fi
    ;;
esac

app_path=
for candidate in \
  "$package_dir/LimitBar.app" \
  "$HOME/Applications/LimitBar.app" \
  "/Applications/LimitBar.app"
do
  if [ -d "$candidate" ]; then
    app_path=$candidate
    break
  fi
done

if [ -n "$app_path" ]; then
  if codesign --verify --deep --strict "$app_path" >/dev/null 2>&1; then
    version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' \
      "$app_path/Contents/Info.plist" 2>/dev/null || printf 'unknown')
    pass "LimitBar.app signature is valid (build $version)"
  else
    fail "LimitBar.app signature is invalid"
  fi
  if xattr -p com.apple.quarantine "$app_path" >/dev/null 2>&1; then
    warn "LimitBar.app has a quarantine attribute; use Finder Open first"
  else
    pass "LimitBar.app has no quarantine attribute"
  fi
else
  fail "LimitBar.app was not found in the package or Applications folders"
fi

claude_path=$(command -v claude 2>/dev/null || true)
if [ -z "$claude_path" ]; then
  for candidate in "$HOME/.local/bin/claude" /opt/homebrew/bin/claude /usr/local/bin/claude
  do
    if [ -x "$candidate" ]; then
      claude_path=$candidate
      break
    fi
  done
fi
if [ -n "$claude_path" ]; then
  pass "Claude CLI found at $claude_path"
else
  warn "Claude CLI was not found"
fi

credential_count=0
for profile in main alt
do
  credential="$HOME/Library/Application Support/LimitBar/Credentials/claude-$profile-usage-oauth.json"
  if [ ! -e "$credential" ]; then
    continue
  fi
  credential_count=$((credential_count + 1))
  mode=$(stat -f '%Lp' "$credential" 2>/dev/null || printf 'unknown')
  owner=$(stat -f '%u' "$credential" 2>/dev/null || printf 'unknown')
  current_owner=$(id -u)
  if [ -L "$credential" ]; then
    fail "Claude $profile usage credentials are a symlink"
  elif [ "$mode" != "600" ] || [ "$owner" != "$current_owner" ]; then
    fail "Claude $profile usage credentials require current ownership and mode 600"
  elif python3 -c \
    'import json,sys; o=json.load(open(sys.argv[1]))["claudeAiOauth"]; assert o["accessToken"] and o["refreshToken"] and "user:profile" in o["scopes"]' \
    "$credential" >/dev/null 2>&1
  then
    pass "Claude $profile usage credentials are valid"
  else
    fail "Claude $profile usage credentials are malformed or lack user:profile"
  fi
done

if [ "$credential_count" -eq 0 ]; then
  warn "Claude usage credentials are not installed yet"
fi

codex_path=$(command -v codex 2>/dev/null || true)
if [ -z "$codex_path" ]; then
  for candidate in "$HOME/.local/bin/codex" /opt/homebrew/bin/codex /usr/local/bin/codex
  do
    if [ -x "$candidate" ]; then
      codex_path=$candidate
      break
    fi
  done
fi
if [ -n "$codex_path" ]; then
  pass "Codex CLI found at $codex_path"
else
  warn "Codex CLI was not found; Codex can be configured later"
fi

printf '\nResult: %s failure(s), %s warning(s)\n' "$failures" "$warnings"
[ "$failures" -eq 0 ]
