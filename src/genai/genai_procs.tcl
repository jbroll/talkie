# Runtime Tcl helpers (plain procs ship with the package).
proc genai::detect_whisper_dir {dir} {
    return [expr {[file exists [file join $dir openvino_encoder_model.xml]]}]
}

# Resolve the GenAI shared library: explicit path wins, else the venv glob.
# (Tcl literal ~ does not expand reliably in glob; use $HOME explicitly.)
proc genai::resolve_lib {{path ""}} {
    if {$path ne ""} {
        set lib $path
    } else {
        set hits [lsort [glob -nocomplain \
            $::env(HOME)/pkg/ov-genai-venv/lib/python*/site-packages/openvino_genai/libopenvino_genai.so.*]]
        if {[llength $hits] == 0} { error "genai: no libopenvino_genai found (pass -lib)" }
        set lib [lindex $hits 0]
    }
    set lib [file normalize $lib]
    if {![file exists $lib]} { error "genai: genai lib not found: $lib" }
    return $lib
}

# Create a Whisper recognizer handle for an OpenVINO IR model directory.
proc genai::create_whisper {args} {
    array set o {-path "" -rate 16000 -device CPU -lib "" -language en -task transcribe}
    array set o $args
    if {![genai::detect_whisper_dir $o(-path)]} {
        error "genai: not a whisper-ov model dir: $o(-path)"
    }
    foreach f {openvino_encoder_model.xml openvino_decoder_model.xml} {
        if {![file exists [file join $o(-path) $f]]} {
            error "genai: missing $f in $o(-path)"
        }
    }
    set lib [genai::resolve_lib $o(-lib)]
    return [genai::create_whisper_recognizer -path $o(-path) -rate $o(-rate) \
        -device $o(-device) -lib $lib -language $o(-language) -task $o(-task)]
}

