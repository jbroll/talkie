set ::phrases_rows 0

proc phrases_init {} {
    catch {destroy .phrases}
    array unset ::phrases_text
    array unset ::phrases_widget
    set ::phrases_rows 0

    phrases_build

    set items {}
    if {[info exists ::config(phrases)]} {
        set items $::config(phrases)
    }
    while {[llength $items] && [lindex $items end] eq ""} {
        set items [lrange $items 0 end-1]
    }
    foreach text $items {
        phrases_add_row $text
    }
    phrases_add_row ""

    after idle {
        if {[winfo exists .phrases]} {
            phrases_fit_height
        }
    }
}

proc phrases_build {} {
    frame .phrases
    canvas .phrases.canvas -highlightthickness 0 \
        -yscrollcommand [list .phrases.vsb set]
    ttk::scrollbar .phrases.vsb -orient vertical \
        -command [list .phrases.canvas yview]
    frame .phrases.canvas.inner
    .phrases.canvas create window 0 0 -anchor nw \
        -window .phrases.canvas.inner -tags inner

    grid .phrases.canvas -row 0 -column 0 -sticky nsew
    grid .phrases.vsb -row 0 -column 1 -sticky ns
    grid columnconfigure .phrases 0 -weight 1
    grid rowconfigure .phrases 0 -weight 1
    grid .phrases -row 1 -column 0 -sticky news
    grid columnconfigure . 0 -weight 1
    grid rowconfigure . 0 -weight 1

    bind .phrases.canvas <Configure> phrases_fit_height
    bind .phrases.canvas.inner <Configure> phrases_fit_height
    bind .phrases.canvas <MouseWheel> {.phrases.canvas yview scroll [expr {-%D/120}] units}
    bind .phrases.canvas <Button-4>   {.phrases.canvas yview scroll -3 units}
    bind .phrases.canvas <Button-5>   {.phrases.canvas yview scroll  3 units}
}

proc phrases_add_row {{text ""}} {
    set inner .phrases.canvas.inner
    set idx $::phrases_rows
    set entry $inner.e$idx
    set button $inner.b$idx

    set ::phrases_text($idx) $text
    entry $entry -textvariable ::phrases_text($idx)
    button $button -text Copy -command [list phrases_copy $idx] -width 6
    trace add variable ::phrases_text($idx) write [list phrases_on_edit $idx]

    grid $entry  -row $idx -column 0 -sticky ew -padx 2 -pady 1
    grid $button -row $idx -column 1 -sticky e
    grid columnconfigure $inner 0 -weight 1

    bind $entry <Return> [list phrases_on_return $idx]
    foreach w [list $entry $button] {
        bind $w <MouseWheel> {.phrases.canvas yview scroll [expr {-%D/120}] units}
        bind $w <Button-4>   {.phrases.canvas yview scroll -3 units}
        bind $w <Button-5>   {.phrases.canvas yview scroll  3 units}
    }

    set ::phrases_widget($idx) $entry
    incr ::phrases_rows
    after idle phrases_fit_height
    return $idx
}

proc phrases_fit_height {args} {
    if {![winfo exists .phrases.canvas]} return
    set canvas .phrases.canvas
    set inner $canvas.inner

    set row_height 24
    if {[winfo exists $inner.e0]} {
        set row_height [expr {[winfo reqheight $inner.e0] + 2}]
    }
    if {$row_height < 1} {
        set row_height 24
    }

    set height [expr {10 * $row_height}]
    if {[$canvas cget -height] ne $height} {
        $canvas configure -height $height
    }
    set width [winfo width $canvas]
    if {$width > 1} {
        $canvas itemconfigure inner -width $width
    }
    $canvas configure -scrollregion [list 0 0 \
        [expr {max($width, [winfo reqwidth $inner])}] [winfo reqheight $inner]]

    if {$::phrases_rows > 10} {
        grid .phrases.vsb -row 0 -column 1 -sticky ns
    } else {
        grid remove .phrases.vsb
    }
}

proc phrases_on_return {idx} {
    if {$idx >= $::phrases_rows - 1} {
        if {[set ::phrases_text($idx)] ne ""} {
            set new [phrases_add_row ""]
            focus $::phrases_widget($new)
        }
    } else {
        focus $::phrases_widget([expr {$idx + 1}])
    }
    return break
}

proc phrases_on_edit {idx args} {
    phrases_sync_config
}

proc phrases_sync_config {} {
    set values {}
    for {set i 0} {$i < $::phrases_rows} {incr i} {
        lappend values [set ::phrases_text($i)]
    }
    while {[llength $values] && [lindex $values end] eq ""} {
        set values [lrange $values 0 end-1]
    }
    if {![info exists ::config(phrases)] || $::config(phrases) ne $values} {
        set ::config(phrases) $values
    }
}

proc phrases_copy {idx} {
    set text [set ::phrases_text($idx)]
    if {$text eq ""} return
    clipboard clear -displayof .
    clipboard append -displayof . -- $text
}
