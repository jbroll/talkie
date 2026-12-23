# engine.tcl - Decoupled audio capture and speech processing
# Two worker threads:
#   1. Audio worker: captures audio, queues to processing (never blocks)
#   2. Processing worker: VAD, STT, forwards finals to the Output worker
#
# This architecture ensures audio capture is never blocked by STT latency.

source [file join [file dirname [info script]] worker.tcl]
source [file join [file dirname [file normalize [info script]]] models.tcl]

namespace eval ::engine {
    variable recognizer_cmd ""
    variable engine_name ""
    variable audio_worker_name "audio"
    variable processing_worker_name "processing"

    # Engine registry - central configuration
    variable engine_registry
    array set engine_registry {
        vosk,command      ""
        vosk,package      "vosk"
        vosk,type         "critcl"
        vosk,model_dir    "vosk"
        vosk,model_config "vosk_modelfile"
        vosk,endpointing  "external"
        vosk,emits_partials "yes"

        sherpa-onnx,command        ""
        sherpa-onnx,package        "sherpa"
        sherpa-onnx,type           "critcl"
        sherpa-onnx,model_dir      "sherpa-onnx"
        sherpa-onnx,model_config   "sherpa_modelfile"
        sherpa-onnx,endpointing    "detect"
        sherpa-onnx,emits_partials "detect"

        whisper-ov,command        ""
        whisper-ov,package        "ov"
        whisper-ov,type           "critcl"
        whisper-ov,model_dir      "whisper-ov"
        whisper-ov,model_config   "whisperov_modelfile"
        whisper-ov,endpointing    "external"
        whisper-ov,emits_partials "no"

        whisper-cpp,command        ""
        whisper-cpp,package        "whispercpp"
        whisper-cpp,type           "critcl"
        whisper-cpp,model_dir      "whisper-cpp"
        whisper-cpp,model_config   "whispercpp_modelfile"
        whisper-cpp,endpointing    "external"
        whisper-cpp,emits_partials "no"
    }

    # Check if engine is registered
    proc is_registered {engine_name} {
        variable engine_registry
        return [info exists engine_registry($engine_name,type)]
    }

    # Get engine property
    proc get_property {engine_name property} {
        variable engine_registry
        set key "${engine_name},${property}"
        if {[info exists engine_registry($key)]} {
            return $engine_registry($key)
        }
        return ""
    }

    proc list_engines {} {
        variable engine_registry
        set out {}
        foreach key [array names engine_registry *,type] {
            lappend out [lindex [split $key ,] 0]
        }
        return [lsort -unique $out]
    }

    proc model_config_key {engine_name} {
        return [get_property $engine_name model_config]
    }

    # Audio worker script - minimal, just captures and queues
    variable audio_worker_script {
        package require Thread

        namespace eval ::audio::worker {
            variable processing_tid ""
            variable audio_stream ""
            variable script_dir ""

            proc init {processing_tid_arg script_dir_arg} {
                variable processing_tid $processing_tid_arg
                variable script_dir $script_dir_arg

                lappend ::auto_path [file join $script_dir pa lib pa]
                package require pa
            }

            proc start_audio {device sample_rate frames_per_buffer} {
                variable audio_stream

                try {
                    set audio_stream [pa::open_stream \
                        -device $device \
                        -rate $sample_rate \
                        -channels 1 \
                        -frames $frames_per_buffer \
                        -format int16 \
                        -callback ::audio::worker::audio_callback]

                    $audio_stream start
                    return [list status ok]
                } on error message {
                    return [list status error message $message]
                }
            }

            proc stop_audio {} {
                variable audio_stream

                if {$audio_stream ne ""} {
                    try {
                        $audio_stream stop
                        $audio_stream close
                    } on error message {
                        puts stderr "stop audio stream: $message"
                    }
                    set audio_stream ""
                }
            }

            # Audio callback - absolute minimum work
            proc audio_callback {stream_name timestamp data} {
                variable processing_tid

                # Tag with wall-clock time for staleness detection
                set submit_ms [clock milliseconds]

                thread::send -async $processing_tid \
                    [list ::processing::worker::process_audio $timestamp $data $submit_ms]
            }

            proc close {} {
                stop_audio
            }
        }
    }

