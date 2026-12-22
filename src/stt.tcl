# stt.tcl - Common STT engine dispatch (in-process critcl engines).
#
# Every engine backend meets this contract:
#   create  -> handle
#   process -> dict {partial <str> endpoint 0|1}
#   final   -> dict {text <str> confidence <0-100>}
#   reset   -> ok
#   destroy -> {}

namespace eval ::stt {}

# Create a recognizer handle for an engine.
#   cfg : config dict (array get) used to pass engine tuning knobs
proc ::stt::create {engine_name model_path rate {cfg {}}} {
    switch -- $engine_name {
        vosk {
            package require vosk
            return [vosk::create -path $model_path -rate $rate]
        }
        sherpa-onnx {
            package require sherpa
            # Auto-detect model kind (streaming/offline transducer, CTC, ...).
            set opts [list -rate $rate]
            foreach {key flag} {
                sherpa_num_threads -num-threads
                sherpa_provider    -provider
            } {
                if {[dict exists $cfg $key]} { lappend opts $flag [dict get $cfg $key] }
            }
            return [sherpa::load_auto -path $model_path {*}$opts]
        }
        whisper-ov {
            package require ov
            # Batch offline model: no partials, endpointing is external (VAD).
            set opts [list -rate $rate -language en -task transcribe]
            set device CPU
            if {[dict exists $cfg whisperov_device] && [dict get $cfg whisperov_device] ne ""} {
                set device [dict get $cfg whisperov_device]
            }
            # NPU requires linux-npu-driver >= 1.39.1 with the compiler .so
            # files next to libze_intel_npu.so (docs/npu-matrix-2026-11-28.md).
            lappend opts -device $device
            # Compiled-model cache: an NPU compile of a large Whisper takes
            # minutes, and without this it repeats on every engine swap.
            # Only absolute paths: a mangled value must not create stray dirs.
            set cache [expr {[dict exists $cfg ov_cache_dir] ? [dict get $cfg ov_cache_dir] : ""}]
            if {$cache ne "" && [file pathtype $cache] eq "absolute"} {
                file mkdir $cache
                lappend opts -cache_dir $cache
            }
            return [ov::create_whisper -path $model_path {*}$opts]
        }
        whisper-cpp {
            package require whispercpp
            set opts [list -rate $rate]
            foreach {key flag} {
                whispercpp_device      -device
                whispercpp_num_threads -threads
            } {
                if {[dict exists $cfg $key]} { lappend opts $flag [dict get $cfg $key] }
            }
            return [whispercpp::create -path $model_path {*}$opts]
        }
        default { error "::stt::create: unknown engine $engine_name" }
    }
}

proc ::stt::process {handle chunk} {
    return [$handle process $chunk]
}

# Confidence is utterance-level; engines without one report 100 (never filtered).
proc ::stt::final {handle} {
    return [$handle final-result]
}

proc ::stt::reset {handle} {
    $handle reset
    return ok
}

proc ::stt::destroy {handle} {
    catch {$handle close}
    return ""
}
