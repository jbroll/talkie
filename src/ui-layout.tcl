#!/usr/bin/env tclsh
#
package require Tk
package require jbr::layout
package require jbr::layoutoption
source [file join [file dirname [file normalize [info script]]] download.tcl]
source [file join [file dirname [file normalize [info script]]] style.tcl]

# UI to App interface is composed of these global variables
#
#

# ::final is the variable containing name of the text widget for results. The
# words being recognized follow its mark "now", see add_line and partial_text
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

array set ::config [config_defaults]

# UI initializaiton and callbacks -----------------------------------

# What the status label shows: 0 idle, 1 transcribing, 2 loading a model
set RunStateLabel { Idle Listening Loading }
set RunStateStyle { Idle.TLabel Listening.TLabel Busy.TLabel }
if {![info exists ::engine_loading]} { set ::engine_loading 0 }
proc update_run_state {args} { set ::run_state [expr {$::engine_loading ? 2 : !!$::transcribing}] }
update_run_state
trace add variable ::transcribing write update_run_state
trace add variable ::engine_loading write update_run_state

# The row that offers a missing model, or shows the download that is running
if {![info exists ::missing_model]} { set ::missing_model {} }
set ::offer_text ""
set ::offer_button ""

set TranscribingButtonLabel { Start Stop }

# Speech detection indicator, and the reading of the detector that Settings shows
set is_speech 0
set SpeechLabel { "" Speech }
set vad_meter "-"

# 1 when a segment is stuck active
set vad_storm 0
set StormLabel { "" "Speech has not ended for a long time. Check the thresholds in Settings, under Detecting speech" }

# Initialize threshold global
set ::audio_threshold 25.0

# The level bar is empty while Talkie does not listen
set level 0
proc show_level {args} { set ::level [expr {$::transcribing ? $::audiolevel : 0}] }
trace add variable ::audiolevel write show_level
trace add variable ::transcribing write show_level

# The model in the settings, and what it runs on
proc show_model_title {args} {
    if {[info commands ::engine::model_config_key] eq ""} return
    set engine $::config(speech_engine)
    set key [::engine::model_config_key $engine]
    if {$key eq ""} return
    set ::model_title [::models::title $::config($key)]
    set device [string map {modelfile device} $key]
    set ::model_line "$::model_title on [expr {[info exists ::config($device)] ? $::config($device) : "CPU"}]"
}

set ::model_line ""
trace add variable ::config write show_model_title
grid [row .w -sticky news {
    -sticky news
    row .top {
        -sticky w
        ttk::label .dot -text \u25cf -style :run_state@RunStateStyle
        ttk::label .state -text :run_state@RunStateLabel -style Head.TLabel -width 9
        ttk::button .go -text :transcribing@TranscribingButtonLabel -style Accent.TButton -width 8
            -command "if {\$::transcribing} { audio::stop_transcription } else { audio::start_transcription }"
        ttk::progressbar .level -variable level -maximum 100 -length 160
        ttk::label .speech -text :is_speech@SpeechLabel -style Dim.TLabel -width 8
        ttk::button .settings -text Settings -style Toolbutton -command config
        ttk::button .about -text About -style Toolbutton -command "namespace inscope ::about show"
    } &
    -rowweight 1
    text ::final -width 72 -height 12 -wrap word -state disabled &
    row .offer { ttk::label .text -text :offer_text  ttk::button .button -text :offer_button -command offer_click } &
    ttk::label .storm -text :vad_storm@StormLabel -style Error.TLabel &
    row .foot {
        ttk::label .model -textvariable model_line -style Dim.TLabel
        ttk::label .microphone -textvariable config(input_device) -style Dim.TLabel
    }
}] -sticky news -padx 14 -pady 14
grid columnconfigure . 0 -weight 1
grid rowconfigure . 0 -weight 1
grid columnconfigure .w 0 -weight 1
grid columnconfigure .w.top 4 -weight 1
grid columnconfigure .w.offer 0 -weight 1
grid columnconfigure .w.foot 0 -weight 1
grid configure {*}[winfo children .w.top] -padx {0 10}
grid .w.top.about -padx 0
grid $::final -pady {12 10}
grid .w.offer .w.storm -pady {0 10}
::style::panel $::final
$::final mark set now end-1c
$::final mark gravity now left
bind . <FocusIn> { if {"%W" eq "."} { ::style::check } }