    # Processing worker script - VAD, Vosk, results
    variable processing_worker_script {
        package require Thread

        namespace eval ::processing::worker {
            # Engine state
            variable engine_name ""
            variable engine_type ""
            variable recognizer ""
            variable main_tid ""
            variable output_tid ""
            variable script_dir ""

            # Audio state
            variable audio_buffer_list {}
            variable this_speech_time 0
            variable last_speech_time 0
            variable last_ui_update_time 0
            variable transcribing 0

            # Config (copied from main thread)
            variable config
            array set config {}

            # Threshold state
            variable last_is_speech_ms 0
            variable last_segment_end_ms 0
            variable consecutive_speech 0
            variable floor_levels {}
            variable floor 1.25
            variable floor_notes 0

            # Health monitoring state
            variable last_callback_time 0
            variable last_audiolevel 0.0
            variable level_change_count 0

            # Backlog detection state
            variable backlog_skip_count 0

            # Last Silero VAD probability (-1.0 = not using Silero)
            variable last_vad_prob -1.0

            # Storm detection: a segment active too long fires once per segment
            variable storm_logged 0
            variable last_log_sig ""

            # Finalization state
            variable self_endpoint 0          ;# 1 if engine self-detects end-of-utterance
            variable last_partial_text ""     ;# last partial seen (for stability endpoint)
            variable last_partial_change_ms 0 ;# when the partial last changed

            # Engine handle for stt:: dispatch (the recognizer command)
            variable stt_handle ""

            proc init {main_tid_arg engine_name_arg engine_type_arg model_path sample_rate script_dir_arg config_dict} {
                variable main_tid $main_tid_arg
                variable engine_name $engine_name_arg
                variable engine_type $engine_type_arg
                variable recognizer
                variable stt_handle
                variable script_dir $script_dir_arg
                variable config

                # Copy config from main thread
                array set config $config_dict
                seed_floor

                lappend ::auto_path [file join $script_dir vosk lib vosk]
                lappend ::auto_path [file join $script_dir sherpa lib sherpa]
                lappend ::auto_path [file join $script_dir audio lib audio]
                lappend ::auto_path [file join $script_dir ov lib ov]
                lappend ::auto_path [file join $script_dir whispercpp lib whispercpp]

                package require audio

                # Common STT dispatch layer
                source [file join $script_dir stt.tcl]
                source [file join $script_dir finalization.tcl]

                # Capability: does this engine self-detect end-of-utterance?
                # sherpa-onnx is model-dependent (streaming = self, offline = external),
                # so detect from the model dir; others use the static registry value.
                variable self_endpoint
                if {$engine_type eq "critcl" && $engine_name eq "sherpa-onnx"} {
                    package require sherpa
                    set self_endpoint [sherpa::is_self_endpoint $model_path]
                } else {
                    set self_endpoint [expr {[info exists config(endpointing)] && $config(endpointing) eq "self"}]
                }

                # Load Silero VAD if configured
                if {[info exists config(vad_engine)] && $config(vad_engine) eq "silero"} {
                    source [file join $script_dir vad_silero.tcl]
                    set vad_device     [expr {[info exists config(vad_device)]        ? $config(vad_device)        : "CPU"}]
                    set vad_thresh     [expr {[info exists config(vad_threshold)]     ? $config(vad_threshold)     : 0.5}]
                    ::vad::silero::init $config(silero_model) $vad_device $vad_thresh $sample_rate
                }

                if {![file exists $model_path]} {
                    return [list status error error "Model not found: $model_path"]
                }
                set recognizer [stt::create $engine_name $model_path $sample_rate [array get config]]
                set stt_handle $recognizer
                return {status ok}
            }

            proc seed_floor {} {
                variable config
                variable floor_levels
                variable floor
                variable floor_notes
                set floor_levels {}
                set floor_notes 0
                set floor [expr {[info exists config(audio_threshold)] ? $config(audio_threshold) / 4.0 : 6.25}]
            }

            proc note_level {level} {
                variable floor_levels
                variable floor
                variable floor_notes
                incr floor_notes
                lappend floor_levels $level
                if {[llength $floor_levels] > 400} {
                    set floor_levels [lrange $floor_levels end-399 end]
                }
                if {[llength $floor_levels] >= 10} {
                    set rank [expr {int(ceil(0.7 * [llength $floor_levels]))}]
                    set floor [lindex [lsort -real $floor_levels] [expr {$rank - 1}]]
                }
            }

            proc effective_threshold {} {
                variable floor
                return [expr {max($floor * 4.0, 5.0)}]
            }

            proc is_speech {audiolevel {data ""} {recorded_ms 0}} {
                variable config
                variable last_speech_time
                variable last_is_speech_ms
                variable last_segment_end_ms
                variable consecutive_speech
                variable last_vad_prob
                variable floor_notes

                set in_segment [expr {$last_speech_time != 0}]
                # Audio recorded during a decode is processed in a burst after it
                set current_ms [expr {$recorded_ms ? $recorded_ms : [clock milliseconds]}]

                # Track when segments transition from active to inactive
                if {!$in_segment && $last_is_speech_ms > 0} {
                    set last_segment_end_ms $current_ms
                    set last_is_speech_ms 0
                }

                # VAD dispatch: Silero or energy threshold
                if {[info exists config(vad_engine)] && $config(vad_engine) eq "silero" && $data ne ""} {
                    set prob [::vad::silero::process $data]
                    if {$prob < 0} {
                        # Not enough data accumulated yet — use previous speech state
                        return [expr {$last_is_speech_ms > 0}]
                    }
                    set last_vad_prob $prob
                    # Schmitt trigger: higher threshold to START, lower to END
                    # Prevents oscillation when prob hovers near threshold mid-utterance
                    if {$in_segment} {
                        set exit_thresh [expr {[info exists config(vad_end_threshold)]
                                               ? $config(vad_end_threshold)
                                               : $::vad::silero::threshold * 0.7}]
                        set raw_is_speech [expr {$prob > $exit_thresh}]
                    } else {
                        set raw_is_speech [expr {$prob > $::vad::silero::threshold}]
                    }
                } else {
                    set last_vad_prob -1.0
                    set threshold [effective_threshold]
                    set raw_is_speech [expr {$audiolevel > $threshold}]
                    if {$floor_notes < 40 || !$raw_is_speech} {
                        note_level $audiolevel
                    }
                }

                # Track consecutive samples above threshold
                if {$raw_is_speech} {
                    incr consecutive_speech
                } else {
                    set consecutive_speech 0
                }

                # Require 3 consecutive samples (~75ms) above threshold to START a segment
                # (energy threshold only — Silero already handles noise internally)
                # Once in a segment, single samples are enough to continue
                set using_silero [expr {[info exists config(vad_engine)] && $config(vad_engine) eq "silero"}]
                if {$in_segment || $using_silero} {
                    set is_speech $raw_is_speech
                } else {
                    # Need sustained speech to start a new segment
                    set is_speech [expr {$consecutive_speech >= 3}]
                }

                # Spike suppression: Prevent noise spikes from starting new segments
                # Only suppress spikes trying to START a new segment shortly after previous ended
                if {!$in_segment && $is_speech && $last_segment_end_ms > 0} {
                    set time_since_end [expr {($current_ms - $last_segment_end_ms) / 1000.0}]
                    if {$time_since_end < $config(spike_suppression_seconds)} {
                        set is_speech 0
                    }
                }

                # Update last speech time when we have confirmed speech
                if {$is_speech} {
                    set last_is_speech_ms $current_ms
                }

                return $is_speech
            }

            proc vad_storm {timestamp} {
                variable last_speech_time
                variable this_speech_time
                variable config
                variable storm_logged
                if {$last_speech_time == 0} { return 0 }
                set limit [expr {[info exists config(vad_storm_seconds)]
                    ? $config(vad_storm_seconds) : 30}]
                if {($timestamp - $this_speech_time) <= $limit} { return 0 }
                if {!$storm_logged} {
                    puts stderr "VAD-STORM: segment active [expr {int($timestamp - $this_speech_time)}]s without end (limit ${limit}s)"
                    set storm_logged 1
                }
                return 1
            }

            # Process audio chunk from audio worker
            proc process_audio {timestamp data {submit_ms 0}} {
                variable this_speech_time
                variable last_speech_time
                variable audio_buffer_list
                variable last_ui_update_time
                variable transcribing
                variable recognizer
                variable stt_handle
                variable engine_type
                variable engine_name
                variable main_tid
                variable config
                variable last_callback_time
                variable last_audiolevel
                variable level_change_count
                variable backlog_skip_count
                variable last_vad_prob
                variable storm_logged
                variable last_log_sig

                try {
                    # Skip audio from before a suspend. What is recorded during a decode is younger.
                    if {$submit_ms > 0} {
                        set age_ms [expr {[clock milliseconds] - $submit_ms}]
                        if {$age_ms > 10000} {
                            # On first skip, flush Silero accumulator so stale audio
                            # doesn't contaminate the next inference window
                            if {$backlog_skip_count == 0} {
                                if {[namespace exists ::vad::silero] && $::vad::silero::initialized} {
                                    ::vad::silero::flush_accumulator
                                }
                            }
                            incr backlog_skip_count
                            if {$backlog_skip_count % 100 == 0} {
                                puts stderr "BACKLOG: skipped $backlog_skip_count stale chunks (age=${age_ms}ms)"
                            }
                            return
                        } elseif {$backlog_skip_count > 0} {
                            puts stderr "BACKLOG-CLEARED: skipped $backlog_skip_count stale chunks"
                            set backlog_skip_count 0
                        }
                    }

                    # Compute energy here (not in audio thread)
                    set audiolevel [audio::energy $data int16]

                    # Health monitoring: track audio level changes
                    # Only count changes > 1.0 as "real" (filters out quiet room noise)
                    if {abs($audiolevel - $last_audiolevel) > 1.0} {
                        set last_callback_time [clock seconds]
                        incr level_change_count
                    }
                    set last_audiolevel $audiolevel

                    set speech [is_speech $audiolevel $data $submit_ms]

                    # Throttle UI updates to ~5Hz
                    set now [clock milliseconds]
                    if {$now - $last_ui_update_time >= 200} {
                        set threshold $config(audio_threshold)
                        set seg [expr {$last_speech_time != 0 ? "IN" : "out"}]
                        set storm [vad_storm $timestamp]
                        thread::send -async $main_tid [list ::engine::update_ui $audiolevel $speech $threshold $last_vad_prob $storm]
                        set last_ui_update_time $now
                        # Log VAD decisions on state change only, not every chunk
                        set sig "$speech:$seg"
                        if {$last_log_sig ne "" && $sig ne $last_log_sig} {
                            if {$last_vad_prob >= 0} {
                                puts stderr "VAD prob=[format %.3f $last_vad_prob] energy=[format %.1f $audiolevel] speech=$speech seg=$seg"
                            } else {
                                puts stderr "VAD speech=$speech seg=$seg level=$audiolevel thresh=$threshold"
                            }
                        }
                        set last_log_sig $sig
                    }

                    if {$transcribing} {
                        set callbacks_per_sec [expr {1.0 / $config(audio_chunk_seconds)}]
                        set lookback_frames [expr {int($config(lookback_seconds) * $callbacks_per_sec + 0.5)}]
                        lappend audio_buffer_list $data
                        set audio_buffer_list [lrange $audio_buffer_list end-$lookback_frames end]

                        if {$recognizer eq ""} {
                            set audio_buffer_list {}
                            return
                        }

                        # Rising edge of speech - send lookback buffer
                        if {$speech && !$last_speech_time} {
                            variable last_partial_text
                            variable last_partial_change_ms
                            puts stderr "SEGMENT-START: level=$audiolevel threshold=$config(audio_threshold)"
                            set this_speech_time $timestamp
                            # Reset partial-stability tracking so the new segment
                            # doesn't inherit a stale/zero change timestamp.
                            set last_partial_text ""
                            set last_partial_change_ms [clock milliseconds]
                            foreach chunk $audio_buffer_list {
                                process_chunk $chunk
                            }
                            set last_speech_time $timestamp
                        } elseif {$last_speech_time} {
                            # Ongoing speech - process current chunk
                            variable self_endpoint
                            variable last_partial_text
                            variable last_partial_change_ms
                            set pr [process_chunk $data]
                            set endpoint [dict get $pr endpoint]

                            # Track partial-text stability (for external-endpoint engines)
                            set now_ms [clock milliseconds]
                            if {[dict get $pr partial] ne $last_partial_text} {
                                set last_partial_text [dict get $pr partial]
                                set last_partial_change_ms $now_ms
                            }

                            if {$speech} { set last_speech_time $timestamp }

                            set silence_elapsed [expr {$timestamp - $last_speech_time}]
                            set stable_elapsed [expr {($now_ms - $last_partial_change_ms) / 1000.0}]
                            set partial_stable_seconds [expr {[info exists config(partial_stable_seconds)] ? $config(partial_stable_seconds) : 0.6}]
                            set have_partial [expr {$last_partial_text ne ""}]

                            if {[engine::should_finalize $self_endpoint $endpoint $have_partial \
                                    $silence_elapsed $config(silence_seconds) \
                                    $stable_elapsed $partial_stable_seconds]} {
                                set speech_duration [expr {$last_speech_time - $this_speech_time}]
                                set short [expr {$speech_duration <= $config(min_duration)}]
                                if {$short && !$self_endpoint} {
                                    puts stderr "SEGMENT-SHORT: duration=$speech_duration <= min=$config(min_duration), dropping"
                                    if {[catch {stt::reset $stt_handle} reset_err]} {
                                        puts stderr "Processing worker short-segment reset error: $reset_err"
                                    }
                                    # Reset Silero state at utterance boundary
                                    if {[namespace exists ::vad::silero] && $::vad::silero::initialized} {
                                        ::vad::silero::reset
                                    }
                                    thread::send -async $main_tid [list after idle [list partial_text ""]]
                                } else {
                                    process_final $speech_duration
                                    if {$short} {
                                        puts stderr "SEGMENT-SHORT: duration=$speech_duration <= min=$config(min_duration), clearing"
                                        thread::send -async $main_tid [list after idle [list partial_text ""]]
                                    }
                                    # Decoded audio must not be replayed into the next
                                    # segment. A dropped segment was never decoded, so
                                    # its pre-roll is kept for the next trigger.
                                    set audio_buffer_list {}
                                }

                                set last_speech_time 0
                                set last_partial_text ""
                                if {$storm_logged} {
                                    puts stderr "VAD-STORM-CLEARED"
                                    set storm_logged 0
                                }
                            }
                        }
                    }
                } on error message {
                    puts stderr "processing worker: $message"
                }
            }

            # Feed one chunk to the recognizer. Returns dict {partial <s> endpoint 0|1}.
            proc process_chunk {chunk} {
                variable stt_handle
                variable engine_type
                variable main_tid

                try {
                    set result [stt::process $stt_handle $chunk]
                    set partial [dict get $result partial]
                    if {$partial ne ""} {
                        # Lowercase ALL-CAPS partials for display (vosk/zipformer);
                        # leave the returned dict raw for stability tracking.
                        set disp [expr {$partial eq [string toupper $partial] ? [string tolower $partial] : $partial}]
                        thread::send -async $main_tid [list ::audio::display_partial $disp]
                    }
                    return $result
                } on error {err info} {
                    puts stderr "Processing worker process error: $err"
                    return {partial {} endpoint 0}
                }
            }

            proc process_final {{duration 0}} {
                variable stt_handle
                variable engine_type
                variable main_tid
                variable output_tid

                puts stderr "SEGMENT-END: duration=[format %.1f $duration]s calling final-result"

                try {
                    set start_us [clock microseconds]
                    set final [stt::final $stt_handle]
                    set vosk_ms [expr {([clock microseconds] - $start_us) / 1000.0}]
                    set text [dict get $final text]
                    set conf [dict get $final confidence]

                    if {$text ne ""} {
                        # Forward to output worker (post-processing + typing)
                        thread::send -async $output_tid \
                            [list ::output::worker::submit_final $text $conf $vosk_ms $duration]
                    } else {
                        puts stderr "SEGMENT-END: empty result from recognizer"
                    }

                    # Reset Silero state at utterance boundary
                    if {[namespace exists ::vad::silero] && $::vad::silero::initialized} {
                        ::vad::silero::reset
                    }
                } on error {err info} {
                    puts stderr "Processing worker final error: $err"
                }
            }

            proc set_output_tid {tid} {
                variable output_tid
                set output_tid $tid
            }

            proc set_transcribing {value} {
                variable transcribing
                variable last_speech_time
                variable audio_buffer_list
                variable stt_handle
                variable engine_type
                variable backlog_skip_count

                set transcribing $value
                set backlog_skip_count 0

                if {!$value} {
                    set last_speech_time 0
                    set audio_buffer_list {}
                    seed_floor
                    # Reset Silero state when stopping transcription
                    if {[namespace exists ::vad::silero] && $::vad::silero::initialized} {
                        ::vad::silero::reset
                    }
                    if {$stt_handle ne ""} {
                        catch {stt::reset $stt_handle}
                    }
                }
            }

            proc reset {} {
                variable stt_handle
                variable engine_type
                variable last_speech_time
                variable audio_buffer_list
                variable backlog_skip_count

                set last_speech_time 0
                set audio_buffer_list {}
                set backlog_skip_count 0
                seed_floor

                try {
                    stt::reset $stt_handle
                } on error {err info} {
                    puts stderr "Processing worker reset error: $err"
                }
            }

            proc update_config {key value} {
                variable config
                set config($key) $value
                if {$key eq "audio_threshold"} {
                    seed_floor
                }
                # Propagate threshold to Silero VAD immediately
                if {$key eq "vad_threshold" && [namespace exists ::vad::silero] && $::vad::silero::initialized} {
                    set ::vad::silero::threshold $value
                }
            }

            # Health monitoring: get status and reset counter
            proc get_health_status {} {
                variable last_callback_time
                variable level_change_count

                set status [list \
                    last_callback_time $last_callback_time \
                    level_change_count $level_change_count]

                # Reset counter after check
                set level_change_count 0

                return $status
            }

            proc close {} {
                variable stt_handle
                variable engine_type

                try {
                    stt::destroy $stt_handle
                } on error {err info} {
                    puts stderr "Processing worker close error: $err"
                }
                # Free Silero now: releasing the thread frees it at some later time
                if {[namespace exists ::vad::silero]} { ::vad::silero::cleanup }
            }
        }
    }

