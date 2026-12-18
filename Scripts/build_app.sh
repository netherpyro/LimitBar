#!/bin/zsh
set -euo pipefail

script_dir=${0:A:h}
project_dir=${script_dir:h}
output_dir=${LIMITBAR_OUTPUT_DIR:-$project_dir/outputs}
app_dir=$output_dir/LimitBar.app
contents_dir=$app_dir/Contents
macos_dir=$contents_dir/MacOS
resources_dir=$contents_dir/Resources
icon_work_dir=$(mktemp -d)
trap 'rm -rf "$icon_work_dir"' EXIT
iconset_dir=$icon_work_dir/AppIcon.iconset
installed_info=${LIMITBAR_INSTALLED_APP:-$HOME/Applications/LimitBar.app}/Contents/Info.plist

cd "$project_dir"
mkdir -p .build/module-cache .build/swiftpm-cache
CLANG_MODULE_CACHE_PATH=$PWD/.build/module-cache \
SWIFTPM_MODULECACHE_OVERRIDE=$PWD/.build/module-cache \
swift build \
    --build-system native \
    -c release \
    --disable-sandbox \
    --cache-path "$PWD/.build/swiftpm-cache"
bin_dir=$(
    swift build \
        --build-system native \
        -c release \
        --disable-sandbox \
        --cache-path "$PWD/.build/swiftpm-cache" \
        --show-bin-path
)

mkdir -p "$macos_dir" "$resources_dir"
cp "$bin_dir/LimitBar" "$macos_dir/LimitBar"
cp Resources/Info.plist "$contents_dir/Info.plist"
cp LICENSE "$resources_dir/LICENSE"
cp Resources/LimitBarChime.wav "$resources_dir/LimitBarChime.wav"

template_build=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$contents_dir/Info.plist")
if [[ -n ${LIMITBAR_BUILD_NUMBER:-} ]]; then
    build_number=$LIMITBAR_BUILD_NUMBER
elif [[ -f "$installed_info" ]]; then
    installed_build=$(
        /usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$installed_info" \
            2>/dev/null || print 0
    )
    if [[ "$installed_build" == <-> ]]; then
        build_number=$((installed_build + 1))
    else
        build_number=$template_build
    fi
else
    build_number=$template_build
fi
/usr/libexec/PlistBuddy \
    -c "Set :CFBundleVersion $build_number" \
    "$contents_dir/Info.plist"

mkdir -p "$iconset_dir"
swift Scripts/generate_icon.swift "$icon_work_dir/AppIcon-1024.png"
for specification in \
    "16 icon_16x16.png" \
    "32 icon_16x16@2x.png" \
    "32 icon_32x32.png" \
    "64 icon_32x32@2x.png" \
    "128 icon_128x128.png" \
    "256 icon_128x128@2x.png" \
    "256 icon_256x256.png" \
    "512 icon_256x256@2x.png" \
    "512 icon_512x512.png" \
    "1024 icon_512x512@2x.png"; do
    size=${specification%% *}
    filename=${specification#* }
    sips -z "$size" "$size" "$icon_work_dir/AppIcon-1024.png" \
        --out "$iconset_dir/$filename" >/dev/null
done
iconutil -c icns "$iconset_dir" -o "$resources_dir/AppIcon.icns"

# External drives can create AppleDouble sidecars that invalidate code signing.
dot_clean -m "$app_dir"

signing_identity=${LIMITBAR_SIGNING_IDENTITY:--}
if [[ "$signing_identity" != "-" ]] && \
    ! security find-identity -v -p codesigning | grep -F "$signing_identity" >/dev/null; then
    echo "Code-signing identity not found: $signing_identity" >&2
    echo "Set LIMITBAR_SIGNING_IDENTITY to a valid identity or '-' for ad-hoc signing." >&2
    exit 1
fi
codesign --force --deep --sign "$signing_identity" "$app_dir"
codesign --verify --deep --strict "$app_dir"
echo "$app_dir (build $build_number)"
