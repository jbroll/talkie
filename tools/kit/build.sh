#!/bin/bash
# build.sh - build Talkie as one file, build/talkie-<version>-x86_64
set -euo pipefail
cd "$(dirname "$(realpath "$0")")/../.."

sources=build/sources
out=build/kit
revision=$(git describe --always --dirty)
kit=build/talkie-$revision-x86_64
mkdir -p $sources/licenses

matches() { [ -f "$1" ] && echo "$2  $1" | sha256sum --check --status; }

while read -r name version from sha256; do
    file=$sources/$name
    if ! matches "$file" "$sha256"; then
        echo "Fetching $name $version"
        case $from in
            https:*) curl -fL --no-progress-meter -o "$file" "$from" ;;
            *) cp "$from" "$file" ;;
        esac
        matches "$file" "$sha256" || { echo "$name: $from does not have SHA-256 $sha256" >&2; exit 1; }
    fi
done < <(grep -v '^#' tools/kit/sources.txt)

rm -rf $out
mkdir -p $out
echo "$revision" >$sources/version
git ls-files -z src tools talkie.map LICENSE ':!src/pa/critcl' | tar -c --null -T - -f $sources/talkie.tar

podman build -q -t talkie-kit-builder -f tools/kit/Containerfile tools/kit

# whisper.cpp takes minutes, so its build is kept until something it is made from changes
inputs=$(cat tools/kit/{Containerfile,build-whisper-cpp.sh} tools/install-whisper-cpp-lib.sh \
    <(grep -E '^(whisper.cpp|shaderc|glslang|spirv-tools|spirv-headers|vulkan-headers) ' tools/kit/sources.txt) | sha256sum | cut -c1-16)
whisper=build/whisper.cpp-$inputs
if [ ! -d $whisper ]; then
    echo "Building whisper.cpp; the log is $whisper.new/build.log"
    rm -rf build/whisper.cpp-*
    mkdir $whisper.new
    podman run --rm --network=none -e JOBS=6 \
        -v "$PWD/$sources:/sources:ro" -v "$PWD/tools:/tools:ro" -v "$PWD/$whisper.new:/out" \
        talkie-kit-builder bash /tools/kit/build-whisper-cpp.sh >$whisper.new/build.log 2>&1 \
        || { tail -40 $whisper.new/build.log | cut -c1-300; exit 1; }
    grep -q 'GL_NV_cooperative_matrix2 supported by glslc' $whisper.new/build.log \
        || { echo "glslc does not support GL_NV_cooperative_matrix2" >&2; exit 1; }
    mv $whisper.new $whisper
fi

podman run --rm --network=none \
    -v "$PWD/$sources:/sources:ro" -v "$PWD/tools/kit:/kit:ro" -v "$PWD/$out:/out" \
    -v "$PWD/$whisper:/whisper.cpp:ro" \
    talkie-kit-builder bash /kit/build-in-container.sh
mv $out/talkie "$kit"
[ "$(stat -c %s "$kit")" -le 190000000 ] || { echo "$kit is over 190 MB" >&2; exit 1; }
ls -lh "$kit"
