# commands.tcl - the command line: what runs without opening the window
namespace eval ::commands {
    variable src [file dirname [file normalize [info script]]]
    variable limit 60  ;# seconds a check may take
    variable uinput_device /dev/uinput

    # The exit status, or "" when the window should open
    proc run {argv} {
        switch -- [lindex $argv 0] {
            state        { puts -nonewline [state_text] }
            start        { transcribe true }
            stop         { transcribe false }
            toggle       { toggle }
            --help - -h  { puts [usage] }
            --version    { puts [string trim "[version] [expr {[info exists ::kit_id] ? $::kit_id : ""}]"] }
            --check      { return [check] }
            --check-child { check_child [lindex $argv 1] }
            default      { return "" }
        }
        return 0
    }

    proc usage {} {
        set program [expr {[info exists ::env(TALKIE_PROGRAM)] ? $::env(TALKIE_PROGRAM) : $::argv0}]
        return "Usage: $program \[COMMAND\]

Commands:
  state      Show current transcription state
  toggle     Toggle transcription on/off
  start      Start transcription (and mute audio if slim available)
  stop       Stop transcription (and unmute audio if slim available)
  --version  Show the version
  --check    Check that every engine loads, and list the devices found
  --help     Show this help message

If no command is given, launches the Talkie GUI."
    }

    proc version {} {
        variable src
        if {[info exists ::kit_id]} { return [string trim [readFile [file join [file dirname $src] version]]] }
        exec git -C $src describe --always --dirty
    }

    proc state_text {} {
        if {[catch {readFile [file join $::env(HOME) .talkie]} text]} { return "{\"transcribing\": false}\n" }
        return $text
    }

    proc transcribe {on} {
        writeFile [file join $::env(HOME) .talkie] "{\"transcribing\": $on}\n"
        if {[auto_execok slim] ne ""} {
            catch {exec slim mute [expr {$on ? "on" : "off"}] <@stdin >@stdout 2>@stderr}
        }
    }

    proc toggle {} {
        set on [expr {[regexp {"transcribing":([^,\}]*)} [state_text] -> value] && [string trim $value] in {true 1}}]
        transcribe [expr {$on ? "false" : "true"}]
    }

    proc check {} {
        variable src
        source [file join $src engine.tcl]
        set status 0
        set devices {}
        foreach engine [::engine::list_engines] {
            lassign [child $engine] ok found
            if {!$ok} {
                puts "$engine: cannot load: $found"
                set status 1
                continue
            }
            puts "$engine: loads"
            if {$found ne ""} { lappend devices "$engine devices: $found" }
        }
        foreach line $devices { puts $line }
        lassign [child microphones] ok found
        puts "microphones: [expr {!$ok ? "cannot list: $found" : $found eq "" ? "none" : $found}]"
        set denied [uinput_error]
        puts "/dev/uinput: [expr {$denied eq "" ? "can be opened" : "cannot be opened: $denied"}]"
        return $status
    }

    # A process of its own, so that a crash or a hang in a library is one line of the report
    proc child {what} {
        variable src
        variable limit
        set command [list timeout -k 5 $limit [info nameofexecutable]]
        if {![info exists ::kit_id]} { lappend command [file join $src talkie.tcl] }
        set errors [file tempfile]
        fconfigure $errors -profile replace
        set start [clock seconds]
        try {
            set out [exec {*}$command --check-child $what 2>@$errors]
            if {[regexp -line {^talkie-check: ([01]) (.*)$} $out -> ok found]} { return [list $ok $found] }
            set failure "gave no result"
        } on error {message options} {
            lassign [dict get $options -errorcode] kind pid status
            set failure [switch -- $kind {
                CHILDKILLED { string cat "crashed: " $status }
                CHILDSTATUS { string cat "exit status " $status }
                default { set message }
            }]
            if {[clock seconds] - $start >= $limit} { set failure "no answer in $limit s" }
        } finally {
            seek $errors 0
            set said [lindex [split [string trim [read $errors]] \n] end]
            close $errors
        }
        list 0 [join [list $failure {*}[expr {$said eq "" ? {} : [list $said]}]] ": "]
    }

    # Marked, because a library may print to stdout too
    proc check_child {what} {
        variable src
        try {
            if {$what eq "microphones"} {
                set found [lmap d [load_package pa list_devices] {
                    if {[dict get $d maxInputChannels] <= 0} continue
                    dict get $d name
                }]
            } else {
                source [file join $src engine.tcl]
                set found [load_package [::engine::get_property $what package] devices]
            }
            puts "talkie-check: 1 [join $found ", "]"
        } on error {message} {
            puts "talkie-check: 0 [string map {\n " "} $message]"
        }
    }

    proc load_package {package listing} {
        variable src
        lappend ::auto_path [file join $src $package lib $package]
        package require $package
        if {[info commands ::${package}::$listing] eq ""} return
        ::${package}::$listing
    }

    # Why the device for typing cannot be opened, or ""
    proc uinput_error {} {
        variable uinput_device
        # Without CREAT, so that a missing device is not made as a file
        if {[catch {open $uinput_device {WRONLY NONBLOCK}} channel]} { return $channel }
        close $channel
    }
}
