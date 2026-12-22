source [file join [file dirname [info script]] input_device.tcl]

proc ::tcl::mathfunc::clip {min val max} {
    expr {($val < $min) ? $min : (($val > $max) ? $max : $val)}
}

namespace eval ::audio {
    # Note: Audio stream is now managed by engine worker thread (engine.tcl)
    # This module handles transcription state and device enumeration
    # Final results arrive from the output worker; partials displayed directly

    # Display partial result from engine (real-time display during speech)
    proc display_partial {text} {
        partial_text $text
    }

    proc display_error {message} {
        after idle [list error_text $message]
    }

    # Display final result from output worker (UI notification callback)
    proc display_final {text conf vosk_ms {duration 0}} {
        set ::confidence $conf
        after idle [list final_text $text $conf $vosk_ms $duration]
        after idle [partial_text ""]
    }

    # Format helpers for final-result display (pure; tested in final_format.test)
    proc final_log_line {text confidence duration} {
        if {$duration > 0} {
            return "FINAL: ($confidence) ([format %.1f $duration]s) $text"
        }
        return "FINAL: ($confidence) $text"
    }

    proc final_timing_str {duration} {
        if {$duration <= 0} { return "" }
        return " \[[format %.1f $duration]s\]"
    }

    proc start_transcription {} {
        if {![::engine::running]} { return [::engine::start_when_ready] }
        ::engine::set_transcribing 1
        ::output::reset_textproc

        set ::transcribing 1
        state_save $::transcribing
        return true
    }

    proc stop_transcription {} {
        set ::transcribing 0
        state_save $::transcribing

        ::engine::set_transcribing 0
    }

    proc toggle_transcription {} {
        set ::transcribing [expr {!$::transcribing}]
        state_save $::transcribing

        ::engine::set_transcribing $::transcribing
        return $::transcribing
    }

    proc initialize {} {
        # Initialize global health variables (for UI compatibility)
        set ::buffer_health 0
        set ::buffer_overflows 0

        ::engine::initialize [state_load]
    }

    # Reopens the microphone. The recognizer is created for one sample rate, so a new rate restarts it too.
    proc restart_audio_stream {} {
        set rate $::device_sample_rate
        refresh_devices
        if {$::input_device ne "" && $::device_sample_rate == $rate
                && ($::engine_loading || [::engine::running])} {
            ::engine::restart_audio $::input_device $rate $::device_frames_per_buffer
        } else {
            ::engine::restart
        }
    }

    # Sets ::input_device to the configured microphone, or to "" when it is not there.
    proc refresh_devices {} {
        set devices [pa::list_devices]
        set names [lmap d $devices { if {[dict get $d maxInputChannels] <= 0} continue; dict get $d name }]
        catch {set ::input_devices $names}  ;# trace may reference dead widget
        set device [match_input $::config(input_device) $devices]
        set ::input_device [dict getdef $device name ""]
        set ::device_sample_rate [dict getdef $device defaultSampleRate 16000]

        # ~25ms of audio: smaller chunks give a faster response to speech
        set ::audio_chunk_seconds 0.025
        set ::device_frames_per_buffer [expr {int($::device_sample_rate * $::audio_chunk_seconds)}]
    }
}
