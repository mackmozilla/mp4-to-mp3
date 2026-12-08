#!/bin/bash
# Build a static universal ffmpeg (arm64 + x86_64) with libmp3lame.
# Deployment target is macOS 12. The Intel slice does not use AVX-512.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
WORK="${RUNNER_TEMP:-$ROOT/.build}/ffmpeg-work"
SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
CC="$(xcrun -f clang)"
NCPU="$(sysctl -n hw.ncpu)"

FFMPEG_VERSION="7.1.6"
LAME_VERSION="3.100"

export MACOSX_DEPLOYMENT_TARGET=12.0
export SDKROOT
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"

trap 'echo "ffmpeg build failed near line $LINENO"' ERR

HOST_ARCH="$(uname -m)"
echo "clang: $CC"
"$CC" --version
echo "SDK: $SDKROOT"
echo "Host architecture: $HOST_ARCH"

# True when this machine can run binaries of the given architecture.
can_execute() {
  local arch="$1"
  if [[ "$arch" == "$HOST_ARCH" ]]; then
    return 0
  fi
  if [[ "$arch" == "x86_64" && "$HOST_ARCH" == "arm64" ]] && arch -x86_64 /usr/bin/true >/dev/null 2>&1; then
    return 0
  fi
  return 1
}

if ! command -v nasm >/dev/null 2>&1; then
  brew install nasm
fi
if ! command -v pkg-config >/dev/null 2>&1; then
  brew install pkg-config
fi

mkdir -p "$WORK" "$ROOT/Vendor/licenses"

download() {
  local dest="$1"
  shift
  if [[ -s "$dest" ]]; then
    return 0
  fi
  local url
  for url in "$@"; do
    echo "Downloading $url"
    if curl -fL --retry 5 --retry-delay 2 -o "$dest.partial" "$url"; then
      mv "$dest.partial" "$dest"
      return 0
    fi
    rm -f "$dest.partial"
    echo "Could not download $url"
  done
  echo "No working download for $dest"
  exit 1
}

extract() {
  local archive="$1"
  local dest="$2"
  rm -rf "$dest"
  mkdir -p "$dest"
  case "$archive" in
    *.tar.xz) tar -xJf "$archive" -C "$dest" --strip-components=1 ;;
    *.tar.gz) tar -xzf "$archive" -C "$dest" --strip-components=1 ;;
    *) echo "Unknown archive $archive"; exit 1 ;;
  esac
}

download "$WORK/lame.tar.gz" \
  "https://downloads.sourceforge.net/project/lame/lame/${LAME_VERSION}/lame-${LAME_VERSION}.tar.gz" \
  "http://deb.debian.org/debian/pool/main/l/lame/lame_${LAME_VERSION}.orig.tar.gz"

download "$WORK/ffmpeg.tar.xz" \
  "https://ffmpeg.org/releases/ffmpeg-${FFMPEG_VERSION}.tar.xz"

compiler_flags() {
  local arch="$1"
  echo "-arch ${arch} -mmacosx-version-min=12.0 -isysroot ${SDKROOT} -O3 -Wno-implicit-function-declaration -Wno-error=implicit-function-declaration -Wno-int-conversion -Wno-error=int-conversion -Wno-deprecated-non-prototype"
}

linker_flags() {
  local arch="$1"
  echo "-arch ${arch} -mmacosx-version-min=12.0 -isysroot ${SDKROOT}"
}

build_lame() {
  local arch="$1"
  local prefix="$WORK/lame-prefix-${arch}"
  local cflags ldflags
  cflags="$(compiler_flags "$arch")"
  ldflags="$(linker_flags "$arch")"
  echo "===== LAME ${LAME_VERSION} (${arch}) ====="
  extract "$WORK/lame.tar.gz" "$WORK/lame"
  pushd "$WORK/lame" >/dev/null
  local cmd=(./configure --prefix="$prefix" --disable-shared --enable-static --disable-frontend)
  if can_execute "$arch"; then
    if [[ "$arch" == "x86_64" ]]; then
      # Keep configure from guessing arm64 when the tests themselves are x86_64.
      cmd+=(--host=x86_64-apple-darwin --build=x86_64-apple-darwin)
    fi
  elif [[ "$arch" == "arm64" ]]; then
    echo "Cross-compiling LAME for arm64"
    cmd+=(--host=aarch64-apple-darwin --build="${HOST_ARCH}-apple-darwin")
  else
    echo "Cross-compiling LAME for x86_64"
    cmd+=(--host=x86_64-apple-darwin --build="${HOST_ARCH}-apple-darwin")
  fi
  cmd+=(CC="$CC" CFLAGS="$cflags" LDFLAGS="$ldflags")
  "${cmd[@]}"
  make -j"$NCPU"
  make install
  popd >/dev/null
  test -f "$prefix/lib/libmp3lame.a"
  mkdir -p "$prefix/lib/pkgconfig"
  cat > "$prefix/lib/pkgconfig/libmp3lame.pc" << EOF
prefix=${prefix}
exec_prefix=\${prefix}
libdir=\${exec_prefix}/lib
includedir=\${prefix}/include

Name: libmp3lame
Description: LAME MP3 encoder
Version: ${LAME_VERSION}
Libs: -L\${libdir} -lmp3lame
Libs.private: -lm
Cflags: -I\${includedir}
EOF
  cp "$WORK/lame/COPYING" "$ROOT/Vendor/licenses/LAME-COPYING.txt"
}

