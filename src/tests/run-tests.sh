#!/bin/bash
# run-tests.sh - Full Talkie test suite with virtual display + NPU libs.
# Headless environments lack $DISPLAY (Tk UI tests skip) and LD paths
# (NPU tests skip). This wrapper provides both, then runs all_tests.tcl.
# Usage: ./run-tests.sh [--no-npu]
cd "$(dirname "$0")"

# Pick a free X display
DISPLAY_NUM=99
while [ -e /tmp/.X${DISPLAY_NUM}-lock ]; do DISPLAY_NUM=$((DISPLAY_NUM+1)); done
export DISPLAY=:${DISPLAY_NUM}

Xvfb :${DISPLAY_NUM} -screen 0 1024x768x24 >/tmp/talkie-xvfb-${DISPLAY_NUM}.log 2>&1 &
XVFB_PID=$!
trap 'kill $XVFB_PID 2>/dev/null' EXIT INT TERM
sleep 1

# NPU/OpenVINO libs (mirrors src/talkie.sh); --no-npu skips them
if [ "$1" != "--no-npu" ]; then
    export LD_LIBRARY_PATH="$HOME/pkg/openvino-src/bin/intel64/Release:$HOME/pkg/linux-npu-driver/build/lib:$HOME/.local/lib:${LD_LIBRARY_PATH:-}"
fi

/home/john/bin/tclsh all_tests.tcl
RC=$?
exit $RC
