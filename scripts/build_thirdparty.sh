#!/bin/bash
# Cross-compile LAME + libogg/libvorbis for iPhoneOS (arm64) and emit Vendor.xcconfig.
# Best effort: writes Vendor.xcconfig with whatever was built successfully.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 1
mkdir -p Vendor/lib Vendor/build
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
CC_BIN="$(xcrun --sdk iphoneos -f clang)"
CFLAGS="-arch arm64 -isysroot $SDK -miphoneos-version-min=15.0 -O2 -fembed-bitcode=off -DSTDC_HEADERS=1"
HOST=aarch64-apple-darwin
JOBS=$(sysctl -n hw.ncpu 2>/dev/null || echo 4)

echo "== SDK: $SDK"
echo "== CC: $CC_BIN"

# ---------- LAME ----------
if [ ! -f Vendor/lib/libmp3lame.a ]; then
  ( cd Vendor/build || exit 1
    if [ ! -d lame-3.100 ]; then
      curl -fsSL -o lame.tar.gz "https://downloads.sourceforge.net/project/lame/lame/3.100/lame-3.100.tar.gz" || exit 1
      tar xzf lame.tar.gz || exit 1
    fi
    cd lame-3.100 || exit 1
    ./configure --host=$HOST CC="$CC_BIN" CFLAGS="$CFLAGS" \
      --disable-shared --enable-static --disable-frontend --disable-gtktest --disable-rpath || exit 1
    make -j"$JOBS" || exit 1
    cp -f libmp3lame/.libs/libmp3lame.a "$ROOT/Vendor/lib/" || exit 1
  )
  echo "== LAME build: $([ -f Vendor/lib/libmp3lame.a ] && echo OK || echo FAIL)"
fi

# ---------- libogg + libvorbis ----------
if [ ! -f Vendor/lib/libvorbisenc.a ]; then
  (
    cd Vendor/build || exit 1
    PREFIX="$ROOT/Vendor/iphone"
    mkdir -p "$PREFIX"
    if [ ! -d libogg-1.3.5 ]; then
      curl -fsSL -o ogg.tar.gz "https://downloads.xiph.org/releases/ogg/libogg-1.3.5.tar.gz" || exit 1
      tar xzf ogg.tar.gz || exit 1
    fi
    ( cd libogg-1.3.5 && ./configure --host=$HOST CC="$CC_BIN" CFLAGS="$CFLAGS" \
        --disable-shared --enable-static --prefix="$PREFIX" || exit 1
      make -j"$JOBS" && make install ) || exit 1
    if [ ! -d libvorbis-1.3.7 ]; then
      curl -fsSL -o vorbis.tar.gz "https://downloads.xiph.org/releases/vorbis/libvorbis-1.3.7.tar.gz" || exit 1
      tar xzf vorbis.tar.gz || exit 1
    fi
    ( cd libvorbis-1.3.7 && ac_cv_func_oggpack_writealign=yes \
      ./configure --host=$HOST CC="$CC_BIN" CFLAGS="$CFLAGS -I$PREFIX/include" LDFLAGS="$CFLAGS -L$PREFIX/lib" \
        --disable-shared --enable-static --disable-examples --disable-docs --disable-oggtest --disable-vorbistest --with-ogg="$PREFIX" || exit 1
      make -C lib -j"$JOBS" libvorbis.la libvorbisenc.la libvorbisfile.la || exit 1
      mkdir -p "$PREFIX/lib" "$PREFIX/include/vorbis"
      cp -f lib/.libs/libvorbis.a lib/.libs/libvorbisenc.a lib/.libs/libvorbisfile.a "$PREFIX/lib/" || exit 1
      cp -f include/vorbis/codec.h include/vorbis/codec_internal.h include/vorbis/vorbisenc.h include/vorbis/vorbisfile.h "$PREFIX/include/vorbis/" 2>/dev/null || cp -f include/vorbis/*.h "$PREFIX/include/vorbis/" ) || exit 1
    for lib in libogg.a libvorbis.a libvorbisenc.a libvorbisfile.a; do
      cp -f "$PREFIX/lib/$lib" "$ROOT/Vendor/lib/" || exit 1
    done
  )
  echo "== Vorbis build: $([ -f Vendor/lib/libvorbisenc.a ] && echo OK || echo FAIL)"
fi

# ---------- Vendor.xcconfig ----------
XCC="$ROOT/MusicUnlock/Vendor.xcconfig"
FLAGS=""
for lib in libmp3lame.a libvorbisenc.a libvorbis.a libvorbisfile.a libogg.a; do
  if [ -f "Vendor/lib/$lib" ]; then
    FLAGS="$FLAGS -Wl,-force_load,\$(SRCROOT)/Vendor/lib/$lib"
  fi
done
if [ -n "$FLAGS" ]; then
  printf 'LIBRARY_SEARCH_PATHS = $(inherited) $(SRCROOT)/Vendor/lib\nOTHER_LDFLAGS = $(inherited)%s\n' "$FLAGS" > "$XCC"
  echo "== Vendor.xcconfig written with:$FLAGS"
else
  printf '// no third-party encoders\n' > "$XCC"
  echo "== Vendor.xcconfig written (empty)"
fi
ls -la Vendor/lib || true
