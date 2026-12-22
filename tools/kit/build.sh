#!/bin/bash
# build.sh - build Talkie as one file, build/talkie-<version>-x86_64
set -euo pipefail
cd "$(dirname "$(realpath "$0")")/../.."

sources=build/sources
out=build/kit
kit=build/talkie-$(git describe --always --dirty)-x86_64
mkdir -p $sources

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
git ls-files -z src tools talkie.map | tar -c --null -T - -f $sources/talkie.tar

podman build -q -t talkie-kit-builder -f tools/kit/Containerfile tools/kit
podman run --rm --network=none \
    -v "$PWD/$sources:/sources:ro" -v "$PWD/tools/kit:/kit:ro" -v "$PWD/$out:/out" \
    talkie-kit-builder bash /kit/build-in-container.sh
mv $out/talkie "$kit"
ls -lh "$kit"
