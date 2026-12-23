#!/usr/bin/env bash
# Build whisper.cpp with its CPU and Vulkan backends into ~/.local/lib/whisper.cpp.
# Needs git, cmake, a C++ compiler, glslc, and the Vulkan and SPIR-V headers.
# Extra arguments go to cmake. $SRC names an unpacked source to use instead of fetching one.
set -euo pipefail
VERSION=v1.9.6
PREFIX="${PREFIX:-$HOME/.local/lib/whisper.cpp}"
TMP="$(mktemp -d "${TMPDIR:-/var/tmp}/whisper-cpp.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
[ -n "${SRC:-}" ] || { SRC="$TMP/src"; git -c advice.detachedHead=false clone -q --depth 1 --branch "$VERSION" https://github.com/ggml-org/whisper.cpp "$SRC"; }
cmake -S "$SRC" -B "$TMP/build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON \
    -DGGML_NATIVE=OFF -DGGML_BACKEND_DL=ON -DGGML_CPU_ALL_VARIANTS=ON -DGGML_VULKAN=ON -DGGML_OPENMP=OFF \
    -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_EXAMPLES=OFF \
    -DCMAKE_INSTALL_PREFIX="$PREFIX" -DCMAKE_INSTALL_LIBDIR=. -DCMAKE_INSTALL_BINDIR=. "$@"
cmake --build "$TMP/build" -j "${JOBS:-$(nproc)}"
cmake --install "$TMP/build" --strip
echo "Installed whisper.cpp $VERSION to $PREFIX"
