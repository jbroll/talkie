# Whisper CPU benchmark, 2026-11-28

Fixed-config CPU benchmark of the three whisper models installed for the
NPU/CPU comparison work, plus three baseline models. All numbers are CPU
only: the prebuilt sherpa-onnx library has no Intel-NPU ASR path, so this
run measures the CPU baseline the NPU work must beat.

## Fixed configuration

These values are the app defaults in `src/config.tcl` and were used
unchanged:

| Setting | Value |
|---|---|
| `sherpa_num_threads` | 4 |
| `silence_seconds` | 0.3 |
| `partial_stable_seconds` | 0.6 |
| `lookback_seconds` | 0.5 |
| `vad_engine` | `threshold` |

Model loading happens at startup and is excluded from decode timing,
matching the app's `vosk_ms` measurement around `stt::final` in
`src/engine.tcl`.

Machine: Intel Core Ultra 7 155H, 22 logical CPUs, Linux. The app's
`src/talkie.sh` pins to cores 0-11 with `taskset` when it detects a hybrid
CPU; the headless runs below used 4 sherpa threads without the pin. Treat
absolute numbers as indicative for this laptop, not as a cross-machine
score.

## Model directory names

The turbo model directory is **`sherpa-onnx-whisper-turbo`**, not
`sherpa-onnx-whisper-large-v3-turbo`. The upstream asset is
`sherpa-onnx-whisper-turbo.tar.bz2` (the large-v3-turbo model; there is no
`sherpa-onnx-whisper-large-v3-turbo.tar.bz2` on the release page), so the
extracted directory in `models/sherpa-onnx/` is
`sherpa-onnx-whisper-turbo` and its files are prefixed `turbo-`. Any script
or doc that looks for a `*large-v3-turbo*` directory will not find this
install.

All six directories are detected by `sherpa::detect_kind` and load through
`sherpa::load_auto`, which is the same entry point `stt::create` uses.
The whisper loader prefers `*encoder*int8*.onnx` and
`*decoder*int8*.onnx`, so `small.en` and `tiny.en`, which ship both fp32
and int8 files, run int8 in Talkie.

Provenance: the three whisper dirs were installed by Task 1. The three
baseline dirs were copied from the main checkout for this measurement
(`models/` is gitignored, so nothing here is committed):

```bash
cp -a /home/john/src/talkie/models/sherpa-onnx/sherpa-onnx-moonshine-tiny-en-int8 \
      /home/john/src/talkie/models/sherpa-onnx/sherpa-onnx-whisper-tiny.en \
      /home/john/src/talkie/models/sherpa-onnx/sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8 \
      models/sherpa-onnx/
```

`ls -d models/sherpa-onnx/*/` now shows:

```
models/sherpa-onnx/sherpa-onnx-moonshine-tiny-en-int8/
models/sherpa-onnx/sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8/
models/sherpa-onnx/sherpa-onnx-whisper-distil-large-v3/
models/sherpa-onnx/sherpa-onnx-whisper-small.en/
models/sherpa-onnx/sherpa-onnx-whisper-tiny.en/
models/sherpa-onnx/sherpa-onnx-whisper-turbo/
```

