# genai_procs.tcl - runtime Tcl helpers bundled with the genai package.

# Detect an OpenVINO IR Whisper model directory by its encoder file.
proc genai::detect_whisper_dir {dir} {
    return [expr {[file exists [file join $dir openvino_encoder_model.xml]]}]
}

# Create a Whisper recognizer handle for an OpenVINO IR model directory.
proc genai::create_whisper {args} {
    array set o {-path "" -rate 16000 -device CPU -language en -task transcribe -cache_dir ""}
    array set o $args
    # English-only models have no language/task tokens: omit them (empty =
    # no kwarg). Applies to OpenAI .en and distil .en model dirs.
    if {$o(-language) eq "en" && [string match "*.en-*" [file tail $o(-path)]]} {
        set o(-language) {}
        set o(-task) {}
    }
    # Generation wants the token form (<|en|>); accept the plain code too.
    if {$o(-language) ne "" && ![string match "<|*|>" $o(-language)]} { set o(-language) "<|$o(-language)|>" }
    if {![genai::detect_whisper_dir $o(-path)]} {
        error "genai: not a whisper-ov model dir: $o(-path)"
    }
    foreach f {openvino_encoder_model.xml openvino_decoder_model.xml} {
        if {![file exists [file join $o(-path) $f]]} {
            error "genai: missing $f in $o(-path)"
        }
    }
    return [genai::create_whisper_recognizer -path $o(-path) -rate $o(-rate) \
        -device $o(-device) -language $o(-language) -task $o(-task) \
        {*}[expr {$o(-cache_dir) ne "" ? [list -cache_dir $o(-cache_dir)] : {}}]]
}
