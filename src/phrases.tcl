set ::phrases_label "Target: none"
set ::phrases_target ""
set ::phrases_wait ""
set ::phrases_unraised ""
set ::phrases_tkx [expr {![catch {package require TkX}]}]

# Every TkX call lives in these procs so tests can replace them.
proc phrases_x_active {} {
    set id [TkX::active_window]
    expr {$id eq "0x0" ? "" : $id}
}
proc phrases_x_pid {id} { dict get [TkX::get_props $id] pid }
proc phrases_x_title {id} {
    try {
        dict get [TkX::get_props $id] title
    } trap {TKX BADWINDOW} {} {
        return -code error -errorcode {PHRASES GONE} "no window $id"
    }
}
# xfwm4 focuses the window only when the request carries a non-zero time.
proc phrases_x_activate {id time} { TkX::activate_id $id $time }

# Tk sets _NET_WM_PID only on a toplevel with WM_CLIENT_MACHINE; without it
# Settings and message boxes report pid 0 and would become targets.
# [info hostname] can be a DNS name, and xfwm4 then adds "(on NAME)" to the title.
proc phrases_claim_toplevel {w} {
    if {[winfo toplevel $w] eq $w} { catch {wm client $w [string trim [readFile /proc/sys/kernel/hostname]]} }
}
bind all <Map> {+phrases_claim_toplevel %W}

proc phrases_type {text} {
    if {![::worker::exists $::output::worker_name]} {
        puts stderr "phrases: output worker not available, text not typed"
        return
    }
    ::worker::send_async $::output::worker_name [list ::output::worker::type_text $text]
}

proc phrases_tick {} {
    if {[catch {phrases_x_active} id]} { set id "" }
    if {$id ne "" && ![catch {phrases_x_pid $id} p] && $p != [pid]} {
        set ::phrases_target $id
    }
    if {$id ne "" && $id eq $::phrases_unraised} { set ::phrases_unraised "" }
    if {$::phrases_target ne ""} phrases_refresh
}

# Returns 1 when the target's title was read. A vanished window clears the
# target; any other error leaves target and label alone.
proc phrases_refresh {} {
    set ok 0
    try {
        set title [phrases_x_title $::phrases_target]
        set suffix [expr {$::phrases_unraised eq $::phrases_target ? { (not raised)} : {}}]
        set ::phrases_label "Target: $title$suffix"
        set ok 1
    } trap {PHRASES GONE} {} {
        set ::phrases_target ""
        set ::phrases_label "Target: none"
    } on error {} {}
    return $ok
}

proc phrases_tick_loop {} {
    catch phrases_tick
    after 200 phrases_tick_loop
}

# The selection, else the insertion cursor's line. No trailing newline, so the
# user presses Return in the target themselves.
proc phrases_pick {} {
    set t .phrases.text
    if {[llength [$t tag ranges sel]]} {
        return [string trimright [$t get sel.first sel.last] \n]
    }
    $t get "insert linestart" "insert lineend"
}

proc phrases_send {text {time 1}} {
    if {$text eq ""} return
    clipboard clear
    clipboard append $text
    after cancel $::phrases_wait
    set ::phrases_unraised ""
    if {$::phrases_target eq "" || ![phrases_refresh]} return
    if {[catch {phrases_x_activate $::phrases_target $time} err]} {
        puts stderr "phrases: activate failed: $err"
    }
    phrases_await $::phrases_target $text [expr {[clock milliseconds] + 500}]
}

proc phrases_await {id text deadline} {
    if {![catch {phrases_x_active} now] && $now eq $id} {
        phrases_type $text
    } elseif {[clock milliseconds] >= $deadline} {
        set ::phrases_unraised $id
        catch phrases_tick
    } else {
        set ::phrases_wait [after 20 [list phrases_await $id $text $deadline]]
    }
}

proc phrases_on_right_click {time} {
    phrases_send [phrases_pick] $time
}

proc phrases_init {} {
    catch {destroy .phrases}
    frame .phrases
    # -width 1 stops a long title from widening the window; grid stretches it.
    label .phrases.target -textvariable ::phrases_label -anchor w -width 1
    text .phrases.text -height 10 -undo 1 -wrap char \
        -yscrollcommand [list .phrases.vsb set]
    ttk::scrollbar .phrases.vsb -orient vertical -command [list .phrases.text yview]

    grid .phrases.target -row 0 -column 0 -columnspan 2 -sticky ew
    grid .phrases.text -row 1 -column 0 -sticky nsew
    grid .phrases.vsb -row 1 -column 1 -sticky ns
    grid columnconfigure .phrases 0 -weight 1
    grid rowconfigure .phrases 1 -weight 1
    grid .phrases -row 1 -column 0 -sticky news
    grid columnconfigure . 0 -weight 1
    grid rowconfigure . 0 -weight 1

    if {[info exists ::config(phrases)]} {
        .phrases.text insert 1.0 [join $::config(phrases) \n]
    }
    .phrases.text edit reset
    .phrases.text edit modified 0
    bind .phrases.text <<Modified>> phrases_on_modified
    bind .phrases.text <ButtonRelease-3> {phrases_on_right_click %t}

    set ::phrases_target ""
    set ::phrases_unraised ""
    after cancel phrases_tick_loop
    if {$::phrases_tkx} {
        set ::phrases_label "Target: none"
        phrases_tick_loop
    } else {
        set ::phrases_label "Target: none (TkX not loaded)"
    }
}

proc phrases_on_modified {} {
    if {![.phrases.text edit modified]} return
    .phrases.text edit modified 0
    phrases_sync_config
}

proc phrases_lines {} {
    set lines [split [.phrases.text get 1.0 end-1c] \n]
    while {[llength $lines] && [lindex $lines end] eq ""} {
        set lines [lrange $lines 0 end-1]
    }
    return $lines
}

proc phrases_sync_config {} {
    set lines [phrases_lines]
    if {![info exists ::config(phrases)] || $::config(phrases) ne $lines} {
        set ::config(phrases) $lines
    }
}
