#!/usr/bin/env tclsh
# calibrate-vad.tcl - live energy-threshold calibrator for Talkie.

source [file join [file dirname [file normalize [info script]]] .. src config_json.tcl]

namespace eval ::calibrate {
    variable levels {}
    variable done 0
    variable pending ""
    variable chunk_bytes 800
}

proc ::calibrate::percentile {levels pct} {
    set n [llength $levels]
    if {$n == 0} { return 0.0 }
    set rank [expr {int(ceil($pct / 100.0 * $n))}]
    set rank [expr {max(1, min($n, $rank))}]
    return [lindex [lsort -real $levels] [expr {$rank - 1}]]
}

proc ::calibrate::maximum {levels} {
    if {[llength $levels] == 0} { return 0.0 }
    return [lindex [lsort -real $levels] end]
}

proc ::calibrate::fraction_above {levels threshold} {
    set n [llength $levels]
    if {$n == 0} { return 0.0 }
    set above 0
    foreach level $levels {
        if {$level > $threshold} { incr above }
    }
    return [expr {double($above) / $n}]
}

proc ::calibrate::recommend {noise_levels speech_levels} {
    set noise_p99 [percentile $noise_levels 99]
    set speech_p10 [percentile $speech_levels 10]
    set threshold [expr {max($noise_p99 * 4, [maximum $noise_levels] + 3.0)}]
    return [dict create \
        threshold $threshold \
        trigger_rate [fraction_above $noise_levels $threshold] \
        capture_rate [fraction_above $speech_levels $threshold] \
        separable [expr {$threshold < $speech_p10 ? 1 : 0}]]
}

proc ::calibrate::capture_problem {noise speech noise_expected speech_expected} {
    foreach {label levels expected} [list noise $noise $noise_expected speech $speech $speech_expected] {
        set got [llength $levels]
        if {$got == 0} {
            return "$label capture returned no chunks (expected about $expected)"
        }
        if {$got < $expected / 2.0} {
            return "$label capture short: got $got of about $expected chunks"
        }
    }
    if {[maximum $noise] <= 0.0} {
        return "noise floor is silent (max 0.0); check microphone input"
    }
    return ""
}

proc ::calibrate::config_path {} {
    if {[info exists ::env(XDG_CONFIG_HOME)] && $::env(XDG_CONFIG_HOME) ne ""} {
        return [file join $::env(XDG_CONFIG_HOME) talkie.conf]
    }
    return [file join $::env(HOME) .talkie.conf]
}

proc ::calibrate::slurp {path} {
    set fh [open $path r]
    try {
        return [read $fh]
    } finally {
        close $fh
    }
}

proc ::calibrate::pick_device {preferred} {
    set chosen ""
    set rate 16000
    set first ""
    set first_rate 16000
    foreach device [pa::list_devices] {
        if {![dict exists $device maxInputChannels] || [dict get $device maxInputChannels] <= 0} continue
        set name [dict get $device name]
        if {$first eq ""} {
            set first $name
            set first_rate [dict get $device defaultSampleRate]
        }
        if {$name eq $preferred || [string match "*$preferred*" $name]} {
            set chosen $name
            set rate [dict get $device defaultSampleRate]
        }
    }
    if {$chosen eq ""} {
        set chosen $first
        set rate $first_rate
    }
    return [list $chosen $rate]
}

proc ::calibrate::on_audio {stream timestamp data} {
    variable levels
    variable pending
    variable chunk_bytes
    append pending $data
    while {[string length $pending] >= $chunk_bytes} {
        set chunk [string range $pending 0 [expr {$chunk_bytes - 1}]]
        set pending [string range $pending $chunk_bytes end]
        lappend levels [audio::energy $chunk int16]
    }
}

