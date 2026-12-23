# Backlog

## Whisper repeats one phrase when the room is quiet

`whisper-ov` sometimes types the same word hundreds of times with nobody
speaking.

Seen in `~/.talkie.log` on 2026-12-22 with `whisper-ov` on the NPU and Silero
VAD, `silence_seconds` 0.2:

- It was one decode of one 3.5 s segment, not many segments.
- Silero scored one logged reading at 0.814 and the rest between 0.128 and
  0.152, with energy between 1.1 and 2.9. The segment was nearly all quiet.
- The result was logged with confidence 100, the fixed value for engines that
  report none, so the confidence filter could not drop it.

The log holds nine such results among 3,281. Their segments lasted 0.3 to 8.6 s,
plus one of 51 s. Several stopped at exactly 223 or 446 words. Each produced at
least 9 words per second of audio, against roughly 2 to 4 for normal speech.

Likely cause: Whisper invents text on near-silent audio and then loops until it
reaches its length limit (`max_length` 448 tokens in the model's
`generation_config.json`). The binding sets no limit of its own.

Decision (2026-12-22): treat such a result as an error. If a phrase of 1 to 8
words repeats 8 or more times in a row, ignoring case and punctuation, log it and
type nothing.

Checked against the 3,295 results then in the log, the rule catches all nine
loops and nothing else. The shortest loop repeated 30 times, and no other result
repeated a phrase more than five times. Words per second does not work as the
test: 84 ordinary results also exceed 9.

- Real speech in the same segment as a loop is dropped with it.
- The decode still runs to its token limit first, so the delay remains.

## Other keyboard layouts and characters

`src/uinput/uinput.tcl` sends the key codes of a US keyboard. With another
layout active the wrong characters appear. Characters that a US keyboard lacks,
such as é, — and curly quotes, are not typed, and the window names them.

## test-distros.sh: two runs at once, and cleanup

`tools/kit/test-distros.sh` has two faults:

- Two runs at the same time write to the same log folder, `build/distros/`.
- Its cleanup can miss a container that is still being created when the run is
  stopped, and that container stays.

## Confidence setting ignored after a first model download

In `config_init`, `::output::sync_config` runs only when the first engine load
begins. When the model is missing at start and is then downloaded, the output
worker keeps the confidence threshold 100, whatever the settings file says, until
the setting changes or Talkie restarts. Calling `sync_config` right after
`::output::initialize` would fix it.

## Kit: owner of the cache folder

`tools/kit/main.tcl` refuses a `kit-<id>` folder owned by another user, but does
not check the `talkie` folder above it. With `XDG_CACHE_HOME` in a shared folder,
another user who made `talkie/` there could replace the kit while Talkie runs.

## Start or toggle can be missed

Talkie watches `~/.talkie` by its modification time, in whole seconds
(`jbr::filewatch`). A `start`, `stop` or `toggle` from a key binding in the same
second as Talkie's own write to that file is not noticed until the next one. This
can happen as a model finishes loading. The single-instance port, 47823, could
carry these commands instead.
