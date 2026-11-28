#!/usr/bin/env bash
# Download the Whisper CPU-benchmark models into models/sherpa-onnx/.
set -euo pipefail
DEST="$(cd "$(dirname "$0")/.." && pwd)/models/sherpa-onnx"
BASE="https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models"
mkdir -p "$DEST"
cd "$DEST"
for model in sherpa-onnx-whisper-small.en sherpa-onnx-whisper-turbo sherpa-onnx-whisper-distil-large-v3; do
    echo "Downloading $model ..."
    curl -sSL "$BASE/$model.tar.bz2" -o tmp.tar.bz2
    tar -xjf tmp.tar.bz2
    rm -f tmp.tar.bz2
done
echo "Installed Whisper models in $DEST"
