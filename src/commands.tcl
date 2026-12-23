# commands.tcl - the command line: what runs without opening the window
namespace eval ::commands {
    variable src [file dirname [file normalize [info script]]]
    variable limit 60  ;# seconds a check may take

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
        puts "/dev/uinput: [uinput]"
        return $status
    }

    # A process of its own, so that a crash or a hang in a library is one line of the report
    proc child {what} {
        variable src
        variable limit
        set command [list timeout -k 5 $limit [info nameofexecutable]]
        if {![info exists ::kit_id]} { lappend command [file join $src talkie.tcl] }
        try {
            # ALSA and the drivers write harmless warnings to stderr
            lindex [split [exec {*}$command --check-child $what 2>/dev/null] \n] end
        } on error {message options} {
            lassign [dict get $options -errorcode] kind pid status
            list 0 [switch -- $kind {
                CHILDKILLED { string cat "crashed: " $status }
                CHILDSTATUS { expr {$status == 124 ? "no answer in $limit s" : "exit status $status"} }
                default { set message }
            }]
        }
    }

    # Prints {1 devices} or {0 error} for child to read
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
            puts [list 1 [join $found ", "]]
        } on error {message} {
            puts [list 0 [string map {\n " "} $message]]
        }
    }

    # The result of the package's listing command, when it has one
    proc load_package {package listing} {
        variable src
        lappend ::auto_path [file join $src $package lib $package]
        package require $package
        if {[info commands ::${package}::$listing] eq ""} return
        ::${package}::$listing
    }

    proc uinput {} {
        # Without CREAT, so that a missing device is not made as a file
        if {[catch {open /dev/uinput {WRONLY NONBLOCK}} channel]} { return "cannot be opened: $channel" }
        close $channel
        return "can be opened"
    }
}
