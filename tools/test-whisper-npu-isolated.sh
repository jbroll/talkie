#!/bin/bash
# Probe whisper-ov OpenVINO devices in child processes so a driver segfault
# cannot take down Talkie. CPU is the supported default; NPU construction has
# segfaulted inside the Intel NPU driver (L0::DiskCache::computeKey via
# zeGraphCreate2, 2026-11-28) and is probe-only until that is fixed.
#
# Usage: tools/test-whisper-npu-isolated.sh [model-dir]
# Exit:  0 = CPU works (NPU may fail cleanly), 1 = CPU probe failed or setup
#        error, 2 = an NPU device child died from a signal (driver crash).
set -u
ulimit -c 0 2>/dev/null || true

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TCLSH="${TCLSH:-/home/john/bin/tclsh}"
MODEL="${1:-$ROOT/models/whisper-ov/whisper-large-v3-turbo-int8-ov}"
export LD_LIBRARY_PATH="$HOME/pkg/linux-npu-driver/build/lib:${LD_LIBRARY_PATH:-}"

if [ ! -d "$MODEL" ]; then
    echo "missing model dir: $MODEL" >&2
    exit 1
fi
if [ ! -x "$TCLSH" ]; then
    echo "missing tclsh: $TCLSH" >&2
    exit 1
fi

echo "whisper-ov isolated device probe"
echo "model: $MODEL"

probe() {
    ROOT="$ROOT" MODEL="$MODEL" DEVICE="$1" "$TCLSH" <<'EOF'
lappend auto_path [file join $::env(ROOT) src genai lib]
package require genai
if {[catch {genai::create_whisper -path $::env(MODEL) -rate 16000 -device $::env(DEVICE)} h]} {
    puts "FAIL $::env(DEVICE): $h"
    exit 1
}
puts "OK $::env(DEVICE) $h"
$h close
EOF
}

probe CPU
cpu_rc=$?
echo "CPU: rc=$cpu_rc"

npu_rc=0
for dev in NPU "HETERO:NPU,CPU" GPU; do
    probe "$dev"
    rc=$?
    echo "$dev: rc=$rc"
    case "$dev" in
        *NPU*) [ "$rc" -gt "$npu_rc" ] && npu_rc=$rc ;;
    esac
done

if [ "$cpu_rc" -ne 0 ]; then
    echo "result: CPU probe failed"
    exit 1
fi
if [ "$npu_rc" -gt 128 ]; then
    echo "result: NPU child died from a signal (driver crash), CPU OK"
    exit 2
fi
echo "result: CPU OK"
exit 0
