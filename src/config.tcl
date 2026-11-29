proc config_init {} {
    set ::transcribing [state_load]

    config_load
    config_trace
    state_file_watcher
    config_file_watcher

    ::audio::refresh_devices

    # Initialize pipeline: Output → Engine
    # Order matters: the processing worker needs the output thread ID
    ::output::initialize

    # A failed speech engine must not abort startup — bring the GUI up anyway
    # so the user can choose a working engine in Settings.
    if {[::audio::initialize]} {
        # Connect engine to output worker (Processing → Output pipeline)
        ::engine::set_output_tid [::output::tid]
        ::output::sync_config
        puts "Pipeline connected: Processing → Output"
    } else {
        puts "WARNING: speech engine '[set ::config(speech_engine)]' unavailable — open Settings to choose another (e.g. sherpa-onnx or vosk)."
    }

    config_refresh_models
}

proc config_file {} {
    expr {[info exists ::env(XDG_CONFIG_HOME)] && $::env(XDG_CONFIG_HOME) ne ""
        ? [file join $::env(XDG_CONFIG_HOME) talkie.conf]
        : [file join $::env(HOME) .talkie.conf]}
}

proc config_save {args} {
    echo [json::dict2json [array get ::config]] > [config_file]
}

proc config_load {} {
    array set ::config [list {*}{
        window_x                   100
        window_y                   100
        typing_delay_ms            5
        silence_seconds            0.3
        partial_stable_seconds     0.6
        vosk_modelfile             vosk-model-en-us-0.22-lgraph
        speech_engine              sherpa-onnx
        vosk_lattice               5
        min_duration               0.30
        speech_min_multiplier      0.6
        sherpa_max_active_paths    4
        confidence_threshold       100
        sherpa_modelfile           sherpa-onnx-nemo-parakeet_tdt_ctc_110m-en-36000-int8
        sherpa_num_threads         4
        whisperov_modelfile        whisper-base.en-int8-ov
        whisperov_device           CPU
        whisperov_lib              {}
        speech_floor_percentile    70
        speech_max_multiplier      1.3
        spike_suppression_seconds  0.3
        lookback_seconds           0.5
        audio_threshold            25.0
        vosk_beam                  10
        input_device               default
        max_confidence_penalty     75
        vad_engine                 threshold
        vad_device                 CPU
        vad_threshold              0.5
        vad_end_threshold          0.35
    } {*}[array get ::config]]

    set file [config_file]
    if {![file exists $file]} {
        config_save
        return
    }

    array set ::config [json::json2dict [cat $file]]
}

proc config_refresh_models {} {
    # Refresh model lists for all engines
    set vosk_dir [file join [file dirname $::script_dir] models vosk]
    set sherpa_dir [file join [file dirname $::script_dir] models sherpa-onnx]
    set whisperov_dir [file join [file dirname $::script_dir] models whisper-ov]

    set ::vosk_model_files [lsort [lmap item [glob -nocomplain -directory $vosk_dir -type d *] {file tail $item}]]
    set ::sherpa_model_files [lsort [lmap item [glob -nocomplain -directory $sherpa_dir -type d *] {file tail $item}]]
    set ::whisperov_model_files [lsort [lmap item [glob -nocomplain -directory $whisperov_dir -type d *] {file tail $item}]]

    # Legacy: keep ::model_files for backwards compatibility
    if {$::config(speech_engine) eq "vosk"} {
        set ::model_files $::vosk_model_files
    } elseif {$::config(speech_engine) eq "whisper-ov"} {
        set ::model_files $::whisperov_model_files
    } else {
        set ::model_files $::sherpa_model_files
    }
}

proc config_trace {} {
    trace add variable ::config write config_save
    trace add variable ::config(speech_engine) write config_engine_change
    trace add variable ::config(vosk_modelfile) write config_model_change
    trace add variable ::config(sherpa_modelfile) write config_model_change
    trace add variable ::config(whisperov_modelfile) write config_model_change
    trace add variable ::config(whisperov_device) write config_model_change
    trace add variable ::config(typing_delay_ms) write config_typing_delay_change
    trace add variable ::config(input_device) write config_input_device_change
    trace add variable ::config(confidence_threshold) write config_output_change
    trace add variable ::transcribing write state_transcribing_change

    # Processing worker config (VAD, timing parameters)
    trace add variable ::config(lookback_seconds) write config_processing_change
    trace add variable ::config(silence_seconds) write config_processing_change
    trace add variable ::config(min_duration) write config_processing_change
    trace add variable ::config(audio_threshold) write config_processing_change
    trace add variable ::config(spike_suppression_seconds) write config_processing_change
    trace add variable ::config(vad_threshold) write config_processing_change
    trace add variable ::config(vad_end_threshold) write config_processing_change

    # VAD engine/device changes require engine restart (like speech engine change)
    trace add variable ::config(vad_engine) write config_vad_change
    trace add variable ::config(vad_device) write config_vad_change
}