# Adds a line above the words being recognized
proc add_line {text {tag ""}} {
    $::final configure -state normal
    $::final mark gravity now right
    $::final insert now "[clock format [clock seconds] -format "%H:%M:%S"]   " when "$text\n" $tag
    $::final mark gravity now left
    set extra [expr {int([$::final index now]) - 1001}]
    if {$extra > 0} { $::final delete 1.0 [expr {1 + $extra}].0 }
    $::final configure -state disabled
    $::final see end
}

proc error_text {message} { add_line "ERROR: $message" error }

proc partial_text {text} {
    $::final configure -state normal
    $::final delete now end-1c
    $::final insert end-1c $text now
    $::final configure -state disabled
    $::final see end
}

proc show_storm {args} {
    if {$::vad_storm} { grid .w.storm } else { grid remove .w.storm }
}
show_storm
trace add variable ::vad_storm write show_storm

proc show_offer {args} {
    lassign $::missing_model engine name
    if {$::download::active ne ""} {
        set ::offer_text $::download::progress
        set ::offer_button Cancel
    } elseif {$name ne ""} {
        set size [::models::megabytes [dict get [::models::download $engine $name] size]]
        set ::offer_text "[::models::title $name] is not installed. Size: $size"
        set ::offer_button Download
    } else {
        grid remove .w.offer
        return
    }
    .w.offer.button configure -image [expr {$::offer_button eq "Download" ? "download_icon" : ""}]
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
    if {[selected_model $engine] eq $selected} {
        set ::config([::engine::model_config_key $engine]) $name
    } else {
        add_line "[::models::title $name] is downloaded. Choose it in Settings"
    }
}

# The Settings window, one page per tab. A row is a label and what follows it.
proc build_config_spec {} {
    set engine $::config(speech_engine)
    set key [::engine::model_config_key $engine]
    set prefix [string map {_modelfile ""} $key]

    set speech [settings_choice_row Engine speech_engine speech_engines]
    if {$key ne ""} {
        lappend speech ttk::label -text Model  ttk::menubutton .model -textvariable model_title - &
    }
    if {[info exists ::config(${prefix}_device)]} {
        if {$engine eq "whisper-cpp"} { refresh_whispercpp_devices }
        lappend speech {*}[settings_choice_row Device ${prefix}_device ${prefix}_devices]
    }
    if {[info exists ::config(${prefix}_num_threads)]} {
        lappend speech {*}[settings_number_row Threads ${prefix}_num_threads 1 16 1]
    }
    lappend speech {*}[settings_number_row Confidence confidence_threshold 0 200 1]
    lappend speech {*}[settings_number_row "Typing delay (ms)" typing_delay_ms 0 100 1]

    set microphone [settings_choice_row Microphone input_device input_devices]
    lappend microphone ttk::label -text Level  ttk::progressbar -variable level -maximum 100 - &

    set silero [expr {$::config(vad_engine) eq "silero"}]
    set detecting [settings_choice_row Detector vad_engine vad_engines]
    if {$silero} {
        lappend detecting {*}[settings_choice_row Device vad_device vad_devices]
        lappend detecting ttk::label -text "Likelihood now"  ttk::label -textvariable vad_meter - &
        lappend detecting {*}[settings_number_row "Speech starts at" vad_threshold 0 1 0.05]
        lappend detecting {*}[settings_number_row "Speech ends at" vad_end_threshold 0 1 0.05]
    } else {
        lappend detecting ttk::label -text "Level now"  ttk::label -textvariable vad_meter - &
    }
    lappend detecting {*}[settings_number_row "Audio threshold" audio_threshold 1 100 1]
    if {!$silero} { lappend detecting x ttk::button -text Calibrate -command calibrate_audio_threshold -sticky w & }
    lappend detecting {*}[settings_number_row "Lookback (s)" lookback_seconds 0 3 0.1]
    lappend detecting {*}[settings_number_row "Silence (s)" silence_seconds 0 3 0.1]
    lappend detecting {*}[settings_number_row "Shortest speech (s)" min_duration 0 1 0.01]

    # The space keeps layout from taking -sticky as an option of the page
    return [list notebook .tabs [list \
        page .speech Speech " -sticky ew $speech" \
        page .microphone Microphone " -sticky ew $microphone" \
        page .detecting "Detecting speech" " -sticky ew $detecting"]]
}

proc settings_choice_row {label key list} {
    list ttk::label -text $label  settings_choice .$key -key $key -list $list - &
}

