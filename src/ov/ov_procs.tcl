# ov_procs.tcl - runtime Tcl helpers bundled with the ov package.

# Detect an OpenVINO IR Whisper model directory by its encoder file.
proc ov::detect_whisper_dir {dir} {
    return [expr {[file exists [file join $dir openvino_encoder_model.xml]]}]
}

# Create a Whisper recognizer handle for an OpenVINO IR model directory.
# Takes the options of ov::create_whisper_recognizer, which checks them.
proc ov::create_whisper {args} {
    # An option without its value: anything appended would become the value.
    if {[llength $args] % 2} { tailcall ov::create_whisper_recognizer {*}$args }
    set o [dict merge {-path "" -language en} $args]
    set language [dict get $o -language]
    # English-only models have no language/task tokens: omit them (empty =
    # no kwarg). Applies to OpenAI .en and distil .en model dirs.
    if {$language eq "en" && [string match "*.en-*" [file tail [dict get $o -path]]]} {
        lappend args -language {} -task {}
    } elseif {$language ne "" && ![string match "<|*|>" $language]} {
        # Generation wants the token form (<|en|>); accept the plain code too.
        lappend args -language "<|$language|>"
    }
    ov::create_whisper_recognizer {*}$args
}
