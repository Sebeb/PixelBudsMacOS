#!/usr/bin/env bash
# Builds each manufacturer extension package independently and assembles it into a
# background-only .app bundle under build/Extensions/. The host app is never rebuilt
# or linked against these packages.
#
#   Scripts/build-manufacturer-extensions.sh [--samsung] [--sony] [--resources-only] [--test] [--debug]
#
# With no provider flag both are built. --resources-only regenerates the checked-in
# Resources/*.json from each catalog and stops. --test runs each package's tests first.
# Signing is ad hoc: no Developer ID or notarization is available in this environment.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build/Extensions"
CONFIG=release
PROVIDERS=()
RESOURCES_ONLY=0
RUN_TESTS=0
for arg in "$@"; do
    case "$arg" in
        --samsung) PROVIDERS+=(samsung) ;;
        --sony) PROVIDERS+=(sony) ;;
        --resources-only) RESOURCES_ONLY=1 ;;
        --test) RUN_TESTS=1 ;;
        --debug) CONFIG=debug ;;
        *) echo "unknown option: $arg" >&2; exit 64 ;;
    esac
done
[[ ${#PROVIDERS[@]} -eq 0 ]] && PROVIDERS=(samsung sony)

# package-dir executable app-name extension-id
describe() {
    case "$1" in
        samsung) echo "Providers/Samsung GalaxyBudsExtension GalaxyBudsExtension com.kshmlg.extension.galaxy-buds" ;;
        sony) echo "Providers/Sony SonyHeadphonesExtension SonyHeadphonesExtension com.kshmlg.extension.sony-headphones" ;;
    esac
}

build_one() {
    local provider="$1"
    read -r PKG EXE APP_NAME EXT_ID <<<"$(describe "$provider")"
    local pkg="$ROOT/$PKG"
    echo "==> $provider ($PKG)"
    if [[ "$provider" == sony ]]; then
        "$pkg/Scripts/bootstrap-libmdr.sh"
    fi

    # Resources are generated from the Swift catalog with a native debug build so the
    # checked-in JSON is reviewable and tested for drift.
    swift build --package-path "$pkg" --product "$EXE"
    "$pkg/.build/debug/$EXE" --emit-resources "$pkg/Resources"
    [[ $RESOURCES_ONLY -eq 1 ]] && return

    if [[ $RUN_TESTS -eq 1 ]]; then
        swift test --package-path "$pkg"
    fi

    swift build --package-path "$pkg" -c "$CONFIG" --product "$EXE" --arch arm64 --arch x86_64
    local bin
    bin="$(swift build --package-path "$pkg" -c "$CONFIG" --arch arm64 --arch x86_64 --show-bin-path)/$EXE"

    local app="$OUT/$APP_NAME.app"
    rm -rf "$app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    cp "$bin" "$app/Contents/MacOS/$EXE"
    # Flat copy, never the SwiftPM resource bundle (it does not ad-hoc sign; see AGENTS.md).
    cp -R "$pkg/Resources/." "$app/Contents/Resources/"
    local version
    version="$(/usr/bin/plutil -extract version raw -o - "$pkg/Resources/support-matrix.json")"
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>$EXT_ID</string>
    <key>CFBundleExecutable</key><string>$EXE</string>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>$version</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSBackgroundOnly</key><true/>
</dict>
</plist>
PLIST
    /usr/bin/plutil -lint "$app/Contents/Info.plist" >/dev/null

    # Ad hoc, hardened runtime. Release trust (Developer ID, notarization) is a separate gate.
    codesign --force --options runtime --identifier "$EXT_ID" --sign - "$app/Contents/MacOS/$EXE"
    codesign --force --options runtime --identifier "$EXT_ID" --sign - "$app"
    codesign --verify --strict "$app"
    verify_bundle "$app" "$EXE" "$EXT_ID"
    # Proves the signed bundle executable itself launches and negotiates with the SDK.
    env "$(handshake_env "$provider")=$app/Contents/MacOS/$EXE" \
        swift test --package-path "$pkg" --filter testHelperHandshakesAndStopsOnEOF >/dev/null
    echo "    built $app ($(lipo -archs "$app/Contents/MacOS/$EXE"))"
}

handshake_env() {
    case "$1" in
        samsung) echo GALAXY_BUDS_HELPER ;;
        sony) echo SONY_HEADPHONES_HELPER ;;
    esac
}

# Mirrors the host installer's structural checks without depending on host code.
verify_bundle() {
    local app="$1" exe="$2" id="$3"
    local manifest="$app/Contents/Resources/extension-manifest.json"
    [[ "$(/usr/bin/plutil -extract id raw -o - "$manifest")" == "$id" ]] || { echo "manifest id mismatch" >&2; exit 1; }
    [[ "$(/usr/bin/plutil -extract executable raw -o - "$manifest")" == "$exe" ]] || { echo "manifest executable mismatch" >&2; exit 1; }
    [[ -x "$app/Contents/MacOS/$exe" ]] || { echo "missing executable" >&2; exit 1; }
    local missing=0
    while IFS= read -r path; do
        [[ -f "$app/Contents/Resources/$path" ]] || { echo "missing artwork $path" >&2; missing=1; }
    done < <(grep -o '"path" : "[^"]*"' "$manifest" | sed 's/.*: "//; s/"$//' | sort -u)
    [[ $missing -eq 0 ]] || exit 1
    if find "$app" -type l | grep -q .; then echo "symlinks are not allowed in extension bundles" >&2; exit 1; fi
}

mkdir -p "$OUT"
for provider in "${PROVIDERS[@]}"; do build_one "$provider"; done