    # Called from worker thread to update UI variables
    proc update_ui {audiolevel is_speech threshold {vad_prob -1.0} {storm 0}} {
        set ::audiolevel $audiolevel
        set ::is_speech $is_speech
        set ::audio_threshold $threshold
        set ::vad_prob $vad_prob
        set ::vad_storm $storm
        # One meter for both silence detectors: the label follows vad_engine
        if {[info exists ::config(vad_engine)] && $::config(vad_engine) eq "silero"} {
            set ::vad_meter [expr {$vad_prob < 0 ? "VAD:    ---" : [format "VAD:  %.3f" $vad_prob]}]
        } else {
            set ::vad_meter [format "Thr: %5.2f" $threshold]
        }
    }

    proc stay_idle {message} {
        puts stderr "ERROR: $message"
        set ::transcribing 0
        state_save 0
        return false
    }

    proc fail {message} {
        ::audio::display_error $message
        stay_idle $message
    }

    proc running {} {
        variable processing_worker_name
        expr {!$::engine_loading && [::worker::exists $processing_worker_name]}
    }

    # 1 while a model loads; the status label shows it
    set ::engine_loading 0
    set ::missing_model {}   ;# engine and name of a missing model that the window offers to download
    variable listen 0        ;# start listening once the model is ready
    variable reload 0        ;# the settings changed during a load
    variable load_timer ""

