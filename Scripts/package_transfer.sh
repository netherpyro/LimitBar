#!/bin/sh

set -eu

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
app_dir="$project_dir/outputs/LimitBar.app"

if [ ! -d "$app_dir" ]; then
  printf 'Missing %s; run ./Scripts/build_app.sh first.\n' "$app_dir" >&2
  exit 1
fi

codesign --verify --deep --strict "$app_dir"
build=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' \
  "$app_dir/Contents/Info.plist")
package_name="LimitBar-$build-macOS-arm64"
stage_root=$(mktemp -d "${TMPDIR:-/tmp}/limitbar-transfer.XXXXXX")
trap 'rm -rf "$stage_root"' EXIT HUP INT TERM
package_dir="$stage_root/$package_name"
mkdir -p "$package_dir"

ditto "$app_dir" "$package_dir/LimitBar.app"
cp "$project_dir/Distribution/README.md" "$package_dir/README.md"
cp "$project_dir/Distribution/doctor.sh" "$package_dir/doctor.sh"
cp "$project_dir/Scripts/install_claude_usage_credentials.py" \
  "$package_dir/install_claude_usage_credentials.py"
chmod 755 \
  "$package_dir/doctor.sh" \
  "$package_dir/install_claude_usage_credentials.py"

(
  cd "$package_dir"
  shasum -a 256 \
    LimitBar.app/Contents/Info.plist \
    LimitBar.app/Contents/MacOS/LimitBar \
    README.md \
    doctor.sh \
    install_claude_usage_credentials.py \
    > SHA256SUMS
)

output_dir="$project_dir/outputs"
archive="$output_dir/$package_name.zip"
rm -f "$archive" "$archive.sha256"
ditto -c -k --sequesterRsrc --keepParent "$package_dir" "$archive"
(
  cd "$output_dir"
  shasum -a 256 "$(basename "$archive")" > "$(basename "$archive").sha256"
)

printf '%s\n%s\n' "$archive" "$archive.sha256"
