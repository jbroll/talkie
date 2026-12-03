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
    catch {package require json::write}
    set fields {}
    foreach {key value} [array get ::config] {
        if {$key eq "phrases"} {
            set value [json::write array-strings {*}$value]
        } elseif {![regexp {^(?:true|false|null)$} $value]
                  && ![regexp {^-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?$} $value]} {
            set value [json::write string $value]
        }
        lappend fields $key $value
    }
    echo [json::write object {*}$fields] > [config_file]
}

proc config_phrases_decode {text} {
    catch {package require json}
    set stringRE {(?:"(?:[^"\\]|\\.)*")}
    set arrayRE [format {\[\s*(?:%s\s*(?:,\s*%s\s*)*)?\]} $stringRE $stringRE]
    if {![regexp [format {"phrases"\s*:\s*(%s|%s)} $arrayRE $stringRE] $text -> raw]} {
        return {}
    }
    return [dict get [json::json2dict "{\"phrases\":$raw}"] phrases]
}

proc config_load {} {
    set cache_root [expr {[info exists ::env(XDG_CACHE_HOME)] && $::env(XDG_CACHE_HOME) ne ""
        ? $::env(XDG_CACHE_HOME)
        : [file join $::env(HOME) .cache]}]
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
        sherpa_max_active_paths    4
        confidence_threshold       100
        sherpa_modelfile           sherpa-onnx-nemo-parakeet_tdt_ctc_110m-en-36000-int8
        sherpa_num_threads         4
        whisperov_modelfile        whisper-base.en-int8-ov
        whisperov_device           CPU
        whisperov_lib              {}
        spike_suppression_seconds  0.3
        lookback_seconds           0.5
        audio_threshold            25.0
        vosk_beam                  10
        input_device               default
        vad_engine                 threshold
        vad_device                 CPU
        vad_threshold              0.5
        vad_end_threshold          0.35
        vad_storm_seconds          30
        phrases                    {}
    } ov_cache_dir [file join $cache_root talkie ov] {*}[array get ::config]]

    set file [config_file]
    if {![file exists $file]} {
        config_save
        return
    }

    set text [cat $file]
    set loaded [json::json2dict $text]
    array set ::config $loaded
    if {[dict exists $loaded phrases]} {
        set ::config(phrases) [config_phrases_decode $text]
    }
}

proc model_dir_size {dir} {
    set total 0
    foreach f [glob -nocomplain -directory $dir -types f *] { incr total [file size $f] }
    foreach d [glob -nocomplain -directory $dir -types d *] { incr total [model_dir_size $d] }
    return $total
}

proc format_model_size {bytes} {
    if {$bytes >= 1073741824} { return [format %.1f\ GB [expr {$bytes / 1073741824.0}]] }
    return [format %.0f\ MB [expr {$bytes / 1048576.0}]]
}

proc sort_by_dir_size {dir names} {
    set sized [lmap n $names {list [model_dir_size [file join $dir $n]] $n}]
    lmap p [lsort -integer -index 0 $sized] {lindex $p 1}
}

proc config_refresh_models {} {
    # Refresh model lists for every registered engine (dynamic: new
    # registry entries and new models/<dir>/<model> dirs appear automatically).
    set models_root [file join [file dirname $::script_dir] models]
    if {[info commands ::engine::list_engines] ne ""} {
        set ::speech_engines [::engine::list_engines]
    }
    foreach eng $::speech_engines {
        set mdir ""
        set cfg ""
        if {[info commands ::engine::get_property] ne ""} {
            set mdir [::engine::get_property $eng model_dir]
            set cfg [::engine::model_config_key $eng]
        } else {
            switch -- $eng {
                vosk { set mdir vosk; set cfg vosk_modelfile }
                sherpa-onnx { set mdir sherpa-onnx; set cfg sherpa_modelfile }
                whisper-ov { set mdir whisper-ov; set cfg whisperov_modelfile }
            }
        }
        if {$mdir eq "" || $cfg eq ""} continue
        set var [string map {modelfile model_files} $cfg]
        set dir [file join $models_root $mdir]
        set names [lmap item [glob -nocomplain -directory $dir -type d *] {file tail $item}]
        if {$mdir eq "whisper-ov"} {
            set names [sort_by_dir_size $dir $names]
            set ::whisperov_model_labels [lmap n $names {
                format {%s (%s)} $n [format_model_size [model_dir_size [file join $dir $n]]]
            }]
        } else {
            set names [lsort $names]
        }
        set ::$var $names
    }
    # Back-compat shims for older tests/dialogs
    if {![info exists ::vosk_model_files]} { set ::vosk_model_files {} }
    if {![info exists ::sherpa_model_files]} { set ::sherpa_model_files {} }
    if {![info exists ::whisperov_model_files]} { set ::whisperov_model_files {} }

    # Legacy: keep ::model_files for backwards compatibility
    if {$::config(speech_engine) eq "vosk"} {
        set ::model_files $::vosk_model_files
    } elseif {$::config(speech_engine) eq "whisper-ov"} {
        set ::model_files $::whisperov_model_files
    } elseif {[info exists ::config(sherpa_modelfile)] && $::config(speech_engine) eq "sherpa-onnx"} {
        set ::model_files $::sherpa_model_files
    } else {
        if {[info commands ::engine::model_config_key] ne ""} {
            set cfg [::engine::model_config_key $::config(speech_engine)]
        } else {
            set cfg ""
        }
        set var [string map {modelfile model_files} $cfg]
        if {$var ne "" && [info exists ::$var]} {
            set ::model_files [set ::$var]
        } else {
            set ::model_files {}
        }
    }
}

proc config_trace {} {
    trace add variable ::config write config_save
    trace add variable ::config(speech_engine) write config_engine_change
    trace add variable ::config(vosk_modelfile) write config_model_change
    trace add variable ::config(sherpa_modelfile) write config_model_change
    trace add variable ::config(whisperov_modelfile) write config_model_change
    if {[info commands ::engine::list_engines] ne ""} {
        foreach eng [::engine::list_engines] {
            set cfg [::engine::model_config_key $eng]
            if {$cfg in {vosk_modelfile sherpa_modelfile whisperov_modelfile} || $cfg eq ""} continue
            trace add variable ::config($cfg) write config_model_change
        }
    }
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

proc calibrate_apply_threshold {noise speech noise_expected speech_expected} {
    set problem [::calibrate::capture_problem $noise $speech $noise_expected $speech_expected]
    if {$problem ne ""} { return [dict create ok 0 reason $problem] }
    set result [::calibrate::recommend $noise $speech]
    if {![dict get $result separable]} {
        return [dict create ok 0 reason "cannot separate speech from noise" result $result]
    }
    set threshold [dict get $result threshold]
    if {[catch {
        ::calibrate::save_threshold [::calibrate::config_path] [array get ::config] $threshold
    } err]} {
        return [dict create ok 0 reason $err result $result]
    }
    set ::config(audio_threshold) $threshold
    return [dict create ok 1 result $result]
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
    set text [cat $file]
    if {[catch {json::json2dict $text} new]} {
        puts stderr "config_reload: parse error: $new"
        return
    }
    if {[dict exists $new phrases]} {
        dict set new phrases [config_phrases_decode $text]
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