    # Remembers Start or Stop during a load. The saved state holds the request
    # too, because the state file watcher reads it back.
    proc listen_when_ready {value} {
        variable listen [expr {!!$value}]
        state_save $listen
        show_loading
    }

    # Start was pressed while nothing runs: wait for the load, or after a
    # failure try again, looking for newly connected microphones first.
    proc start_when_ready {} {
        if {$::engine_loading} { return [listen_when_ready 1] }
        cleanup
        if {[catch {pa::rescan} err]} { puts stderr "Microphone rescan failed: $err" }
        ::audio::refresh_devices
        initialize 1
    }

    # Stops the engine and loads the one now configured, then listens again if it was listening.
    proc restart {} {
        variable listen
        set resume [expr {$::engine_loading ? $listen : $::transcribing}]
        if {$::transcribing} {
            set ::transcribing 0
            after 100  ;# Give audio callback time to finish
        }
        if {!$::engine_loading} { cleanup }
        initialize $resume
    }

    # Starts loading the configured model on the processing worker and returns.
    # Loading can take minutes, and `loaded` finishes the start. A load cannot be
    # interrupted, so a change of settings during one is applied when it ends.
    # Returns false when the load could not begin.
    proc initialize {{resume 0}} {
        variable engine_name
        variable processing_worker_name
        variable processing_worker_script
        variable reload
        variable load_label
        variable load_started

        if {$::engine_loading} {
            set reload 1
            listen_when_ready $resume
            return true
        }
        set ::missing_model {}
        set engine_name $::config(speech_engine)
        set cfg_key [model_config_key $engine_name]
        if {![is_registered $engine_name] || $cfg_key eq "" || ![info exists ::config($cfg_key)]} {
            return [fail "Unknown engine: $engine_name"]
        }
        set engine_type [get_property $engine_name type]
        set model_path [get_model_path $::config($cfg_key)]
        if {$model_path eq "" || ![file exists $model_path]} {
            if {[::models::download $engine_name $::config($cfg_key)] ne ""} {
                set ::missing_model [list $engine_name $::config($cfg_key)]
                return [stay_idle "$engine_name model $::config($cfg_key) is not installed"]
            }
            return [fail "$engine_name model not found: $model_path"]
        }

        if {$::input_device eq ""} { return [fail [no_microphone]] }

        puts "Loading $engine_name engine (type: $engine_type), model $model_path"
        set load_label [::models::title $::config($cfg_key)]
        set load_started [clock seconds]
        set ::engine_loading 1
        set ::transcribing 0
        listen_when_ready $resume

        ::worker::create $processing_worker_name $processing_worker_script
        set config_dict [array get ::config]
        lappend config_dict audio_chunk_seconds $::audio_chunk_seconds
        lappend config_dict endpointing [get_property $engine_name endpointing]
        lappend config_dict silero_model [::models::silero]
        set init [list ::processing::worker::init [thread::id] $engine_name $engine_type $model_path \
            $::device_sample_rate $::script_dir $config_dict]
        ::worker::send_async $processing_worker_name [string map [list @INIT@ $init @MAIN@ [thread::id]] {
            set code [catch {@INIT@} result]
            thread::send -async @MAIN@ [list ::engine::loaded $code $result]
        }]
        return true
    }

