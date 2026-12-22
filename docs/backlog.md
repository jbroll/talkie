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

Likely cause: Whisper invents text on near-silent audio and then loops until it
reaches its length limit (`max_length` 448 tokens in the model's
`generation_config.json`). The binding sets no limit of its own.

Options to test:

- Set `max_new_tokens` from the segment's duration.
- Set `no_repeat_ngram_size` or `repetition_penalty`, and check that deliberate
  repetition still transcribes.
- Drop a result that is mostly one repeated phrase before it is typed.
- Skip decoding when too little of the segment scored as speech.

A test needs a quiet clip that triggers the loop. None is saved yet.
