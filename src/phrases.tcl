set ::phrases_label "Target: none"

proc phrases_init {} {
    catch {destroy .phrases}
    frame .phrases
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