    proc no_microphone {} {
        return "Microphone '$::config(input_device)' was not found. Connect it and press Start, or choose another in Settings"
    }

    proc loading_text {} {
        variable load_label
        variable load_started
        variable listen
        variable reload
        set seconds [expr {[clock seconds] - $load_started}]
        set text "Loading $load_label"
        if {$seconds > 0} { append text ", $seconds s" }
        if {$reload} {
            append text ". Next: [::models::title $::config([model_config_key $::config(speech_engine)])]"
        } elseif {$seconds >= 5} { append text ". The first start takes longer" }
        if {$listen} { append text ". Listening starts when ready" }
        return $text.
    }

    proc show_loading {} {
        variable load_timer
        after cancel $load_timer
        if {!$::engine_loading} return
        ::audio::display_partial [loading_text]
        set load_timer [after 1000 ::engine::show_loading]
    }

    # The processing worker finished loading: start the audio, or show why it failed.
    proc loaded {code result} {
        variable engine_name
        variable audio_worker_name
        variable audio_worker_script
        variable processing_worker_name
        variable load_started
        variable reload
        variable listen

        set ::engine_loading 0
        show_loading
        ::audio::display_partial ""

        if {$reload} {
            set reload 0
            cleanup
            return [initialize $listen]
        }
        if {!$code} {
            if {[dict get $result status] ne "ok"} {
                set code 1
                set result [dict get $result error]
            }
        }
        if {$code} {
            ::worker::destroy $processing_worker_name
            return [fail "$engine_name did not start: $result"]
        }
        puts "$engine_name ready after [expr {[clock seconds] - $load_started}] s"

        ::worker::create $audio_worker_name $audio_worker_script
        ::worker::send $audio_worker_name [list ::audio::worker::init \
            [::worker::tid $processing_worker_name] $::script_dir]
        set audio_response [::worker::send $audio_worker_name [list ::audio::worker::start_audio \
            $::input_device $::device_sample_rate $::device_frames_per_buffer]]
        if {[dict get $audio_response status] ne "ok"} {
            cleanup
            return [fail "Microphone '$::config(input_device)' did not start: [dict get $audio_response message]"]
        }
        puts "✓ Audio capture running (decoupled from processing), $::device_sample_rate Hz"

        set_output_tid [::output::tid]
        start_health_monitoring
        if {$listen} { set ::transcribing 1 }
        return true
    }

