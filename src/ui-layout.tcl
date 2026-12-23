#!/usr/bin/env tclsh
#
package require Tk
package require jbr::layout
package require jbr::layoutoption
package require jbr::layoutdialog
package require jbr::layoutoptmenu
source [file join [file dirname [file normalize [info script]]] download.tcl]

proc bgerror { args } {
    print {*}$args
}

# UI to App interface is composed of these global variables
#
#

# ::partial is the variable containing name of the partial result text widget
# ::final   is the variable containing name of the final result text widget
#
# proc quit is expected to clean up and exit the app.
#
# The app supplies a list of string names for the available input devices for
# the user to select from in the global ::input_devices
#
# The app supplies a list of string root file names for the available model
# files for the user to select from in the global ::model_files.  Model files
# should be found in $script_dir/../models/vosk.
#
# Transcription state and user feedback.  The App should trace ::transcriptoin to
# monitor state and set ::audiolevel and ::confidence to provide user feedback.
 
set transcribing 0
set audiolevel   0
set buffer_health 0
set buffer_overflows 0
set vad_prob -1.0

# Available speech engines (derived from registry when loaded; default for early UI)
set ::speech_engines {vosk sherpa-onnx whisper-ov whisper-cpp}
if {[info commands ::engine::list_engines] ne ""} {
    set ::speech_engines [::engine::list_engines]
}

# Available VAD engines and devices
set ::vad_engines {threshold silero}
set ::vad_devices {CPU NPU}

# Available whisper-ov devices
set ::whisperov_devices {CPU NPU GPU}

# The CPU and each GPU by name, read from the drivers when Settings opens
set ::whispercpp_devices {CPU}
proc refresh_whispercpp_devices {} {
    set lib [file join $::script_dir whispercpp lib whispercpp]
    if {$lib ni $::auto_path} { lappend ::auto_path $lib }
    if {[catch { package require whispercpp; set ::whispercpp_devices [whispercpp::devices] } err]} {
        puts stderr "ERROR: cannot list whisper-cpp devices: $err"
    }
}

# The global configuration array with the defaults
#
array set ::config {
    speech_engine             sherpa-onnx
    input_device              default
    confidence_threshold      100
    lookback_seconds          0.5
    silence_seconds           0.3
    min_duration              0.30
    audio_threshold           25.0
    typing_delay_ms           5
    vosk_modelfile            vosk-model-en-us-0.22-lgraph
    sherpa_num_threads        4
    sherpa_modelfile          sherpa-onnx-nemo-parakeet_tdt_ctc_110m-en-36000-int8
    whisperov_modelfile       whisper-base.en-int8-ov
    whisperov_device          CPU
    whisperov_lib             {}
    whispercpp_modelfile      ggml-parakeet-tdt-0.6b-v3-q8_0.bin
    whispercpp_device         CPU
    whispercpp_num_threads    4
    vad_engine                threshold
    vad_device                CPU
    vad_threshold             0.5
    vad_end_threshold         0.35
    vad_storm_seconds         30
    phrases                   {}
}

# UI initializaiton and callbacks -----------------------------------

proc audiolevel { value } { return [format "Audio: %7.2f" $value] }
proc vad_meter_label { value } { return $value }
proc health_label { value } {
    upvar ::buffer_overflows overflows
    if {$value == 0} { return "OK" }
    if {$value == 1} { return "Warn:$overflows" }
    return "DROP:$overflows"
}