proc settings_number_row {label key from to step} {
    list ttk::label -text $label  settings_slider .$key -key $key -from $from -to $to -step $step \
        ttk::label -textvariable config($key) -width 6 -anchor e &
}

proc settings_choice {w args} {
    ttk::menubutton $w -textvariable config([dict get $args -key]) -menu $w.menu
    menu $w.menu -tearoff 0 -postcommand [list settings_choices $w.menu [dict get $args -key] [dict get $args -list]]
    return $w
}

proc settings_choices {menu key list} {
    $menu delete 0 end
    foreach value [set ::$list] { $menu add radiobutton -label $value -value $value -variable config($key) }
}

# A Ttk scale has no steps, so its value is rounded here
proc settings_slider {w args} {
    dict with args {
        ttk::scale $w -from ${-from} -to ${-to} -length 200 -value $::config(${-key}) \
            -command [list settings_slide ${-key} ${-step}]
        set show [list settings_slider_show $w ${-key}]
        trace add variable ::config(${-key}) write $show
        bind $w <Destroy> [list trace remove variable ::config(${-key}) write $show]
        # Ttk's own steps are 1, more than the whole range of some settings
        bind $w <Button-1> {ttk::scale::Jump %W %x %y; focus %W; break}
        foreach {event delta} [list <<PrevChar>> -${-step} <<NextChar>> ${-step} <<PrevLine>> -${-step} <<NextLine>> ${-step}] {
            bind $w $event "%W set \[expr {\[%W get\] + $delta}\]; break"
        }
    }
    return $w
}

proc settings_slide {key step value} {
    set decimals [string length [lindex [split $step .] 1]]
    set value [format %.${decimals}f [expr {round($value / $step) * $step}]]
    if {$value != $::config($key)} { set ::config($key) $value }
}

proc settings_slider_show {w key args} { $w configure -value $::config($key) }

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

# Rebuild the Settings window when engine changes (if it is open)
proc config_dialog_refresh {args} {
    if {[winfo exists .dlg]} {
        # Dialog is open, rebuild it with engine-specific controls
        # Wait for engine swap to complete (100ms for audio stop + engine init)
        after 200 {
            if {[winfo exists .dlg]} {
                set tab [.dlg.x.tabs index current]
                destroy .dlg
                config
                .dlg.x.tabs select $tab
            }
        }
    }
}

# Lists the engine's models by family and size. An icon marks the ones to
# download. The saved setting stays a plain name.
proc settings_models {menu} {
    set engine $::config(speech_engine)
    set key [::engine::model_config_key $engine]
    set names [set ::[string map {modelfile model_files} $key]]
    set dir [::engine::get_property $engine model_dir]
    set rows [lmap name $names { list $name [model_size [::models::path $dir $name]] }]
    foreach model [::models::downloadable $engine] {
        if {[dict get $model name] ni $names} { lappend rows [list [dict get $model name] [dict get $model size]] }
    }
    $menu delete 0 end
    foreach row [sort_by_family $rows] {
        lassign $row name size
        if {$name in $names} {
            $menu add radiobutton -label [model_label $name $size] -value $name -variable config($key)
        } else {
            $menu add command -label [model_label $name $size] -image download_icon -compound left \
                -command [list download_model $engine $name]
        }
    }
}

proc config {} {
    if {[winfo exists .dlg]} {
        raise .dlg
        return
    }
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

    toplevel .dlg
    wm withdraw .dlg
    wm title .dlg "Talkie Settings"
    grid [row .dlg.x -sticky news [build_config_spec]] -sticky news -padx 14 -pady 14
    grid columnconfigure .dlg 0 -weight 1
    foreach page [winfo children .dlg.x.tabs] {
        grid columnconfigure $page 1 -weight 1
        $page configure -padx 14 -pady 14
        grid configure {*}[winfo children $page] -padx {0 12} -pady 6
    }
    if {[winfo exists .dlg.x.tabs.speech.model]} {
        set menu .dlg.x.tabs.speech.model.menu
        .dlg.x.tabs.speech.model configure -menu $menu
        menu $menu -tearoff 0 -postcommand [list settings_models $menu]
    }
    bind .dlg <FocusIn> { if {"%W" eq ".dlg"} { ::style::check } }
    ::tk::PlaceWindow .dlg widget .
    config_dialog_geometry
    focus -force .dlg
}

# Keep the Settings window where the user last put it. The position is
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