    # Set transcribing state on processing worker
    proc set_transcribing {value} {
        variable processing_worker_name
        if {[running]} {
            ::worker::send_async $processing_worker_name [list ::processing::worker::set_transcribing $value]
        }
    }

    # Set output worker thread ID (for pipeline: Processing → Output)
    proc set_output_tid {tid} {
        variable processing_worker_name
        if {[::worker::exists $processing_worker_name]} {
            ::worker::send_async $processing_worker_name [list ::processing::worker::set_output_tid $tid]
        }
    }

    # Reset recognizer
    proc reset {} {
        variable processing_worker_name
        if {[::worker::exists $processing_worker_name]} {
            ::worker::send_async $processing_worker_name {::processing::worker::reset}
        }
    }

    # Propagate config change to processing worker
    proc on_config_change {key value} {
        variable processing_worker_name
        if {[::worker::exists $processing_worker_name]} {
            ::worker::send_async $processing_worker_name [list ::processing::worker::update_config $key $value]
        }
    }

    # Restart audio stream with new device settings
    proc restart_audio {device sample_rate frames_per_buffer} {
        variable audio_worker_name

        if {[::worker::exists $audio_worker_name]} {
            # Stop current stream
            ::worker::send $audio_worker_name {::audio::worker::stop_audio}

            # Start new stream with updated settings
            set response [::worker::send $audio_worker_name [list ::audio::worker::start_audio \
                $device $sample_rate $frames_per_buffer]]

            if {[dict get $response status] ne "ok"} {
                cleanup
                return [fail "Microphone '$::config(input_device)' did not restart: [dict get $response message]"]
            }
            puts "Audio stream restarted with device: $device"
        }
        return true
    }

