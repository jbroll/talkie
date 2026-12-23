#!/usr/bin/env tclsh
# talkie.tcl - Tcl version of Talkie

# On stderr and in the window once it is there, instead of Tk's dialog
proc bgerror {message} {
    puts stderr "Background error: $message"
    puts stderr $::errorInfo
    if {[info commands ::error_text] ne ""} { error_text $message }
}

# Single instance enforcement
proc check_single_instance {} {
    set port 47823  ;# Unique port for talkie

    # Try to connect to existing instance
    if {![catch {socket localhost $port} sock]} {
        puts $sock "raise"
        flush $sock
        close $sock
        puts stderr "Talkie is already running. Its window was raised"
        exit 0
    }

    # No existing instance - become the server
    socket -server handle_instance_request -myaddr localhost $port
}

proc handle_instance_request {sock addr port} {
    if {[gets $sock line] >= 0 && $line eq "raise"} {
        wm deiconify .
        raise .
        focus -force .
    }
    close $sock
}

set script_dir [file dirname [file normalize [info script]]]
if {[info exists ::env(TALKIE_KIT_ID)]} {
    set ::kit_id $::env(TALKIE_KIT_ID)
    unset ::env(TALKIE_KIT_ID)
    set ::package_paths [list [file join [file dirname $script_dir] lib]]
    # A package installed on the machine must not stand in for one of the kit's
    set auto_path [list $::tcl_library]
    ::tcl::tm::path remove {*}[::tcl::tm::path list]
} else {
    set ::package_paths [list $::env(HOME)/.local/lib/tcllib2.0 \
        $::env(HOME)/pkg/install/lib/thread3.0.5 $::env(HOME)/lib/tcl8/site-tcl]
}
lappend auto_path {*}$::package_paths
::tcl::tm::path add {*}$::package_paths

source [file join $script_dir commands.tcl]
set status [::commands::run $argv]
if {$status ne ""} { exit $status }

check_single_instance

try {
    package require Tk
} on error {message options} {
    if {![string match "no display name*" $message] && ![string match "couldn't connect to display*" $message]} {
        return -options $options $message
    }
    puts stderr "Talkie needs an X display"
    exit 1
}
package require json
package require Ttk
package require jbr::unix
package require jbr::filewatch

tk appname Talkie
wm title . Talkie
wm client . [info hostname]
wm command . [list [info nameofexecutable] {*}[expr {[info exists ::kit_id] ? "" : $::argv0}] {*}$::argv]
wm protocol . WM_DELETE_WINDOW quit

lappend auto_path [file join $script_dir pa lib pa]
lappend auto_path [file join $script_dir audio lib audio]

package require pa
package require audio

# Global state - using integer values to match ui-layout.tcl interface
set ::transcribing 0
set ::audiolevel 0
set ::confidence 0
set ::buffer_health 0
set ::buffer_overflows 0
set ::vad_prob -1.0
set ::vad_storm 0
set ::vad_meter "Thr: 25.00"

proc quit {} {
    try { ::download::cancel } on error message { puts stderr "Cannot stop the download: $message" }
    try { ::output::cleanup } on error message {}
    try { ::engine::cleanup } on error message {}
    try { pa::terminate } on error message {}
    # exit unloads libraries, and OpenVINO crashes if it is still loading a model
    if {$::engine_loading} { exec kill [pid] }
    exit
}

# Load config first to know which engine to use
source [file join $script_dir config.tcl]
source [file join $script_dir ui-layout.tcl]
source [file join $script_dir phrases.tcl]
source [file join $script_dir about.tcl]

# Early load to get speech_engine setting
config_load

phrases_init

# Load the configured speech engine dynamically
if {![info exists ::config(speech_engine)]} {
    set ::config(speech_engine) "sherpa-onnx"
}

# Feedback logging (must load before output.tcl)
source [file join $script_dir feedback.tcl]
::feedback::init

# Load engine abstraction layer
source [file join $script_dir engine.tcl]
source [file join $script_dir output.tcl]
source [file join $script_dir audio.tcl]

# Calibration math + mic capture (also used by tools/calibrate-vad.tcl)
source [file join [file dirname $::script_dir] tools calibrate-vad.tcl]

proc get_model_path {modelfile} {
    # Generic model path lookup - delegates to engine.tcl registry model_dir

    set model_dir [::engine::get_property $::config(speech_engine) model_dir]
    if {$model_dir eq ""} {
        return ""
    }

    return [::models::path $model_dir $modelfile]
}


set ::final_text_count 0

proc final_text {text confidence {vosk_ms 0} {duration 0}} {
    set final_text_lines [$::final cget -height]

    set timestamp [clock format [clock seconds] -format "%H:%M:%S"]
    puts stderr [::audio::final_log_line $text $confidence $duration]

    if {$::final_text_count >= $final_text_lines } {
        $::final delete 1.0 2.0
    } else {
        incr ::final_text_count
    }

    # Timing string carries the utterance duration (decode ms retired)
    set timing_str [::audio::final_timing_str $duration]

    $::final config -state normal
    $::final insert end "$timestamp " "timestamp"
    $::final insert end "([format "%.0f" $confidence])$timing_str: $text\n"
    $::final see end
    $::final config -state disabled
}

proc error_text {message} {
    $::final tag configure error -foreground #C00000
    note_text "ERROR: $message" error
}

proc note_text {message {tag ""}} {
    $::final config -state normal
    $::final insert end "[clock format [clock seconds] -format "%H:%M:%S"] $message\n" $tag
    $::final see end
    $::final config -state disabled
}

proc partial_text {text} {
    $::partial config -state normal
    $::partial delete 1.0 end
    $::partial insert end $text
    $::partial config -state disabled
}

after idle {
    after 100 {
        set frame [wm frame .]
        if {$frame ne "0x0" && [auto_execok xprop] ne ""} {
            exec xprop -id $frame -f _NET_WM_PID 32c -set _NET_WM_PID [pid]
        }
    }
}

config_init

puts "✓ Talkie Tcl Edition"

