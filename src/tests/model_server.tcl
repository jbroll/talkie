# model_server.tcl - replaces the download list with small models served by this process
namespace eval ::model_server {
    variable mode ok       ;# ok, redirect, missing, corrupt, or stall after half of a file
    variable requests 0
    variable content [list \
        /owner/folder/resolve/rev1/config.json "{}\n" \
        /owner/folder/resolve/rev1/weights.bin "folder weights" \
        /owner/file/resolve/rev2/tiny.bin "file weights" \
        /owner/file/resolve/rev2/big.bin [string repeat x 4000000]]

    proc serve {} {
        variable content
        set listener [socket -server ::model_server::accept -myaddr 127.0.0.1 0]
        set ::models::hub http://127.0.0.1:[lindex [fconfigure $listener -sockname] 2]
        set ::models::downloads [list \
            [list whisper-ov folder owner/folder rev1 [rows /owner/folder/resolve/rev1/ {config.json weights.bin}]] \
            [list whisper-cpp tiny.bin owner/file rev2 [rows /owner/file/resolve/rev2/ tiny.bin]] \
            [list whisper-cpp big.bin owner/file rev2 [rows /owner/file/resolve/rev2/ big.bin]]]
    }

    proc rows {prefix files} {
        variable content
        concat {*}[lmap file $files {
            set body [dict get $content $prefix$file]
            list $file [string length $body] [lindex [exec sha256sum << $body] 0]
        }]
    }

    proc accept {channel address port} {
        fconfigure $channel -blocking 0 -translation crlf
        fileevent $channel readable [list ::model_server::answer $channel]
    }

    proc answer {channel} {
        variable mode
        variable content
        variable requests
        if {[gets $channel line] < 0} {
            if {[eof $channel]} { close $channel }
            return
        }
        if {[regexp {^GET (\S+)} $line -> path]} { set ::model_server::path($channel) $path }
        if {$line ne ""} return
        set path $::model_server::path($channel)
        incr requests
        if {$mode eq "redirect" && ![string match /moved/* $path]} {
            puts $channel "HTTP/1.1 302 Found\nLocation: /moved$path\nContent-Length: 0\nConnection: close\n"
            close $channel
            return
        }
        if {$mode eq "missing"} {
            puts $channel "HTTP/1.1 404 Not Found\nContent-Length: 0\nConnection: close\n"
            close $channel
            return
        }
        set body [dict get $content [regsub {^/moved} $path ""]]
        puts $channel "HTTP/1.1 200 OK\nContent-Length: [string length $body]\nConnection: close\n"
        if {$mode eq "corrupt"} { set body [string reverse $body] }
        if {$mode eq "stall"} { set body [string range $body 0 [expr {[string length $body] / 2}]] }
        fconfigure $channel -translation binary
        puts -nonewline $channel $body
        flush $channel
        if {$mode ne "stall"} { close $channel }
    }

    # Runs the event loop until the condition holds, for at most 10 s
    proc await {condition} {
        set limit [expr {[clock milliseconds] + 10000}]
        while {![uplevel 1 [list expr $condition]]} {
            if {[clock milliseconds] > $limit} { error "timed out waiting for: $condition" }
            after 20 {set ::model_server::tick 1}
            vwait ::model_server::tick
        }
    }
}
