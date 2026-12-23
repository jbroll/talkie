# transcribe.tcl ROOT MODELS WAV - load Silero and each engine of ROOT, a checkout or an
# unpacked kit, and print "@text ENGINE<tab>TEXT" for the recording
lassign $argv root models wav
set auto_path [list $tcl_library]
foreach name {ov vosk sherpa whispercpp} { lappend auto_path $root/src/$name/lib }
source $root/src/stt.tcl

set riff [readFile $wav binary]
set at 12
while {$at < [string length $riff]} {
    binary scan $riff @${at}a4i id size
    if {$id eq "fmt "} { binary scan $riff @[expr {$at + 12}]i rate }
    if {$id eq "data"} { set pcm [string range $riff [expr {$at + 8}] [expr {$at + 7 + $size}]] }
    incr at [expr {8 + $size}]
}

package require ov
ov::load_model -path $root/models/vad/silero_vad_16k.xml -device CPU

set chunk [expr {$rate / 2 * 2}]
# The kit contains the last one
foreach {engine model} [list \
    whisper-ov   $models/whisper-ov/whisper-base.en-int8-ov \
    whisper-cpp  $models/whisper-cpp/ggml-base.en.bin \
    vosk         $models/vosk/vosk-model-en-us-0.22-lgraph \
    sherpa-onnx  $root/models/sherpa-onnx/sherpa-onnx-nemo-parakeet_tdt_ctc_110m-en-36000-int8] {
    set recognizer [stt::create $engine $model $rate]
    for {set i 0} {$i < [string length $pcm]} {incr i $chunk} {
        stt::process $recognizer [string range $pcm $i [expr {$i + $chunk - 1}]]
    }
    set text [string trim [dict get [stt::final $recognizer] text]]
    if {$text eq ""} { error "$engine gave no text" }
    puts "@text $engine\t[string map {\n " "} $text]"
    flush stdout
    stt::destroy $recognizer
}
