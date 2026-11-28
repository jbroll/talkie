# Silero VAD NPU matrix (2026-11-28)

Measured on the development laptop to decide whether `vad_device = NPU` is
usable for Silero VAD. The short answer is no: only one of the three bundled
Silero ONNX files is readable by the OpenVINO ONNX frontend, and that variant
fails to compile for the NPU with a bare `GENERAL_ERROR`. Keep the default
`vad_device = CPU`.

## Environment

| Item | Value |
|---|---|
| CPU | Intel Core Ultra 7 155H (Meteor Lake) |
| NPU | PCI `8086:7d1d`, `/dev/accel0`, user in `video` group |
| NPU driver | `intel_vpu` 1.0.0 (kernel 6.18.55_1) |
| OpenVINO (`ov` critcl package) | 2026.0.0-20585-0eb9180da04-2024.4 |
| OpenVINO (genai venv, supplementary probe) | 2026.4.1-22982-e213a147257-releases/2026/4 |
| Runtime libs | `$HOME/pkg/openvino-src/bin/intel64/Release`, `$HOME/pkg/linux-npu-driver/build/lib` |

`ov::devices` reports `CPU NPU` when both directories are on
`LD_LIBRARY_PATH`; without them only `CPU` appears.

## Matrix — `ov::load_model` (OpenVINO 2026.0.0)

| Model | CPU | NPU | NPU error | OV version |
|---|---|---|---|---|
| `models/vad/silero_vad.onnx` | FAIL (read) | FAIL (read) | `Failed to read model ... for NPU: GENERAL_ERROR (-1)` | 2026.0.0-20585 |
| `models/vad/silero_vad_16k.onnx` | FAIL (read) | FAIL (read) | `Failed to read model ... for NPU: GENERAL_ERROR (-1)` | 2026.0.0-20585 |
| `models/vad/silero_vad_ifless.onnx` | OK | FAIL (compile) | `Failed to compile model ... for NPU: GENERAL_ERROR (-1)` | 2026.0.0-20585 |
| `models/gec/electra-small-generator.onnx` | OK | OK | — | 2026.0.0-20585 |
| `models/gec/distilbert-punct-cap.onnx` | OK | OK | — | 2026.0.0-20585 |

The two GEC rows are controls: they confirm the NPU plugin, driver, and
`NPU_COMPILER_TYPE=PLUGIN` setup work on this host. The failure is specific to
the Silero models, not to NPU compilation in general.

## Error interpretation

- `silero_vad.onnx` and `silero_vad_16k.onnx` never reach the NPU. The ONNX
  frontend cannot convert `Conv` nodes inside `If` branches because the input
  rank is not static, so `ov_core_read_model` fails on CPU as well. The C API
  only surfaces `GENERAL_ERROR (-1)` with an empty `ov_get_last_err_msg()`; the
  detailed frontend text is available from the Python API:
  `OpConversionFailure ... Conv-16 ... data.get_partial_shape().rank().is_static()`.
- `silero_vad_ifless.onnx` is the variant the app actually uses and it reads
  fine. NPU compilation fails with `GENERAL_ERROR (-1)` and no plugin detail;
  enabling `OV_LOG_LEVEL`/`OPENVINO_LOG_LEVEL` produced no extra output from the
  release C API. The error is the same shape as the known NPU limitation for
  this model family — unsupported ops/shapes for the NPU compiler — but the
  driver does not name them.

### Supplementary probe (OpenVINO 2026.4.1 Python, not the Talkie runtime)

| Model | CPU | NPU |
|---|---|---|
| `silero_vad_ifless.onnx` | OK | SEGFAULT (exit 139) during `compile_model` |

The same model that returns `GENERAL_ERROR` under 2026.0.0 crashes the process
under 2026.4.1. This reinforces keeping Silero on CPU: an NPU attempt is not
merely slow or unsupported, it can take the process down under a newer runtime.

## User-facing behavior after this change

`::vad::silero::init` now includes the device and model path in its error, and
`ov::load_model` includes them for read/compile failures. For example:

```
vad::silero::init failed (NPU models/vad/silero_vad_ifless.onnx): Failed to compile model models/vad/silero_vad_ifless.onnx for NPU: GENERAL_ERROR (-1) (NPU unsupported, using CPU)
```

`engine.tcl` already catches this and retries on CPU, then falls back to the
energy threshold if CPU also fails. No fallback logic changed. With the current
files, NPU selection falls back to working CPU VAD for `silero_vad_ifless.onnx`;
the other two variants fail on CPU as well and end at the threshold fallback.

## Reproduction

```bash
export LD_LIBRARY_PATH="$HOME/pkg/openvino-src/bin/intel64/Release:$HOME/pkg/linux-npu-driver/build/lib:$LD_LIBRARY_PATH"
cd src/tests && /home/john/bin/tclsh vad_npu_matrix.test
```

The test loads `silero_vad_ifless.onnx` on CPU, checks that read and init
errors name the model and device, and (when NPU is available) checks the same
for each bundled Silero model on NPU. NPU assertions are skipped when
`ov::devices` does not contain `NPU`.
