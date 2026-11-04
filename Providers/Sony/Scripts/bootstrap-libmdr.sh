#!/usr/bin/env bash
# Fetches libmdr (MIT) and fmt (MIT) at pinned revisions and builds them as universal
# static libraries for macOS 14 into Providers/Sony/.vendor/stage. Nothing fetched or
# built here is committed. Only libmdr's platform-agnostic core is built: its Bluetooth
# backends, client and code generator stay off because the host owns Bluetooth.
set -euo pipefail

SHC_URL=https://github.com/mos9527/SonyHeadphonesClient
SHC_REV=fd8e79087a10b568f98d620a73daae1316161618
FMT_URL=https://github.com/fmtlib/fmt
FMT_TAG=12.1.0
ABI=9

PKG="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR="$PKG/.vendor"
SRC="$VENDOR/src"
STAGE="$VENDOR/stage"
PIN="shc=$SHC_REV fmt=$FMT_TAG abi=$ABI"

if [[ -f "$STAGE/PIN" && "$(cat "$STAGE/PIN")" == "$PIN" && -f "$STAGE/lib/libmdr.a" ]]; then
    exit 0
fi

fetch() { # url rev dir
    if [[ ! -d "$3/.git" ]]; then
        rm -rf "$3"; mkdir -p "$3"
        git -C "$3" init -q
        git -C "$3" remote add origin "$1"
    fi
    if [[ "$(git -C "$3" rev-parse -q --verify HEAD 2>/dev/null || true)" != "$(git -C "$3" rev-parse -q --verify "$2^{commit}" 2>/dev/null || echo none)" ]]; then
        git -C "$3" fetch -q --depth 1 origin "$2"
        git -C "$3" checkout -q --detach FETCH_HEAD
    fi
}

command -v cmake >/dev/null || { echo "cmake 3.31+ is required (brew install cmake ninja)" >&2; exit 1; }
command -v ninja >/dev/null || { echo "ninja is required (brew install ninja)" >&2; exit 1; }

fetch "$SHC_URL" "$SHC_REV" "$SRC/SonyHeadphonesClient"
fetch "$FMT_URL" "refs/tags/$FMT_TAG" "$SRC/fmt"
[[ "$(git -C "$SRC/SonyHeadphonesClient" rev-parse HEAD)" == "$SHC_REV" ]] || { echo "libmdr pin mismatch" >&2; exit 1; }
grep -q "#define MDR_ABI_VERSION ${ABI}u" "$SRC/SonyHeadphonesClient/libmdr/include/mdr-c/Base.h" \
    || { echo "libmdr C ABI is not version $ABI" >&2; exit 1; }

# FETCHCONTENT_SOURCE_DIR_FMT keeps the build offline once sources are present.
# LTO stays off: the archive must contain machine code the Swift linker can use.
cmake -S "$SRC/SonyHeadphonesClient" -B "$VENDOR/build" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES="arm64;x86_64" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
    -DFETCHCONTENT_SOURCE_DIR_FMT="$SRC/fmt" \
    -DFETCHCONTENT_FULLY_DISCONNECTED=ON \
    -DMDR_BUILD_BT=OFF -DMDR_BUILD_CLIENT=OFF -DMDR_BUILD_TESTING=OFF \
    -DMDR_BUILD_SHARED=OFF -DMDR_BUILD_CODEGEN=OFF -DMDR_BUILD_WITH_IPO=OFF >/dev/null
cmake --build "$VENDOR/build" --target mdr >/dev/null

rm -rf "$STAGE"
mkdir -p "$STAGE/include" "$STAGE/lib" "$STAGE/licenses"
cp -R "$SRC/SonyHeadphonesClient/libmdr/include/mdr-c" "$STAGE/include/mdr-c"
cp "$VENDOR/build/libmdr/src/libmdr.a" "$STAGE/lib/libmdr.a"
cp "$(find "$VENDOR/build/_deps" -name libfmt.a | head -1)" "$STAGE/lib/libfmt.a"
cp "$SRC/SonyHeadphonesClient/LICENSE" "$STAGE/licenses/SonyHeadphonesClient-LICENSE.txt"
cp "$SRC/fmt/LICENSE" "$STAGE/licenses/fmt-LICENSE.txt"
for lib in "$STAGE"/lib/*.a; do
    archs="$(lipo -archs "$lib")"
    [[ "$archs" == *arm64* && "$archs" == *x86_64* ]] || { echo "$lib is not universal ($archs)" >&2; exit 1; }
done
# The committed notices must be the pinned sources' own, byte for byte.
for notice in SonyHeadphonesClient-LICENSE.txt fmt-LICENSE.txt; do
    cmp -s "$STAGE/licenses/$notice" "$PKG/Resources/Licenses/$notice" \
        || { echo "Resources/Licenses/$notice differs from the pinned source" >&2; exit 1; }
done
echo "$PIN" > "$STAGE/PIN"
echo "libmdr $SHC_REV staged in $STAGE"
