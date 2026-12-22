#!/usr/bin/env tclsh
# Test suite for ov (OpenVINO) critcl bindings

# The NPU case runs only with the NPU driver in LD_LIBRARY_PATH (make test sets it).
lappend auto_path [file normalize [file dirname [info script]]/lib]

proc assert {condition msg} {
    if {![uplevel 1 [list expr $condition]]} {
        error "FAIL: $msg"
    }
}

proc test {name body} {
    puts -nonewline "  $name... "
    if {[catch {uplevel 1 $body} err]} {
        puts "FAIL"
        puts "    Error: $err"
        return 0
    }
    puts "OK"
    return 1
}

puts "=== ov OpenVINO Bindings Tests ==="
set passed 0
set failed 0

# Load package
puts "\nLoading package..."
if {[catch {package require ov} err]} {
    puts "FAIL: Could not load ov package: $err"
    exit 1
}
puts "Loaded ov [package present ov]"

puts "\nRunning tests...\n"

# Test: version
if {[test "ov::version returns OpenVINO info" {
    set ver [ov::version]
    assert {[dict exists $ver build]} "Should have build key"
    assert {[dict exists $ver description]} "Should have description key"
    assert {[string match "*OpenVINO*" [dict get $ver description]]} "Should be OpenVINO"
}]} {incr passed} else {incr failed}

# Test: devices
if {[test "ov::devices lists available devices" {
    set devs [ov::devices]
    assert {[llength $devs] > 0} "Should have at least one device"
    assert {"CPU" in $devs} "Should have CPU device"
}]} {incr passed} else {incr failed}

# Test: NPU device
if {[info exists ::env(LD_LIBRARY_PATH)] && [string match *linux-npu-driver* $::env(LD_LIBRARY_PATH)]} {
    if {[test "NPU device available" {
        assert {"NPU" in [ov::devices]} "NPU device should be available"
    }]} {incr passed} else {incr failed}
}

# Find model file
set model_file [file normalize [file dirname [info script]]/../../models/vad/silero_vad_ifless.onnx]

if {![file exists $model_file]} {
    puts "\nSkipping model tests - model file not found at $model_file"
} else {
    puts "\nModel tests (using $model_file)...\n"

    # Test: load model on CPU
    if {[test "load_model on CPU returns ov_model* handle" {
        set model [ov::load_model -path $model_file -device CPU]
        assert {[string match "ov_model*" $model]} "Should return ov_model* handle"
        $model close
    }]} {incr passed} else {incr failed}

    # Test: model info
    if {[test "model info returns metadata dict" {
        set model [ov::load_model -path $model_file -device CPU]
        set info [$model info]
        assert {[dict exists $info path]} "Should have path"
        assert {[dict exists $info device]} "Should have device"
        assert {[dict exists $info inputs]} "Should have inputs count"
        assert {[dict exists $info outputs]} "Should have outputs count"
        assert {[dict get $info inputs] == 3} "Silero should have 3 inputs"
        assert {[dict get $info outputs] == 2} "Silero should have 2 outputs"
        $model close
    }]} {incr passed} else {incr failed}

    # Test: create infer request
    if {[test "create_request returns ov_infer* handle" {
        set model [ov::load_model -path $model_file -device CPU]
        set req [$model create_request]
        assert {[string match "ov_infer*" $req]} "Should return ov_infer* handle"
        $req close
        $model close
    }]} {incr passed} else {incr failed}

    # Silero input 0 is f32 {1 512} and input 1 is an i64 scalar, so OpenVINO's
    # rejection shows the type and shape the binding sent.
    foreach {label index data flags expected} {
        "no flags uses i64"          0 {1 2} {}          "*precision: i64*"
        "no flags uses shape {1 N}"  1 {1 2} {}          "*(shape=(1.2))*"
        "-type i64"                  0 {1 2} {-type i64} "*precision: i64*"
        "-type i32"                  0 {1 2} {-type i32} "*precision: i32*"
        "-type f32"                  1 {1 2} {-type f32} "*precision: f32*"
        "shape mismatch"             0 {1 2} {-shape {1 32}} "shape product 32 != data length 2"
    } {
        if {[test "set_input $label" {
            set model [ov::load_model -path $model_file -device CPU]
            set req [$model create_request]
            assert {[catch {$req set_input $index $data {*}$flags} err]} "Should raise an error"
            assert {[string match $expected $err]} "Unexpected error: $err"
            $req close
            $model close
        }]} {incr passed} else {incr failed}
    }

    # Test: full inference cycle
    if {[test "full inference cycle: set_input, infer, get_output" {
        set model [ov::load_model -path $model_file -device CPU]
        set req [$model create_request]

        assert {[$req set_input 0 [lrepeat 512 0.0] -type f32 -shape {1 512}] eq "ok"} "Should return ok"
        $req set_input 2 [lrepeat 256 0.0] -type f32 -shape {2 1 128}
        $req infer

        set output [$req get_output 0]
        assert {[dict get $output shape] eq {1 1}} "Probability should be 1x1"
        assert {[dict get $output data] < 0.1} "Silence should have a low probability"
        set state [$req get_output 1]
        assert {[dict get $state shape] eq {2 1 128}} "State should be 2x1x128"
        assert {[llength [dict get $state data]] == 256} "State should have 256 values"

        $req close
        $model close
    }]} {incr passed} else {incr failed}
}

# Summary
puts "\n=== Results ==="
puts "Passed: $passed"
puts "Failed: $failed"
puts "Total:  [expr {$passed + $failed}]"

if {$failed > 0} {
    exit 1
}
puts "\nAll tests passed!"
