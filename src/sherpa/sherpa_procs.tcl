# sherpa_procs.tcl - runtime Tcl helpers bundled with the sherpa package.

# First file in $dir matching the earliest of $patterns that matches anything.
proc sherpa::_find {dir role patterns} {
    foreach pattern $patterns {
        set files [lsort [glob -nocomplain -directory $dir $pattern]]
        if {[llength $files]} { return [lindex $files 0] }
    }
    error "sherpa: missing $role in $dir"
}

# Streaming Zipformer from a model directory. Options other than -path go to
# create_recognizer (-rate, -max-active-paths, -rule*, ...).
proc sherpa::load_model {args} {
    set dir [dict get $args -path]
    foreach {role pattern} {
        encoder encoder-*.int8.onnx
        decoder decoder-*.int8.onnx
        joiner  joiner-*.int8.onnx
        tokens  tokens.txt
    } {
        lappend files -$role [sherpa::_find $dir $role [list $pattern]]
    }
    return [sherpa::create_recognizer {*}$files {*}[dict remove $args -path]]
}

# Detect the kind of sherpa-onnx model in a directory:
#   online-transducer  - streaming Zipformer (encoder/decoder/joiner, "chunk"/"streaming")
#   offline-transducer - non-streaming transducer (encoder/decoder/joiner)
#   offline-ctc        - single-file CTC model (NeMo/Zipformer/WeNet)
proc sherpa::detect_kind {dir} {
    # Name markers first (sherpa-onnx model dirs are consistently named); these
    # architectures are otherwise ambiguous by file layout alone.
    set name [string tolower [file tail $dir]]
    if {[string match *sense-voice* $name] || [string match *sensevoice* $name]} { return sense-voice }
    if {[string match *moonshine* $name]} { return moonshine }
    if {[string match *whisper* $name]}   { return whisper }
    if {[string match *canary* $name]}    { return canary }

    set has_enc [expr {[llength [glob -nocomplain -directory $dir encoder*.onnx]] > 0}]
    set has_joi [expr {[llength [glob -nocomplain -directory $dir joiner*.onnx]] > 0}]
    if {!($has_enc && $has_joi)} { return offline-ctc }
    set encname [file tail [lindex [glob -nocomplain -directory $dir encoder*.onnx] 0]]
    if {[string match -nocase *streaming* $name] || [string match *chunk* $encname]} {
        return online-transducer
    }
    return offline-transducer
}

# 1 if the model in $dir is a streaming (self-endpointing) recognizer.
proc sherpa::is_self_endpoint {dir} {
    return [expr {[sherpa::detect_kind $dir] eq "online-transducer"}]
}

# Offline model files by kind: config field, then file patterns in order of preference.
set sherpa::offline_files {
    offline-transducer {
        model_config.transducer.encoder {encoder*int8*.onnx encoder*.onnx}
        model_config.transducer.decoder {decoder*int8*.onnx decoder*.onnx}
        model_config.transducer.joiner  {joiner*int8*.onnx joiner*.onnx}
        model_config.tokens             tokens.txt
    }
    offline-ctc {
        model_config.nemo_ctc.model {model*int8*.onnx model*.onnx *int8*.onnx *.onnx}
        model_config.tokens         tokens.txt
    }
    sense-voice {
        model_config.sense_voice.model {model*int8*.onnx model*.onnx *.onnx}
        model_config.tokens            tokens.txt
    }
    moonshine {
        model_config.moonshine.preprocessor     {preprocess*int8*.onnx preprocess*.onnx}
        model_config.moonshine.encoder          {encode*int8*.onnx encode*.onnx}
        model_config.moonshine.uncached_decoder {uncached_decode*int8*.onnx uncached_decode*.onnx}
        model_config.moonshine.cached_decoder   {cached_decode*int8*.onnx cached_decode*.onnx}
        model_config.tokens                     tokens.txt
    }
    whisper {
        model_config.whisper.encoder {*encoder*int8*.onnx *encoder*.onnx}
        model_config.whisper.decoder {*decoder*int8*.onnx *decoder*.onnx}
        model_config.tokens          *tokens.txt
    }
    canary {
        model_config.canary.encoder {encoder*int8*.onnx encoder*.onnx}
        model_config.canary.decoder {decoder*int8*.onnx decoder*.onnx}
        model_config.tokens         tokens.txt
    }
}

# Load whichever recognizer the model directory calls for.
# Options: -path (required), -rate, -num-threads, -provider.
proc sherpa::load_auto {args} {
    variable offline_files
    set dir [dict get $args -path]
    set kind [sherpa::detect_kind $dir]
    if {$kind eq "online-transducer"} { return [sherpa::load_model {*}$args] }

    foreach {field patterns} [dict get $offline_files $kind] {
        lappend config $field [sherpa::_find $dir [lindex [split $field .] end] $patterns]
    }
    foreach {option field} {-num-threads model_config.num_threads -provider model_config.provider} {
        if {[dict exists $args $option]} { lappend config $field [dict get $args $option] }
    }
    return [sherpa::create_offline {*}[dict remove $args -path -num-threads -provider] -config $config]
}
