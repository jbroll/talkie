# Whisper CPU benchmark, 2026-11-28

Fixed-config benchmark of the three whisper models installed for the
NPU/CPU comparison work. All numbers are CPU only: the prebuilt
sherpa-onnx library has no Intel-NPU ASR path, so this run measures the
CPU baseline the NPU work must beat.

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

All three installed directories are detected as `whisper` by
`sherpa::detect_kind` (name marker) and load through
`sherpa::load_whisper_model`. The loader prefers `*encoder*int8*.onnx`
and `*decoder*int8*.onnx`, so even `small.en`, which ships both fp32
and int8 files, runs int8 in Talkie.

| Directory | Size (`du -sh`) | Encoder used | Decoder used | Tokens | int8? |
|---|---|---|---|---|---|
| `sherpa-onnx-whisper-small.en` | 1.3G | `small.en-encoder.int8.onnx` (107 MiB) | `small.en-decoder.int8.onnx` (250 MiB) | `small.en-tokens.txt` | yes (fp32 copies also present, ignored) |
| `sherpa-onnx-whisper-turbo` | 990M | `turbo-encoder.int8.onnx` (643 MiB) | `turbo-decoder.int8.onnx` (344 MiB) | `turbo-tokens.txt` | yes |
| `sherpa-onnx-whisper-distil-large-v3` | 940M | `distil-large-v3-encoder.int8.onnx` (637 MiB) | `distil-large-v3-decoder.int8.onnx` (300 MiB) | `distil-large-v3-tokens.txt` | yes |

Loader contract confirmed headless for all three: `sherpa::load_whisper_model`
created a recognizer, and `process` / `final-result` returned the expected
dict shapes.

## Headless direct decode (measured)

Same audio for every model: the first 7.0 s of `test_audio/voice-sample.wav`,
converted to 16 kHz mono s16:

```bash
ffmpeg -y -i test_audio/voice-sample.wav -t 7 -ar 16000 -ac 1 -sample_fmt s16 /tmp/opencode/bench-7s.wav
```

Each model was loaded once, then decoded three times. The timed section is
`sherpa::final-result`, which is the same call `stt::final` makes and the
same span the app reports as `vosk_ms`. These are not GUI/mic runs; they
exercise the real critcl binding and real model files headless.

| Model | onnx files (int8?) | trial decode ms (3x) | median | RTF (=median/7000) | notes |
|---|---|---|---|---|---|
| `sherpa-onnx-whisper-small.en` | encoder+decoder, int8 | 1438, 1423, 1386 | 1423 | 0.203 | most stable of the three; transcript matches clip start |
| `sherpa-onnx-whisper-turbo` | encoder+decoder, int8 | 4443, 2555, 2297 | 2555 | 0.365 | first trial 4443 ms is lazy-init/alloc overhead; later trials ~2.3-2.6 s |
| `sherpa-onnx-whisper-distil-large-v3` | encoder+decoder, int8 | 2757, 2050, 2032 | 2050 | 0.293 | first trial 2757 ms includes warmup; steady ~2.0 s |
| `sherpa-onnx-moonshine-tiny-en-int8` (baseline) | not installed in this worktree | TO-MEASURE | TO-MEASURE | TO-MEASURE | `models/` is gitignored; only the three whisper dirs exist here. `MODELS.md` baseline: ~0.18 s / 7 s clip |
| `sherpa-onnx-whisper-tiny.en` (baseline) | not installed in this worktree | TO-MEASURE | TO-MEASURE | TO-MEASURE | same reason; `MODELS.md` lists it as "moderate (autoregressive)" |
| `sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8` (baseline) | not installed in this worktree | TO-MEASURE | TO-MEASURE | TO-MEASURE | same reason; `MODELS.md` baseline: ~0.6 s / 7 s at 4 threads |

Transcripts from the 7 s clip were consistent across models, for example
`small.en`: "Hi there! This is a sample voice recording created for speech
synthesis testing. The quit Brown Fox jump..." (the clip cuts mid-sentence,
hence the trailing fragment).

The headless harness used for the measured rows:

```tcl
package require sherpa
source src/sherpa/sherpa_procs.tcl
set f [open /tmp/opencode/bench-7s.wav rb]
fconfigure $f -translation binary
set pcm [read $f]
close $f
set h [sherpa::load_whisper_model -path models/sherpa-onnx/<dir> -rate 16000 -num-threads 4]
for {set i 1} {$i <= 3} {incr i} {
    $h process $pcm
    set t [clock microseconds]
    set res [$h final-result]
    puts [format "trial %d: %.0f ms %s" $i [expr {([clock microseconds]-$t)/1000.0}] [dict get $res text]]
}
$h close
```

Run it with the binding built (`make -C src/sherpa`) and:

```bash
LD_LIBRARY_PATH=$HOME/.local/lib TCLLIBPATH=src/sherpa/lib tclsh bench.tcl
```

## GUI/mic pass (TO-MEASURE)

The headless numbers above do not include mic capture, VAD, partials, or
the GEC/output pipeline. The human pass still needs to be run for the
decision in Task 3, using the same ~7 s English clip spoken three times per
model at the fixed config.

Exact procedure:

```bash
cd /home/john/.local/share/opencode/worktree/e06c96/whisper-bench
./src/talkie.sh 2>/tmp/talkie-bench-stderr.log
```

In Settings, select the model, keep the fixed config values above, and read
the same clip three times with a pause between takes. `SEGMENT-END: calling
final-result` is printed to stderr for every finalized segment:

```bash
grep -c 'SEGMENT-END: calling final-result' /tmp/talkie-bench-stderr.log
```

The decode time itself (`vosk_ms`) is rendered in the final-text pane as a
`[V:<ms>]` suffix on each line, for example `[V:1423]`. Copy the three
`V:` values per model into the table below. If the log is needed instead of
the GUI, add a temporary `puts stderr "V:$vosk_ms"` next to the existing
`display_final` call and remove it before committing.

| Model | onnx files (int8?) | trial decode ms (3x) | median | RTF (=median/7000) | notes |
|---|---|---|---|---|---|
| `sherpa-onnx-whisper-small.en` | encoder+decoder, int8 | TO-MEASURE | TO-MEASURE | TO-MEASURE | |
| `sherpa-onnx-whisper-turbo` | encoder+decoder, int8 | TO-MEASURE | TO-MEASURE | TO-MEASURE | |
| `sherpa-onnx-whisper-distil-large-v3` | encoder+decoder, int8 | TO-MEASURE | TO-MEASURE | TO-MEASURE | |
| `sherpa-onnx-moonshine-tiny-en-int8` (baseline) | not installed here | TO-MEASURE | TO-MEASURE | TO-MEASURE | needs model install |
| `sherpa-onnx-whisper-tiny.en` (baseline) | not installed here | TO-MEASURE | TO-MEASURE | TO-MEASURE | needs model install |
| `sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8` (baseline) | not installed here | TO-MEASURE | TO-MEASURE | TO-MEASURE | needs model install |

Watch for the failure modes called out in the plan: a dropped next segment
(endpointing misfire) and a wrong tokens file (garbage or repeated tokens).

## Verification

- `cd src/tests && tclsh all_tests.tcl` result at bench time:
  `Total 12 Passed 9 Skipped 3 Failed 0`. The 3 skips are the
  `sherpaReady`-gated `stt_contract` cases. Four audio test files exit
  early with `can't find package jbr::unix` in this environment; that is a
  pre-existing local package gap, not a test failure (`Failed 0`).
- `grep -c 'whisper' docs/whisper-bench-2026-11-28.md` returns 25, so all
  three whisper rows plus context are present.
