#!/bin/bash
# build-whisper-cpp.sh - build whisper.cpp, and first the shader compiler and headers AlmaLinux 8 lacks.
# Runs in the container. /sources holds the verified sources, /tools this repository's; the result goes to /out.
set -eo pipefail
source /opt/rh/gcc-toolset-14/enable
set -u

for name in whisper.cpp vulkan-headers shaderc shaderc/third_party/{glslang,spirv-tools,spirv-headers}; do
    mkdir -p /build/$name
    tar -xf /sources/${name##*/} -C /build/$name --strip-components=1
done
cd /build
cmake -S shaderc -B glslc -DCMAKE_BUILD_TYPE=Release -DSHADERC_SKIP_TESTS=ON -DSHADERC_SKIP_EXAMPLES=ON \
    -DSHADERC_SKIP_COPYRIGHT_CHECK=ON
cmake --build glslc -j $JOBS --target glslc_exe
for name in vulkan-headers shaderc/third_party/spirv-headers; do
    cmake -S $name -B headers/$name -DCMAKE_INSTALL_PREFIX=/build/prefix
    cmake --install headers/$name
done
PREFIX=/out SRC=/build/whisper.cpp /tools/install-whisper-cpp-lib.sh -DCMAKE_PREFIX_PATH=/build/prefix \
    -DVulkan_INCLUDE_DIR=/build/prefix/include -DVulkan_GLSLC_EXECUTABLE=/build/glslc/glslc/glslc