    # Cleanup
    proc cleanup {} {
        variable engine_name
        variable audio_worker_name
        variable processing_worker_name

        # Stop health monitoring
        stop_health_monitoring

        # A worker that is loading cannot answer; quitting must not wait for it
        if {$engine_name eq "" || $::engine_loading} {
            return
        }

        puts "Cleaning up $engine_name engine..."

        # Stop audio first
        if {[::worker::exists $audio_worker_name]} {
            ::worker::send $audio_worker_name {::audio::worker::close}
            ::worker::destroy $audio_worker_name
        }

        # Then stop processing
        if {[::worker::exists $processing_worker_name]} {
            ::worker::send $processing_worker_name {::processing::worker::close}
            ::worker::destroy $processing_worker_name
        }

        set engine_name ""
        puts "Cleanup complete"
    }

    # Legacy API - recognizer proxy (now returns empty, not needed)
    proc recognizer {} {
        return ""
    }

    # Get current engine name
    proc current {} {
        variable engine_name
        return $engine_name
    }

    # Health monitoring - detect frozen audio streams
    variable health_timer ""
    variable health_check_interval 30000  ;# 30 seconds

    proc start_health_monitoring {} {
        variable health_timer
        variable health_check_interval

        # Cancel any existing timer
        stop_health_monitoring

        # Schedule periodic health check
        set health_timer [after $health_check_interval ::engine::check_stream_health]
    }