proc ::calibrate::capture {device rate frames seconds} {
    variable levels
    variable done
    variable pending
    variable chunk_bytes
    set levels {}
    set pending {}
    set chunk_bytes [expr {$frames * 2}]
    set done 0
    set stream [pa::open_stream -device $device -rate $rate -channels 1 \
        -frames $frames -format int16 -callback ::calibrate::on_audio]
    $stream start
    after [expr {int($seconds * 1000)}] {set ::calibrate::done 1}
    vwait ::calibrate::done
    $stream stop
    $stream close
    return $levels
}

proc ::calibrate::save_threshold {path cfg threshold} {
    if {[file exists $path]} { file copy -force $path $path.bak }
    dict set cfg audio_threshold $threshold
    set tmp "${path}.tmp[pid]"
    if {[catch {
        set fh [open $tmp w]
        puts -nonewline $fh [config_json_encode $cfg]
        close $fh
        file rename -force $tmp $path
    } err]} {
        catch {close $fh}
        file delete -force $tmp
        error "cannot write $path: $err"
    }
}

proc ::calibrate::main {} {
    set here [file dirname [file normalize [info script]]]
    lappend ::auto_path [file join $::env(HOME) .local lib tcllib2.0]
    lappend ::auto_path [file join $here .. src pa lib pa]
    lappend ::auto_path [file join $here .. src audio lib audio]
    package require json
    package require pa
    package require audio

    set cfg {}
    set cfg_file [config_path]
    set preferred default
    if {[file exists $cfg_file]} {
        if {[catch {json::json2dict [slurp $cfg_file]} cfg]} {
            puts stderr "calibrate-vad: cannot parse $cfg_file: $cfg"
            exit 1
        }
        if {[dict exists $cfg input_device]} {
            set preferred [dict get $cfg input_device]
        }
    }

    lassign [pick_device $preferred] device rate
    if {$device eq ""} {
        puts stderr "calibrate-vad: no input device found; check pa::list_devices"
        exit 1
    }
    set frames [expr {int($rate * 0.025)}]
    puts "Input device: $device ($rate Hz, $frames frames/chunk)"

    puts "Recording 3s of room silence - keep quiet."
    set noise [capture $device $rate $frames 3.0]
    puts "Captured [llength $noise] silence chunks."

    puts -nonewline "Press Enter, then read aloud for 5s: "
    flush stdout
    gets stdin

    puts "Recording 5s of prompted speech."
    set speech [capture $device $rate $frames 5.0]
    puts "Captured [llength $speech] speech chunks."

    set problem [capture_problem $noise $speech \
        [expr {int(3.0 * $rate / $frames)}] [expr {int(5.0 * $rate / $frames)}]]
    if {$problem ne ""} {
        puts stderr "calibrate-vad: $problem"
        exit 1
    }

    set result [recommend $noise $speech]
    set threshold [dict get $result threshold]
    puts [format "Noise   p50=%.2f p99=%.2f max=%.2f" \
        [percentile $noise 50] [percentile $noise 99] [maximum $noise]]
    puts [format "Speech  p10=%.2f p50=%.2f" \
        [percentile $speech 10] [percentile $speech 50]]
    puts [format "Candidate threshold=%.2f trigger_rate=%.3f capture_rate=%.3f" \
        $threshold [dict get $result trigger_rate] [dict get $result capture_rate]]

    if {[dict get $result separable]} {
        if {[catch {save_threshold $cfg_file $cfg $threshold} err]} {
            puts stderr "calibrate-vad: $err"
            exit 1
        }
        puts [format "Wrote audio_threshold=%.2f to %s (backup %s.bak)" \
            $threshold $cfg_file $cfg_file]
    } else {
        puts [format "Cannot separate speech from noise: threshold %.2f >= speech p10 %.2f" \
            $threshold [percentile $speech 10]]
        puts "Recommendation: use Silero VAD (set vad_engine to silero) instead of an energy threshold."
        exit 2
    }
}

if {[info exists ::argv0] && [file normalize [info script]] eq [file normalize $::argv0]} {
    ::calibrate::main
}