proc config_output_change {name1 name2 op} {
    # Propagate post-processing config (confidence_threshold) to the output worker
    if {$name2 ne ""} {
        if {[catch { ::output::on_config_change $name2 $::config($name2) } err]} {
            puts stderr "config_output_change: failed to propagate $name2: $err"
        }
    }
}

proc config_vad_change {args} {
    # VAD engine or device change requires processing worker restart
    config_engine_change
}

proc config_processing_change {name1 name2 op} {
    # Propagate processing config changes to worker thread (VAD, timing)
    if {$name2 ne ""} {
        if {[catch { ::engine::on_config_change $name2 $::config($name2) } err]} {
            puts stderr "config_processing_change: failed to propagate $name2: $err"
        }
    }
}

proc config_engine_change {args} {
    # Hot-swap engine without restart
    # Stop transcription first to avoid race conditions
    set was_transcribing $::transcribing
    if {$was_transcribing} {
        set ::transcribing false
        after 100  ;# Give audio callback time to finish
    }

    ::engine::cleanup
    ::engine::initialize

    # Reconnect output worker to the new processing thread
    ::engine::set_output_tid [::output::tid]

    # Restore transcription state if it was active
    if {$was_transcribing} {
        set ::transcribing true
    }
}

proc config_model_change {args} {
    # Stop transcription during model change
    set was_transcribing $::transcribing
    if {$was_transcribing} {
        set ::transcribing false
        after 100  ;# Give audio callback time to finish
    }

    ::engine::cleanup
    ::engine::initialize

    # Reconnect output worker to the new processing thread
    ::engine::set_output_tid [::output::tid]

    # Restore transcription state
    if {$was_transcribing} {
        set ::transcribing true
    }
}

proc config_typing_delay_change {args} {
    if {[info exists ::config(typing_delay_ms)]} {
        ::output::set_typing_delay $::config(typing_delay_ms)
    }
}

proc config_input_device_change {args} {
    # Hot-swap audio input device without restart
    set was_transcribing $::transcribing
    if {$was_transcribing} {
        set ::transcribing false
        after 100  ;# Give audio callback time to finish
    }

    ::audio::restart_audio_stream

    # Restore transcription state
    if {$was_transcribing} {
        set ::transcribing true
    }
}


proc state_transcribing_change {args} {
    # Protect against errors during engine switching
    if {[catch {
        if {$::transcribing} {
            ::audio::start_transcription
        } else {
            ::audio::stop_transcription
        }
    } err]} {
        # Silently ignore errors during engine switch
        # This happens when recognizer is empty during cleanup
    }
}


proc state_file {} {
    return [file join $::env(HOME) .talkie]
}

proc state_load {} {
    if {[file exists [state_file]]} {
        set state_dict [json::json2dict [cat [state_file]]]
        set transcribing [expr { !![dict get $state_dict transcribing]}]
    } else {
        return 0
    }
}

proc state_save {transcribing} {
    echo [json::dict2json [dict create transcribing $transcribing]] > [state_file]
}

proc state_file_watcher {} {
    filewatch [state_file] {set ::transcribing [state_load]} 500
}

proc config_file_watcher {} {
    filewatch [config_file] config_reload 1000
}

proc config_reload {} {
    # External edits to ~/.talkie.conf (e.g. build-custom-vosk.sh --switch)
    # land here. We apply only the changed keys so per-key traces like
    # config_model_change fire and hot-swap the engine. The auto-save
    # trace is suspended during the apply to avoid a rewrite loop.
    set file [config_file]
    if {![file exists $file]} return
    if {[catch {json::json2dict [cat $file]} new]} {
        puts stderr "config_reload: parse error: $new"
        return
    }
    trace remove variable ::config write config_save
    try {
        foreach {k v} $new {
            if {![info exists ::config($k)] || $::config($k) ne $v} {
                set ::config($k) $v
            }
        }
    } finally {
        trace add variable ::config write config_save
    }
}