    proc stop_health_monitoring {} {
        variable health_timer

        if {$health_timer ne ""} {
            after cancel $health_timer
            set health_timer ""
        }
    }

    # Check if monitors are sleeping (DPMS) - if so, audio freeze is expected
    proc monitors_sleeping {} {
        if {[catch {exec xset q} output]} {
            return 0  ;# Can't determine, assume awake
        }
        # Look for "Monitor is Off" or "Monitor is Standby" or "Monitor is Suspend"
        return [regexp {Monitor is (Off|Standby|Suspend)} $output]
    }

    proc check_stream_health {} {
        variable processing_worker_name
        variable health_timer
        variable health_check_interval

        # Get health status from processing worker
        if {![::worker::exists $processing_worker_name]} {
            set health_timer [after $health_check_interval ::engine::check_stream_health]
            return
        }

        set status [::worker::send $processing_worker_name {::processing::worker::get_health_status}]
        set last_time [dict get $status last_callback_time]
        set change_count [dict get $status level_change_count]

        # Check if stream appears frozen:
        # - More than 30 seconds since last level change
        # - AND fewer than 3 level changes in the check period
        set time_since_change [expr {[clock seconds] - $last_time}]

        if {$last_time > 0 && $time_since_change > 30 && $change_count < 3} {
            # Don't restart if monitors are just sleeping - audio freeze is expected
            if {[monitors_sleeping]} {
                # Silent skip - monitors sleeping, audio freeze is normal
            } else {
                puts stderr "Audio stream appears frozen (${time_since_change}s since change, $change_count changes) - restarting"
                ::audio::restart_audio_stream
            }
        }

        # Schedule next check
        set health_timer [after $health_check_interval ::engine::check_stream_health]
    }
}
