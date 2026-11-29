# AGENTS.md - Guidance for AI Coding Agents

## Build/Test Commands
- **Build**: `make` or `make build` (builds C extensions in pa/, vosk/, audio/, uinput/)
- **Run**: `./src/talkie.sh`
- **Test All**: `cd src/tests && ./run-tests.sh` (provides Xvfb display + NPU libs; `--no-npu` skips driver libs)
- **Test Single**: `cd src/tests && /home/john/bin/tclsh <test_file>.test`
- **Clean**: `make clean`

## Architecture
- **Language**: Tcl/Tk with C extensions (via critcl)
- **Entry Point**: `src/talkie.tcl`
- **Core Modules**: config.tcl, audio.tcl, engine.tcl, stt.tcl (engine dispatch), finalization.tcl, output.tcl, ui-layout.tcl
- **C Bindings**: pa/ (PortAudio), vosk/ (Vosk), sherpa/ (sherpa-onnx, online+offline), ov/ (OpenVINO for Silero VAD), audio/ (processing), uinput/ (keyboard)
- **Engines**: vosk (critcl), sherpa-onnx (critcl, auto-detects model kind), whisper-ov (critcl GenAI WhisperPipeline, CPU/NPU/GPU) — all in-process. Pipeline: Audio → Processing → Output.
- **Config Files**: `~/.talkie.conf` (JSON), `~/.talkie` (state JSON)
- **State Management**: Trace-based with global `::transcribing` variable

## Code Style (Tcl)
- **Minimal Code**: Prefer one-liners over bloated functions
- **Global State**: Use `::namespace::variable` convention (e.g., `::config(key)`, `::transcribing`)
- **Traces**: Use variable traces for state synchronization
- **Error Handling**: `catch {cmd} result` with stderr logging via `bgerror`
- **File I/O**: Use `jbr::unix` commands (`cat`, `echo`) for simplicity
- **Naming**: Snake_case for procs (e.g., `config_save`), lowercase for variables
- **No Comments**: Code should be self-explanatory; avoid unnecessary comments
