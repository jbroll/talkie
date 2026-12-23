#!/bin/bash
# check-paths.sh DIR - print each library in DIR whose run path is not relative to $ORIGIN,
# and each file that names a folder under /home, and exit 1. A tool that fails stops the check.
set -euo pipefail
dir=${1:?usage: check-paths.sh DIR}

# readelf exits 0 even when it cannot read some libraries
failed=
bad=$(find "$dir" -type f \( -name '*.so*' -o -name 'tclsh*' \) -exec readelf -d {} + 2>&1 | awk '
    /^readelf: / { print }
    /^File: / { file = substr($0, 7) }
    /\((RPATH|RUNPATH)\)/ && !/\[\$ORIGIN[^:]*\]$/ { print file ": " $NF }') || failed=1
if [ -n "$bad$failed" ]; then
    printf 'These run paths are not relative to $ORIGIN, or could not be read:\n%s\n' "$bad"
    exit 1
fi

# The makers of OpenVINO and sherpa-onnx left the names of their source files in the libraries.
# grep exits 1 only when it read every file and found nothing.
status=0
named=$(grep -rl --exclude-dir={openvino,sherpa-onnx} /home/ "$dir") || status=$?
[ $status = 1 ] || { printf 'These files name a folder under /home, or could not be read:\n%s\n' "$named"; exit 1; }