| Directory | Size (`du -sh`) | Files used (size) | int8? |
|---|---|---|---|
| `sherpa-onnx-whisper-small.en` | 1.3G | `small.en-encoder.int8.onnx` (107 MiB), `small.en-decoder.int8.onnx` (250 MiB), `small.en-tokens.txt` | yes (fp32 copies present, ignored) |
| `sherpa-onnx-whisper-turbo` | 990M | `turbo-encoder.int8.onnx` (643 MiB), `turbo-decoder.int8.onnx` (344 MiB), `turbo-tokens.txt` | yes |
| `sherpa-onnx-whisper-distil-large-v3` | 940M | `distil-large-v3-encoder.int8.onnx` (637 MiB), `distil-large-v3-decoder.int8.onnx` (300 MiB), `distil-large-v3-tokens.txt` | yes |
| `sherpa-onnx-whisper-tiny.en` | 245M | `tiny.en-encoder.int8.onnx` (12 MiB), `tiny.en-decoder.int8.onnx` (86 MiB), `tiny.en-tokens.txt` | yes (fp32 copies present, ignored) |
| `sherpa-onnx-moonshine-tiny-en-int8` | 120M | `preprocess.onnx` (6.5 MiB, fp32), `encode.int8.onnx` (17 MiB), `uncached_decode.int8.onnx` (51 MiB), `cached_decode.int8.onnx` (43 MiB), `tokens.txt` | encoders/decoders int8; preprocessor fp32 only |
| `sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8` | 631M | `encoder.int8.onnx` (622 MiB), `decoder.int8.onnx` (6.9 MiB), `joiner.int8.onnx` (1.7 MiB), `tokens.txt` | yes |

Loader contract confirmed headless for all six: `sherpa::load_auto` created
a recognizer of the expected kind, and `process` / `final-result` returned
the expected dict shapes.

## Headless direct decode (measured proxy)

The plan's Step 2 asks for Settings/mic runs capturing `SEGMENT-END` and
`vosk_ms`. A mic/GUI run is not possible in this headless environment, so
the measured rows below use the closest honest proxy: they time
`sherpa::final-result` directly, which is exactly what `vosk_ms` wraps
(`src/engine.tcl`: `$start_us = [clock microseconds]; set final [stt::final $stt_handle]; set vosk_ms = ...`).
The excluded parts are mic capture, VAD, partials, and the output/GEC
pipeline; none of those are inside `vosk_ms`. The mic pass section below
gives the copy-paste procedure for the app-level numbers.

Same audio for every model: the first 7.0 s of `test_audio/voice-sample.wav`,
converted to 16 kHz mono s16:

```bash
ffmpeg -y -i test_audio/voice-sample.wav -t 7 -ar 16000 -ac 1 -sample_fmt s16 /tmp/opencode/bench-7s.wav
```

Each model was loaded once with `sherpa::load_auto` (4 threads), then
decoded three times. Timed section: `sherpa::final-result`.

| Model | onnx files (int8?) | trial decode ms (3x) | median | RTF (=median/7000) | notes |
|---|---|---|---|---|---|
| `sherpa-onnx-moonshine-tiny-en-int8` (baseline) | preprocess fp32; encode/decoders int8 | 164, 145, 142 | 145 | 0.021 | fastest |
| `sherpa-onnx-whisper-tiny.en` (baseline) | encoder+decoder, int8 | 331, 329, 337 | 331 | 0.047 | stable |
| `sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8` (baseline) | encoder+decoder+joiner, int8 | 477, 432, 378 | 432 | 0.062 | matches `MODELS.md` ~0.6 s figure |
| `sherpa-onnx-whisper-small.en` | encoder+decoder, int8 | 1474, 1431, 1397 | 1431 | 0.204 | stable |
| `sherpa-onnx-whisper-distil-large-v3` | encoder+decoder, int8 | 2026, 2034, 2060 | 2034 | 0.291 | very stable ~2.0 s |
| `sherpa-onnx-whisper-turbo` | encoder+decoder, int8 | 3734, 2318, 2325 | 2325 | 0.332 | first trial 3734 ms is lazy-init/alloc overhead; later trials ~2.3 s |

Full transcripts from the same 7 s clip (verbatim output, not truncated
for display):

