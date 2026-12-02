# Silence Detector Redesign — Design

**Goal:** Room-noise false triggers stop producing typed hallucinations on the energy-VAD path, while dictation keeps its current fast feel.

**Why:** With defaults (`vad_engine threshold`, `audio_threshold 25.0`), any noise spike above 25.0 opens a segment, `silence_seconds 0.3` closes it, and whisper decodes the 0.3s noise clip as `you` at confidence 100, which nothing filters. The Silero path is already best practice and is untouched.

## Scope / Non-goals

In scope: calibrated energy threshold with a live sampling tool; actuating `min_duration` as a forward-suppress gate on external-endpoint segments; extending the exact-match phantom blocklist; removing dead knobs.

Non-goals: decoder probability gates (`no_speech`, logprob — `src/genai/genai.tcl` surfaces text only; C++ binding work is a separate project); semantic endpointing; auto-switching VAD engines; Silero path changes; per-language blocklists; any change to streaming-engine finals, which bypass the new gate by construction (item 3).

## Data model

Config keys (all existing, `src/config.tcl`): `audio_threshold` (now calibrated, fallback 25.0), `silence_seconds` 0.3, `min_duration` 0.30, `spike_suppression_seconds` 0.3, `lookback_seconds` 0.5, `vad_threshold` 0.5, `vad_end_threshold` 0.35, `partial_stable_seconds` 0.6. Deleted: `speech_min_multiplier`, `speech_max_multiplier`, `speech_floor_percentile`, `max_confidence_penalty` (zero consumers in `src/`, dead since the adaptive experiment was dropped) and their `src/ui-layout.tcl` rows.

Calibrator report (printed, not stored): noise `p50`/`p99`/`max`, speech `p10`/`p50`, recommended threshold, silence false-trigger rate, speech capture rate.

## Behavior contract

1. `tools/calibrate-vad.tcl` opens the configured mic at the runtime sample rate, records 3s room silence as 25ms int16 chunks scored with `audio::energy`, then waits for keypress and records a fixed 5s prompted read with identical chunking. Percentiles are nearest-rank over the chunk sequences; false-trigger rate is the fraction of silence chunks above the candidate, capture rate the fraction of speech chunks above it. Recommendation: `threshold = max(noise_p99 * 4, noise_max + 3.0)`, accepted only if below `speech_p10`; writes `audio_threshold` to `~/.talkie.conf` (backup `~/.talkie.conf.bak`). Stale deleted keys already in user files are left inert: the config merge tolerates unknown keys and nothing reads them. These are my calls: floor-plus-margin per standard calibration practice.
2. `is_speech` (`src/engine.tcl`) logic unchanged; threshold now means "above this room's floor" instead of an absolute 25.0. The 3-consecutive-chunk onset rule stays hardcoded.
3. Short external-endpoint segments (`self_endpoint == 0` and `speech_duration <= min_duration`) are dropped **before** decode: no `stt::final`, plus `stt::reset` to discard the buffered utterance, log one line. Streaming (`self_endpoint == 1`) finals are untouched — a quick `yes` on sherpa/vosk is real speech. The gate measures `speech_duration` (VAD-active time, `last_speech_time - this_speech_time`), not buffered bytes: the 0.5s lookback rides along into every decode, so byte length cannot gate. Feeding chunks during the segment stays; skipping `final` is what saves the ~100ms generate call.
4. Removed as a separate item: merged into 3. One knob, `min_duration`, one measure, `speech_duration`.
5. `submit_final` (`src/output.tcl`) folds by trimming, collapsing inner whitespace, stripping trailing `[.?!]+`, lowercasing, then exact-matches against `{"", "the", "hm", "you", "thank you", "thanks for watching", "thank you for watching"}`. The filter runs before the confidence check; a drop sends `display_partial ""` only, never `display_final`. Single common words beyond the pre-existing `"the"` stay out so real one-word utterances survive. This is my call.

## Failure contract

- Calibrator finds no mic: error naming `pa::list_devices`, exit nonzero, writes nothing.
- Calibrator cannot separate speech from floor (candidate above `speech_p10`): refuses to write, recommends Silero VAD, exit 2.
- Config write failure: error, original file untouched.
- Runtime decode error or empty text: existing handling (log, drop).

## Binding constraints

- Files touched: `src/engine.tcl` (881 lines), `src/config.tcl` (314), `src/ui-layout.tcl` (255), `src/output.tcl` (281); new `tools/calibrate-vad.tcl`, `src/tests/vad_calibration.test`. No new dependencies; mic access reuses `pa`.
- Audio chunks are 25ms (`audio_chunk_seconds 0.025`); 3-chunk onset is ~75ms. Do not change chunking.
- Style per `AGENTS.md`: minimal code, snake_case, `::namespace::variable`, traces, tcltest for behavior.
- Gates: `cd src/tests && ./run-tests.sh` must report 0 failures; no commit hooks exist (all hooks are samples).

## Testing

- `output_filter.test`: `you`, `You.`, `thank you`, `Thanks for watching!`, `Thank you for watching.` dropped; `hello there`, `So?` kept.
- `engine_worker.test` style: short segment (`speech_duration <= min_duration`) produces no `submit_final` call.
- `vad_calibration.test`: synthetic floor sequence yields threshold between floor and speech values; overlapping floor/speech sequences yield refusal.
- Full suite via `run-tests.sh`, 0 failures.

Calls I made: threshold formula constants; 3s silence sample; blocklist membership; deleting (not wiring) the dead knobs. Challenge any of these against the finished document.

## Addendum 2026-12-01: adaptive floor (approved follow-up)

The fixed calibrated threshold is replaced by a worker-tracked noise floor; the calibrator seeds it instead of setting the tripwire.

- Worker keeps the last 400 chunk energies (~10s at 25ms) and sets `floor` to their p70, recomputed per chunk.
- A chunk's level enters the buffer only when judged non-speech by the current effective threshold; the first 40 chunks after init/reset always enter, so the floor seeds itself.
- Effective threshold is `max(floor * 4.0, 5.0)`. The 4x matches the calibrator margin; the 5.0 floor stops a silent mic from gating everything as speech.
- `audio_threshold` keeps its config key, UI row, and Calibrate button: it is now the seed (`floor` initializes to `audio_threshold / 4`, reproducing exactly today's behavior on day one) and the manual fallback. No new config keys; adaptation constants stay hardcoded like the 3-chunk onset rule.
- Silero path, onset rule, spike suppression, silence/min gates, blocklist: unchanged.