build_ffmpeg() {
  local arch="$1"
  local prefix="$WORK/lame-prefix-${arch}"
  local cflags ldflags ffarch
  cflags="$(compiler_flags "$arch")"
  ldflags="$(linker_flags "$arch")"
  if [[ "$arch" == "arm64" ]]; then
    ffarch="arm64"
  else
    ffarch="x86_64"
  fi
  echo "===== ffmpeg ${FFMPEG_VERSION} (${arch}) ====="
  extract "$WORK/ffmpeg.tar.xz" "$WORK/ffmpeg"
  pushd "$WORK/ffmpeg" >/dev/null
  local help
  help="$(./configure --help 2>&1 || true)"
  # One array from the start so bash 3.2 never expands an empty array under set -u.
  local args=(
    ./configure
    --prefix="${WORK}/ffmpeg-prefix-${arch}"
    --cc="$CC"
    --arch="$ffarch"
    --target-os=darwin
    --disable-shared
    --enable-static
    --disable-debug
    --disable-doc
    --disable-ffplay
    --disable-ffprobe
    --disable-postproc
    --disable-network
    --disable-autodetect
    --disable-lzma
    --disable-bzlib
    --disable-iconv
    --disable-videotoolbox
    --disable-audiotoolbox
    --disable-avfoundation
    --disable-securetransport
    --disable-everything
    --enable-avdevice
    --enable-indev=lavfi
    --enable-libmp3lame
    --enable-protocol=file,pipe
    --enable-demuxer=mov,matroska,avi,aac,mp3,wav,aiff,flac,ogg,ac3,mpegts,lavfi
    --enable-muxer=mp3,mp4,ipod,wav,null
    --enable-decoder=aac,aac_latm,ac3,eac3,mp1,mp2,mp3,pcm_s16le,pcm_s16be,pcm_s24le,pcm_s24be,pcm_s32le,pcm_s32be,pcm_f32le,pcm_f32be,pcm_f64le,pcm_u8,alac,flac,vorbis,opus,wrapped_avframe,rawvideo
    --enable-encoder=libmp3lame,aac,mpeg4
    --enable-parser=aac,aac_latm,ac3,mpegaudio,flac,vorbis,opus,mpeg4video
    --enable-bsf=aac_adtstoasc
    --enable-filter=aresample,aformat,sine,testsrc,format,scale,anull
    --extra-cflags="${cflags} -I${prefix}/include"
    --extra-ldflags="${ldflags} -L${prefix}/lib"
    --pkg-config-flags=--static
  )
  if ! can_execute "$arch"; then
    echo "Cross-compiling ffmpeg for ${arch}"
    args+=(--enable-cross-compile)
  fi
  if [[ "$arch" == "x86_64" ]]; then
    if grep -q -- "--disable-avx512" <<< "$help"; then
      args+=(--disable-avx512)
    fi
    if grep -q -- "--disable-x86asm" <<< "$help"; then
      # Keep the Intel slice free of hand-written AVX-512 assembly.
      # AAC decode and MP3 encode are still fast enough for this app.
      args+=(--disable-x86asm)
    fi
  fi
  export PKG_CONFIG_PATH="${prefix}/lib/pkgconfig"
  export PKG_CONFIG_LIBDIR="${prefix}/lib/pkgconfig"
  if ! "${args[@]}"; then
    echo "----- config.log (tail) -----"
    tail -n 120 ffbuild/config.log || true
    exit 1
  fi
  if ! grep -q "CONFIG_LIBMP3LAME 1" config.h; then
    echo "libmp3lame was not enabled"
    tail -n 80 ffbuild/config.log || true
    exit 1
  fi
  make -j"$NCPU"
  cp ffmpeg "$WORK/slice-${arch}"
  chmod 755 "$WORK/slice-${arch}"
  file "$WORK/slice-${arch}"
  if ! file "$WORK/slice-${arch}" | grep -q "$ffarch"; then
    echo "Expected a ${ffarch} ffmpeg binary"
    exit 1
  fi
  popd >/dev/null
  cp "$WORK/ffmpeg/COPYING.LGPLv2.1" "$ROOT/Vendor/licenses/FFMPEG-LGPL-2.1.txt"
  cp "$WORK/ffmpeg/LICENSE.md" "$ROOT/Vendor/licenses/FFMPEG-LICENSE.md"
  rm -rf "$WORK/ffmpeg" "$WORK/lame"
}

build_lame arm64
build_ffmpeg arm64
build_lame x86_64
build_ffmpeg x86_64

mkdir -p "$ROOT/Vendor"
lipo -create "$WORK/slice-arm64" "$WORK/slice-x86_64" -output "$ROOT/Vendor/ffmpeg"
chmod 755 "$ROOT/Vendor/ffmpeg"
strip -x "$ROOT/Vendor/ffmpeg" || true
codesign --force --sign - "$ROOT/Vendor/ffmpeg"
lipo -info "$ROOT/Vendor/ffmpeg"
echo "Universal ffmpeg is ready at Vendor/ffmpeg"