| Model | Transcript |
|---|---|
| `sherpa-onnx-moonshine-tiny-en-int8` | Hi there, this is a sample voice recording created for speech synthesis testing. The Quit Brown Fox, J.R. |
| `sherpa-onnx-whisper-tiny.en` | Hi there. This is a sample voice recording created for speech synthesis testing. The Quit Brown Fox, jump. |
| `sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8` | Hi there, this is a sample voice recording created for speech synthesis testing. The quick brown fox jumps. |
| `sherpa-onnx-whisper-small.en` | Hi there! This is a sample voice recording created for speech synthesis testing. The quit Brown Fox jump... |
| `sherpa-onnx-whisper-distil-large-v3` | Hi there, this is a sample voice recording created for speech synthesis testing. The Quit Brown Fox Jump |
| `sherpa-onnx-whisper-turbo` | Hi there, this is a sample voice recording created for speech synthesis testing. The quit brown fox jump |

All six agree on the opening sentence and differ in the second sentence,
mainly in casing and in how the truncated tail is rendered where the clip
ends mid-phrase: most stop at "jump", parakeet completes
"jumps", and moonshine emits "J.R.". The differences are in how each model
handles the truncated tail, not evidence of a wrong tokens file.

The harness used for the measured rows:

```tcl
package require sherpa
source src/sherpa/sherpa_procs.tcl
set f [open /tmp/opencode/bench-7s.wav rb]
fconfigure $f -translation binary
set pcm [read $f]
close $f
foreach dir [lsort [glob -directory models/sherpa-onnx *]] {
    set h [sherpa::load_auto -path $dir -rate 16000 -num-threads 4]
    for {set i 1} {$i <= 3} {incr i} {
        $h process $pcm
        set t [clock microseconds]
        set res [$h final-result]
        puts [format "%s trial %d: %.0f ms %s" [file tail $dir] $i \
            [expr {([clock microseconds]-$t)/1000.0}] [dict get $res text]]
    }
    $h close
}
```

Run it with the binding built and the libs on the loader path:

```bash
make -C src/sherpa
LD_LIBRARY_PATH=$HOME/.local/lib TCLLIBPATH=src/sherpa/lib tclsh bench.tcl
```

## GUI/mic pass procedure (human, TO-MEASURE)

This is the plan's Step 2 app-level run. Run it on the laptop with a mic.
It needs a display and a real input device; it cannot be done headless.

Prerequisites:

```bash
cd /home/john/.local/share/opencode/worktree/e06c96/whisper-bench
make -C src/sherpa            # on-demand critcl binding used by engine.tcl
```

The six model dirs listed above must exist under `models/sherpa-onnx/`
(copy the baselines from the main checkout if this is a fresh worktree).

### 1. Pin the fixed config

The config path rule mirrors `config_file` in `src/config.tcl`: use
`$XDG_CONFIG_HOME/talkie.conf` only when `XDG_CONFIG_HOME` is set and
non-empty, otherwise `$HOME/.talkie.conf`. With `XDG_CONFIG_HOME` unset,
the common mistake `"${XDG_CONFIG_HOME:-$HOME}/talkie.conf"` resolves to
`$HOME/talkie.conf`, which the app never reads, so every run would silently
use the previous model.

This writes the five fixed values, backs up the original file, and leaves
every other key alone:

```bash
CONF="${XDG_CONFIG_HOME:+$XDG_CONFIG_HOME/talkie.conf}"
[ -n "$CONF" ] || CONF="$HOME/.talkie.conf"
echo "config: $CONF"
if [ -f "$CONF" ] && [ ! -f "$CONF.bak" ]; then cp "$CONF" "$CONF.bak"; fi
test -f "$CONF" || echo '{}' > "$CONF"
jq '. + {speech_engine:"sherpa-onnx", sherpa_num_threads:4,
         silence_seconds:0.3, partial_stable_seconds:0.6,
         lookback_seconds:0.5, vad_engine:"threshold"}' "$CONF" > "$CONF.tmp" \
  && mv "$CONF.tmp" "$CONF"
jq '{speech_engine,sherpa_num_threads,silence_seconds,partial_stable_seconds,lookback_seconds,vad_engine}' "$CONF"
```

The backup is restored at the end of the run (step 3), so the real user
config is not left mutated.

Expected output of the last command:

