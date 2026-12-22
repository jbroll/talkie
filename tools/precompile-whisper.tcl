#!/usr/bin/env tclsh
# precompile-whisper.tcl - warm the OpenVINO compiled-model cache for whisper-ov.
#
# Usage: LD_LIBRARY_PATH=... tclsh tools/precompile-whisper.tcl ?model-glob? ?device?
# Defaults: every models/whisper-ov/* dir, device NPU, cache as the app uses.
# Repeated runs are cheap: cached models load in seconds and write nothing.

set here [file dirname [file normalize [info script]]]
lappend auto_path [file join $here .. src ov lib]
package require ov

proc dirsize {dir} {
    set total 0
    foreach f [glob -nocomplain -directory $dir -types f *] { incr total [file size $f] }
    foreach d [glob -nocomplain -directory $dir -types d *] { incr total [dirsize $d] }
    return $total
}

proc mb {bytes} { format %.1f [expr {$bytes / 1048576.0}] }

set root [expr {[info exists ::env(XDG_CACHE_HOME)] && $::env(XDG_CACHE_HOME) ne ""
    ? $::env(XDG_CACHE_HOME) : [file join $::env(HOME) .cache]}]
set cache [file join $root talkie ov]
file mkdir $cache

set pattern [expr {$argc > 0 ? [lindex $argv 0] : "*"}]
set device [expr {$argc > 1 ? [lindex $argv 1] : "NPU"}]
source [file join $here .. src models.tcl]
set model_root [file join [::models::root] whisper-ov]

puts "device:  $device"
puts "cache:   $cache ([mb [dirsize $cache]] MB to start)"
puts "models:  [file join $model_root $pattern]"

set t_start [clock milliseconds]
set failed {}
foreach dir [lsort [glob -nocomplain -directory $model_root $pattern]] {
    if {![ov::detect_whisper_dir $dir]} { continue }
    set before [dirsize $cache]
    set t0 [clock milliseconds]
    if {[catch {ov::create_whisper -path $dir -device $device -rate 16000 \
                   -cache_dir $cache} h err]} {
        puts "FAIL [file tail $dir]: $err"
        lappend failed [file tail $dir]
        continue
    }
    set elapsed [expr {([clock milliseconds] - $t0) / 1000.0}]
    catch {$h close}
    set grew [expr {[dirsize $cache] - $before}]
    puts [format "%-34s %6.1fs  cache +%7s MB  total %8s MB" \
              [file tail $dir] $elapsed [mb $grew] [mb [dirsize $cache]]]
}

puts [format "done in %.1fs, cache now %s MB" \
          [expr {([clock milliseconds] - $t_start) / 1000.0}] [mb [dirsize $cache]]]
if {[llength $failed]} {
    puts "failed: [join $failed {, }]"
    exit 1
}
