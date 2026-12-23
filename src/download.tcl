# download.tcl - fetches a model listed in models.tcl with curl or wget
source [file join [file dirname [file normalize [info script]]] models.tcl]

namespace eval ::download {
    variable active ""   ;# the name of the model being downloaded
    variable progress "" ;# the text the window shows meanwhile
    variable stall 30    ;# seconds without data before a download fails
    variable part ""     ;# where the model is until it is complete
    variable pipe ""
    variable timer ""

    # Runs `done` at the global level once the model is installed. A failure is shown in the window.
    proc start {engine name done} {
        variable active
        if {$active eq $name} return
        if {$active ne ""} {
            ::audio::display_error "[::models::title $name] was not downloaded, because [::models::title $active] is still downloading"
            return
        }
        coroutine job run $engine [::models::download $engine $name] $done
    }

    proc run {engine model done} {
        variable part
        variable active [dict get $model name]
        set dir [file join [::models::root] [::engine::get_property $engine model_dir]]
        set target [file join $dir $active]
        set part $target.part
        try {
            file delete -force $part
            show_progress $model
            foreach file [dict get $model files] { fetch $file $dir }
            if {[file exists $target]} { error "$target already exists" }
            file rename $part $target
        } on error {message} {
            ::audio::display_error "Download of $active failed. $message"
            finish
            return
        }
        finish
        after 0 $done
    }

    # The part of a file's path after the model's name stays the same under .part
    proc part_of {file} {
        variable active
        variable part
        return $part[string range [dict get $file path] [string length $active] end]
    }

    proc fetch {file dir} {
        set url [dict get $file url]
        set to [part_of $file]
        set command [fetch_command $url $to]
        if {$command eq ""} { error [manual_download $url [file dirname [file join $dir [dict get $file path]]]] }
        try {
            file mkdir [file dirname $to]
            close [open $to w]  ;# Tcl says why a file cannot be written, curl does not
            await $command
            set size [file size $to]
            if {$size != [dict get $file size]} { error "got $size bytes, expected [dict get $file size]" }
            if {[lindex [await [list sha256sum < $to]] 0] ne [dict get $file sha256]} { error "the checksum is wrong" }
        } on error {message} {
            error "$url: $message"
        }
    }

    proc fetch_command {url to} {
        variable stall
        # auto_execok remembers a program it did not find, which may be installed by now
        unset -nocomplain ::auto_execs(curl) ::auto_execs(wget)
        if {[auto_execok curl] ne ""} {
            return [list {*}[auto_execok curl] -fsSL --connect-timeout $stall --speed-limit 1 --speed-time $stall -o $to $url]
        }
        if {[auto_execok wget] ne ""} {
            return [list {*}[auto_execok wget] -nv --tries=1 --timeout=$stall -O $to $url]
        }
    }

    proc manual_download {url folder} {
        variable active
        if {[file tail $folder] eq $active} { regsub {/resolve/([^/]+)/.*} $url {/tree/\1} url }
        return "Install curl or wget, or download $url yourself into $folder"
    }

    # Runs a program while the window keeps working. Returns its output, or raises its last line as the error.
    proc await {command} {
        variable pipe [open |[list {*}$command 2>@1]]
        fconfigure $pipe -blocking 0 -profile replace
        fileevent $pipe readable [info coroutine]
        set output ""
        while {![eof $pipe]} {
            yield
            append output [read $pipe]
        }
        fconfigure $pipe -blocking 1
        set failed [catch {close $pipe} message]
        set pipe ""
        if {$failed} {
            set said [lindex [split [string trim $output] \n] end]
            error [expr {$said eq "" ? $message : $said}]
        }
        return $output
    }

    proc show_progress {model} {
        variable active
        variable progress
        variable timer [after 500 [list ::download::show_progress $model]]
        set got 0
        foreach file [dict get $model files] {
            if {[file exists [part_of $file]]} { incr got [file size [part_of $file]] }
        }
        set progress "Downloading [::models::title $active], [format %.0f [expr {$got / 1e6}]] of [::models::megabytes [dict get $model size]]"
    }

    proc cancel {} {
        variable active
        variable pipe
        if {$active eq ""} return
        # Closing the pipe waits for the program, so stop it first
        exec kill -KILL {*}[pid $pipe]
        rename job ""
        fconfigure $pipe -blocking 1
        catch {close $pipe}
        set pipe ""
        finish
    }

    proc finish {} {
        variable timer
        variable part
        variable active ""
        after cancel $timer
        if {[catch {file delete -force $part} message]} {
            ::audio::display_error "Could not remove $part: $message"
        }
    }
}