```json
{"speech_engine":"sherpa-onnx","sherpa_num_threads":4,"silence_seconds":0.3,"partial_stable_seconds":0.6,"lookback_seconds":0.5,"vad_engine":"threshold"}
```

### 2. Capture `vosk_ms` on stderr

`vosk_ms` normally only reaches the final-text pane as `[V:<ms>]`. This
wrapper prints it to stderr without editing the repo. Save it as
`/tmp/opencode/talkie-bench-wrap.tcl`:

```tcl
proc ::bench_hook {} {
    if {[info commands ::audio::display_final] eq ""} {
        after 100 ::bench_hook
        return
    }
    rename ::audio::display_final ::audio::display_final.bench
    proc ::audio::display_final {text conf vosk_ms} {
        puts stderr "VOSK-MS: [format %.0f $vosk_ms] TEXT: $text"
        ::audio::display_final.bench $text $conf $vosk_ms
    }
}
after 100 ::bench_hook
source /home/john/.local/share/opencode/worktree/e06c96/whisper-bench/src/talkie.tcl
```

`info script` inside the sourced `talkie.tcl` still resolves to
`src/talkie.tcl`, so `script_dir` and all relative paths stay correct.
The hook re-arms every 100 ms until `::audio::display_final` exists, so it
does not depend on when the app first enters its event loop. This
mechanism was tested with a stand-in proc: the wrapper printed
`VOSK-MS: 123 TEXT: hello` and then called the original.

### 3. Run each model three times

Quit any running Talkie instance first; the app exits immediately if the
single-instance socket is already taken. Then do one model at a time: read
the same ~7 s English clip three times with a clear pause between takes,
then quit Talkie (Ctrl-Q or the window close button) so the log is
complete.

```bash
CONF="${XDG_CONFIG_HOME:+$XDG_CONFIG_HOME/talkie.conf}"
[ -n "$CONF" ] || CONF="$HOME/.talkie.conf"

# Mirror src/talkie.sh lines 6-10 so the app gets the same environment:
# user binaries on PATH, OpenVINO/NPU/sherpa libs, and the BLAS thread cap.
export PATH="$HOME/bin:$HOME/.local/bin:$PATH"
export LD_LIBRARY_PATH="$HOME/pkg/openvino-src/bin/intel64/Release:$HOME/pkg/linux-npu-driver/build/lib:$HOME/.local/lib:$LD_LIBRARY_PATH"
export OPENBLAS_NUM_THREADS=4

for MODEL in sherpa-onnx-whisper-small.en sherpa-onnx-whisper-turbo \
             sherpa-onnx-whisper-distil-large-v3 sherpa-onnx-whisper-tiny.en \
             sherpa-onnx-moonshine-tiny-en-int8 \
             sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8; do
    jq --arg m "$MODEL" '.sherpa_modelfile=$m' "$CONF" > "$CONF.tmp" \
      && mv "$CONF.tmp" "$CONF"
    echo "=== $MODEL: speak the clip 3x, then quit Talkie"
    taskset -c 0-11 tclsh /tmp/opencode/talkie-bench-wrap.tcl \
        2>"/tmp/talkie-bench-$MODEL.log"
    grep -c 'SEGMENT-END: calling final-result' "/tmp/talkie-bench-$MODEL.log"
    grep 'VOSK-MS:' "/tmp/talkie-bench-$MODEL.log"
done

# Restore the user's config (or remove the generated one if none existed).
if [ -f "$CONF.bak" ]; then mv "$CONF.bak" "$CONF"; else rm -f "$CONF"; fi
```

Notes:

- `taskset -c 0-11` matches what `src/talkie.sh` does on this hybrid CPU.
  Drop it if your P-core set differs.
- The wrapper is started with `tclsh` because `src/talkie.sh` execs
  `./talkie.tcl` directly and cannot inject it. The exports above are the
  same lines `talkie.sh` sets: PATH, LD_LIBRARY_PATH (OpenVINO, NPU driver,
  sherpa), and `OPENBLAS_NUM_THREADS=4`.