# Health status colors: 0=good (green), 1=warning (yellow), 2=critical (red)
set HealthColors { { 0 1 2 } { lightgreen yellow #FF6B6B } }

# What the status label shows: 0 idle, 1 transcribing, 2 loading a model
set RunStateLabel { Idle Transcribing Loading }
set RunStateColor { pink lightgreen khaki }
if {![info exists ::engine_loading]} { set ::engine_loading 0 }
proc update_run_state {args} { set ::run_state [expr {$::engine_loading ? 2 : !!$::transcribing}] }
update_run_state
trace add variable ::transcribing write update_run_state
trace add variable ::engine_loading write update_run_state

# The row that offers a missing model, or shows the download that is running
if {![info exists ::missing_model]} { set ::missing_model {} }
set ::offer_text ""
set ::offer_button ""
image create photo download_icon -format [list svg -scaletoheight [font metrics TkDefaultFont -linespace]] -data {
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16" fill="none" stroke="black" stroke-width="1.8">
    <path d="M8 1.5V10.5M4 6.8L8 10.8L12 6.8M2 10.5V14.2H14V10.5"/></svg>
}

set TranscribingButtonLabel { Start "Stop " }

# Speech detection indicator
set is_speech 0
set SpeechStatusColor { lightblue #40C040 }
set vad_meter "Thr: 25.00"

# VAD storm indicator: 0 calm (blank), 1 segment stuck active (red STORM)
set vad_storm 0
set StormColors { gray #FF6B6B }
proc vad_storm_label { value } {
    if {!$value} { return "" }
    return "STORM"
}

# Initialize threshold global
set ::audio_threshold 25.0

# AudioRanges: below threshold (pink), near threshold (lightblue), above threshold (green)
set AudioRanges { { 0 25.0 50.0 100.0 }
                  { pink lightblue lightgreen #40C040 } }

proc toggle { x } {
    set $x [expr { ![set $x] }]
}
grid [row .w -sticky news {
    # Global options
    #
    -sticky news
    -label.pady 12

    @ Transcribing -text :run_state@RunStateLabel  -bg :run_state@RunStateColor -width 15
    ! Start        -text :transcribing@TranscribingButtonLabel -command "if {\$::transcribing} { audio::stop_transcription } else { audio::start_transcription }"         -width 15
    @ Audio: -text :audiolevel!audiolevel -bg :audiolevel&AudioRanges   -width 13
    @ "" -text :vad_meter!vad_meter_label -bg :is_speech@SpeechStatusColor -width 11
    @ Buf:   -text :buffer_health!health_label -bg :buffer_health&HealthColors -width 13
    @ "" -text :vad_storm!vad_storm_label -bg :vad_storm@StormColors -width 7
    ! Config -command config
    ! About -command "namespace inscope ::about show"
    ! Quit -command quit                              &
    text ::final   -width 60 -height 10 - - - - - - - - &
    text ::partial -width 60 -height  2 - - - - - - - - &
    row .offer { @ "" -text :offer_text  ! "" -text :offer_button -command offer_click } - - - - - - - -
 }] -sticky news

proc show_offer {args} {
    lassign $::missing_model engine name
    if {$::download::active ne ""} {
        set ::offer_text $::download::progress
        set ::offer_button Cancel
    } elseif {$name ne ""} {
        set size [::models::megabytes [dict get [::models::download $engine $name] size]]
        set ::offer_text "$name is not installed. Size: $size"
        set ::offer_button Download
    } else {
        grid remove .w.offer
        return
    }
    [lindex [winfo children .w.offer] end] configure -image [expr {$::offer_button eq "Download" ? "download_icon" : ""}]
    grid .w.offer
}
show_offer
trace add variable ::missing_model write show_offer
trace add variable ::download::active write show_offer
trace add variable ::download::progress write show_offer

proc offer_click {} {
    if {$::download::active ne ""} { ::download::cancel } else { download_model {*}$::missing_model }
}

proc download_model {engine name} {
    ::download::start $engine $name [list download_finished $engine $name [selected_model $engine]]
}

proc selected_model {engine} {
    list $::config(speech_engine) $::config([::engine::model_config_key $engine])
}

# Loads the model through the setting's trace, unless another was chosen meanwhile
proc download_finished {engine name selected} {
    config_refresh_models
    config_model_menu_labels
    if {[selected_model $engine] eq $selected} {
        set ::config([::engine::model_config_key $engine]) $name
    } else {
        note_text "$name is downloaded. Choose it in Settings"
    }
}

# Build config dialog spec based on current engine
proc build_config_spec {} {
    set config_spec [list \
        -label.pady 6 \
        -scale.length 200 \
        -scale.showvalue false \
        -scale.orient horizontal \
        -scale.width 20 \
    ]

    # Engine selection (hot-swap)
    lappend config_spec @ "Speech Engine" x ? config(speech_engine) -listvariable speech_engines &
    lappend config_spec @ "" - &

    # Common options
    lappend config_spec @ "Input Device" x ? config(input_device) -listvariable input_devices &
    lappend config_spec @ "Confidence" @ :config(confidence_threshold) -width 10 <--> config(confidence_threshold) -from 0 -to 200 &
    lappend config_spec @ "Lookback" @ :config(lookback_seconds) -width 10 <--> config(lookback_seconds) -from 0 -to 3 -resolution 0.1 &
    lappend config_spec @ "Silence" @ :config(silence_seconds) -width 10 <--> config(silence_seconds) -from 0 -to 3 -resolution 0.1 &
    lappend config_spec @ "Min Duration" @ :config(min_duration) -width 10 <--> config(min_duration) -from 0 -to 1 -resolution 0.01 &
    lappend config_spec @ "Typing Delay (ms)" @ :config(typing_delay_ms) -width 10 <--> config(typing_delay_ms) -from 0 -to 100 &
    lappend config_spec @ "" - &

    # Engine-specific options
    if {$::config(speech_engine) eq "vosk"} {
        lappend config_spec @ "Model" x ? config(vosk_modelfile) -listvariable vosk_model_files &
    } elseif {$::config(speech_engine) eq "sherpa-onnx"} {
        lappend config_spec @ "Threads" @ :config(sherpa_num_threads) -width 10 <--> config(sherpa_num_threads) -from 1 -to 16 &
        lappend config_spec @ "Model" x ? config(sherpa_modelfile) -listvariable sherpa_model_files &
    } elseif {$::config(speech_engine) eq "whisper-ov"} {
        lappend config_spec @ "Model" x ? config(whisperov_modelfile) -listvariable whisperov_model_files &
        lappend config_spec @ "Device" x ? config(whisperov_device) -listvariable whisperov_devices &
    } elseif {$::config(speech_engine) eq "whisper-cpp"} {
        refresh_whispercpp_devices
        lappend config_spec @ "Threads" @ :config(whispercpp_num_threads) -width 10 <--> config(whispercpp_num_threads) -from 1 -to 16 &
        lappend config_spec @ "Model" x ? config(whispercpp_modelfile) -listvariable whispercpp_model_files &
        lappend config_spec @ "Device" x ? config(whispercpp_device) -listvariable whispercpp_devices &
    } else {
        # Generic fallback for future registry engines: Model dropdown only.
        if {[info commands ::engine::model_config_key] ne ""} {
            set _cfg [::engine::model_config_key $::config(speech_engine)]
        } else {
            set _cfg ""
        }
        if {$_cfg ne ""} {
            set _var [string map {modelfile model_files} $_cfg]
            if {![info exists ::$_var]} { set ::$_var {} }
            lappend config_spec @ "Model" x ? config($_cfg) -listvariable $_var &
        }
    }

    lappend config_spec @ "" - &

    # Threshold options
    lappend config_spec @ "Audio Threshold" @ :config(audio_threshold) -width 10 <--> config(audio_threshold) -from 1.0 -to 100.0 -resolution 1.0 &
    if {[info exists ::config(vad_engine)] && $::config(vad_engine) eq "threshold"} {
        lappend config_spec ! Calibrate -command calibrate_audio_threshold -width 12 &
    }

    # VAD Engine options
    lappend config_spec @ "" - &
    lappend config_spec @ "VAD Engine" x ? config(vad_engine) -listvariable vad_engines &
    if {[info exists ::config(vad_engine)] && $::config(vad_engine) eq "silero"} {
        lappend config_spec @ "VAD Device" x ? config(vad_device) -listvariable vad_devices &
        lappend config_spec @ "VAD Start Threshold" @ :config(vad_threshold) -width 10 \
            <--> config(vad_threshold) -from 0.0 -to 1.0 -resolution 0.05 &
        lappend config_spec @ "VAD End Threshold" @ :config(vad_end_threshold) -width 10 \
            <--> config(vad_end_threshold) -from 0.0 -to 1.0 -resolution 0.05
    }

    return $config_spec
}

proc calibrate_audio_threshold {} {
    if {[info exists ::calibrating] && $::calibrating} {
        tk_messageBox -type ok -icon info -title Calibrate -message "Calibration is already running."
        return
    }
    set ::calibrating 1
    set was_transcribing [expr {[info exists ::transcribing] ? $::transcribing : 0}]
    try {
        if {$was_transcribing} {
            set ::transcribing false
            after 100
        }
        if {[catch {package require pa} err] || [catch {package require audio} err]} {
            tk_messageBox -type ok -icon error -title Calibrate -message "Microphone access unavailable: $err"
            return
        }
        lassign [::calibrate::pick_device $::config(input_device)] device rate
        if {$device eq ""} {
            tk_messageBox -type ok -icon error -title Calibrate -message "Microphone '$::config(input_device)' was not found."
            return
        }
        set frames [expr {int($rate * 0.025)}]
        tk_messageBox -type ok -icon info -title Calibrate -message "Keep quiet: recording 3s of room silence."
        if {[catch {set noise [::calibrate::capture $device $rate $frames 3.0]} err]} {
            tk_messageBox -type ok -icon error -title Calibrate -message "Capture failed: $err"
            return
        }
        tk_messageBox -type ok -icon info -title Calibrate -message "Read aloud for 5s after pressing OK."
        if {[catch {set speech [::calibrate::capture $device $rate $frames 5.0]} err]} {
            tk_messageBox -type ok -icon error -title Calibrate -message "Capture failed: $err"
            return
        }
        set r [calibrate_apply_threshold $noise $speech \
            [expr {int(3.0 * $rate / $frames)}] [expr {int(5.0 * $rate / $frames)}]]
        if {[dict get $r ok]} {
            tk_messageBox -type ok -icon info -title Calibrate -message \
                [format "audio_threshold set to %.2f" [dict get [dict get $r result] threshold]]
        } else {
            tk_messageBox -type ok -icon warning -title Calibrate -message \
                "[dict get $r reason]. Recommendation: use Silero VAD."
        }
    } finally {
        if {$was_transcribing} {
            set ::transcribing true
        }
        set ::calibrating 0
    }
}

# Rebuild config dialog when engine changes (if dialog is open)
proc config_dialog_refresh {args} {
    if {[winfo exists .dlg]} {
        # Dialog is open, rebuild it with engine-specific controls
        # Wait for engine swap to complete (100ms for audio stop + engine init)
        after 200 {
            if {[winfo exists .dlg]} {
                destroy .dlg
                config
            }
        }
    }
}

proc config_model_menubuttons {w} {
    set out {}
    foreach c [winfo children $w] {
        if {[winfo class $c] eq "Menubutton"} { lappend out $c }
        lappend out {*}[config_model_menubuttons $c]
    }
    return $out
}

# Lists the engine's installed models, whisper-ov's with their sizes, then the
# ones to download. The saved setting stays a plain name.
proc config_model_menu_labels {} {
    if {![winfo exists .dlg]} return
    set engine $::config(speech_engine)
    set key [::engine::model_config_key $engine]
    if {$key eq ""} return
    set names [set ::[string map {modelfile model_files} $key]]
    set labels [expr {$engine eq "whisper-ov" ? $::whisperov_model_labels : $names}]
    foreach w [config_model_menubuttons .dlg] {
        if {[set ::${w}(varName)] ne "config($key)"} continue
        set menu [optmenu:list $w $labels $names]
        foreach model [::models::downloadable $engine] {
            set name [dict get $model name]
            if {$name in $names} continue
            $menu add command -label "$name ([::models::megabytes [dict get $model size]])" \
                -image download_icon -compound left \
                -command [list download_model $engine $name]
        }
    }
}

proc config {} {
    # Refresh what the dialog shows from disk every time it opens:
    #   - config_reload picks up external edits to talkie.conf (e.g.
    #     build-custom-vosk.sh --switch writing a new vosk_modelfile).
    #   - config_refresh_models re-scans models/vosk + models/sherpa-onnx +
    #     models/whisper-ov so newly-added model dirs appear without a restart.
    config_reload
    config_refresh_models

    # Set up trace to rebuild dialog when engine or VAD engine changes
    if {![info exists ::config_dialog_trace_set]} {
        trace add variable ::config(speech_engine) write config_dialog_refresh
        trace add variable ::config(vad_engine) write config_dialog_refresh
        set ::config_dialog_trace_set 1
    }

    set config_spec [build_config_spec]
    layout-dialog-show .dlg "Talkie Configuration" $config_spec
    config_dialog_geometry
    config_model_menu_labels
}

# Keep the Configuration dialog where the user last put it. The position is
# cached on every move and written to config once, when the dialog closes,
# so dragging never triggers a disk write.
proc config_dialog_geometry {} {
    if {[info exists ::config(dialog_x)] && [info exists ::config(dialog_y)]} {
        wm geometry .dlg "+$::config(dialog_x)+$::config(dialog_y)"
    }
    bind .dlg <Configure> {
        if {"%W" eq ".dlg"} {
            set ::dialog_xy [list [winfo rootx .dlg] [winfo rooty .dlg]]
        }
    }
    bind .dlg <Destroy> {
        if {"%W" eq ".dlg" && [info exists ::dialog_xy]} {
            lassign $::dialog_xy x y
            if {![info exists ::config(dialog_x)] || $::config(dialog_x) != $x
                || $::config(dialog_y) != $y} {
                set ::config(dialog_x) $x
                set ::config(dialog_y) $y
            }
        }
    }
}

# Apply window positioning after UI is created
#
after idle {
    if {[info exists ::config(window_x)] && [info exists ::config(window_y)]} {
        wm geometry . "+$::config(window_x)+$::config(window_y)"
    }

    # Set up window position tracking
    bind . <Configure> {
        if {"%W" eq "."} {
            set geom [wm geometry .]
            if {[regexp {^\d+x\d+\+(-?\d+)\+(-?\d+)$} $geom -> x y]} {
                set ::config(window_x) $x
                set ::config(window_y) $y
            }
        }
    }
}