- The script restores `$CONF` from `$CONF.bak` after the loop. If you
  interrupt mid-run, run that restore line by hand.
- The loop is interactive: it waits for you to speak and quit before
  moving to the next model. Do not background it.
- If the app cannot find the sherpa binding, check that
  `src/sherpa/lib/sherpa/` exists; `engine.tcl` adds it to `auto_path` on
  demand.
- `grep -c 'SEGMENT-END'` should equal the number of finalized segments.
  `VOSK-MS:` lines are the authoritative decode times; a segment whose
  text was empty or confidence-filtered may print `SEGMENT-END` without a
  `VOSK-MS:` line.

### 4. Fill this table

Use the three `VOSK-MS:` values per model. `median` is the middle value;
`RTF = median / 7000`.

| Model | onnx files (int8?) | trial decode ms (3x) | median | RTF (=median/7000) | notes (dropped next segment? wrong tokens file?) |
|---|---|---|---|---|---|
| `sherpa-onnx-whisper-small.en` | encoder+decoder, int8 | TO-MEASURE | TO-MEASURE | TO-MEASURE | |
| `sherpa-onnx-whisper-turbo` | encoder+decoder, int8 | TO-MEASURE | TO-MEASURE | TO-MEASURE | |
| `sherpa-onnx-whisper-distil-large-v3` | encoder+decoder, int8 | TO-MEASURE | TO-MEASURE | TO-MEASURE | |
| `sherpa-onnx-whisper-tiny.en` (baseline) | encoder+decoder, int8 | TO-MEASURE | TO-MEASURE | TO-MEASURE | |
| `sherpa-onnx-moonshine-tiny-en-int8` (baseline) | preprocess fp32; encode/decoders int8 | TO-MEASURE | TO-MEASURE | TO-MEASURE | |
| `sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8` (baseline) | encoder+decoder+joiner, int8 | TO-MEASURE | TO-MEASURE | TO-MEASURE | |

Watch for the failure modes called out in the plan: a dropped next segment
(endpointing misfire) and a wrong tokens file (garbage or repeated tokens).
Compare the `TEXT:` values in the log with the headless transcripts above;
they should describe the same clip.

## Verification

- `cd src/tests && tclsh all_tests.tcl` result at bench time:
  `Total 12 Passed 9 Skipped 3 Failed 0`. The 3 skips are the
  `sherpaReady`-gated `stt_contract` cases. Four audio test files exit
  early with `can't find package jbr::unix` in this environment; that is a
  pre-existing local package gap (the app adds
  `$HOME/lib/tcl8/site-tcl` to `::tcl::tm::path`, the test files do not),
  not a test failure (`Failed 0`).
- `grep -c 'whisper' docs/whisper-bench-2026-11-28.md` returns 35, so
  all three whisper rows plus context are present.

## NPU follow-up

Decision from the headless table: `small.en` (1.43 s median on the 7 s clip) is listed in `MODELS.md` as a high-accuracy opt-in, while `distil-large-v3` (2.03 s) and `turbo` (2.33 s) exceed the 1500 ms budget and stay out of the recommended table.
Next step is an NPU path, not more CPU tuning: compare OpenVINO GenAI's speech-recognition pipeline against sherpa-onnx's ORT OpenVINO-EP, because the prebuilt sherpa-onnx library has no Intel-NPU ASR path.
Gate that work on a mic-pass confirmation of these headless medians (the `VOSK-MS:` procedure above) and on reaching the 600 ms adopt threshold for a 7 s clip.

Outcome: the NPU path is implemented. See
[`docs/npu-matrix-2026-11-28.md`](npu-matrix-2026-11-28.md) for the 7-model NPU
matrix, the `.en` kwargs fix, and the GPU verdict (stay on NPU).
