# about.tcl - the About window: version, website and the licenses of what is included
namespace eval ::about {
    # A kit's licenses/ and a checkout's LICENSE are beside src/
    variable root [file dirname [file dirname [file normalize [info script]]]]
    variable url https://apps.rkroll.com/talkie/
    variable heading ""
    variable names {}
    variable paths {}
    variable error ""

    proc components {} {
        variable root
        if {![info exists ::kit_id]} {
            return [list [list sun-valley-theme [file join $root src theme LICENSE]] [list talkie [file join $root LICENSE]]]
        }
        lsort -index 0 [files [file join $root licenses]]
    }

    proc files {dir {prefix ""}} {
        concat {*}[lmap name [glob -nocomplain -tails -directory $dir *] {
            set path [file join $dir $name]
            if {[file isdirectory $path]} { files $path $prefix$name/ } else { list [list $prefix$name $path] }
        }]
    }

    proc show {} {
        if {[winfo exists .about]} {
            wm deiconify .about
            raise .about
            focus -force .about
            return
        }
        variable heading
        variable names
        variable paths
        variable error ""
        if {[catch {::commands::version} version]} { puts stderr "Cannot tell the version: $version" }
        set heading "Talkie $version"
        set names {}
        set paths {}
        foreach component [components] {
            lassign $component name path
            lappend names $name
            lappend paths $path
        }
        build
        ::tk::PlaceWindow .about widget .
        focus -force .about
    }

    proc build {} {
        toplevel .about
        wm withdraw .about
        wm title .about "About Talkie"
        grid [row .about.x -sticky news {
            -sticky news
            ttk::label .heading -wraplength 600 -style Head.TLabel - - - &
            entry .link - - - &
            ttk::label .copyright -text "MIT License, Copyright (c) 2024-2026 John Roll" - - - &
            ttk::label .error -style Error.TLabel - - - &
            ttk::label .included -text "Included components. Choose one to read its license." - - - &
            -rowweight 1
            listbox .list -width 0 -height 20 -exportselection 0
            ttk::scrollbar .names -command "%w.list yview"
            text .text -width 80 -height 20 -wrap word -state disabled
            ttk::scrollbar .lines -command "%w.text yview"
        }] -sticky news -padx 14 -pady 14
        ::style::panel .about.x.list
        ::style::panel .about.x.text
        grid configure .about.x.heading .about.x.link .about.x.copyright .about.x.error .about.x.included -pady {0 6}
        grid rowconfigure .about 0 -weight 1
        grid columnconfigure .about 0 -weight 1
        grid columnconfigure .about.x 2 -weight 1
        # The layout takes a value with "::" in it as a message binding, so these are set here
        .about.x.heading configure -textvariable ::about::heading
        .about.x.error configure -textvariable ::about::error
        .about.x.list configure -listvariable ::about::names -yscrollcommand {.about.x.names set}
        .about.x.text configure -yscrollcommand {.about.x.lines set}
        bind .about.x.list <<ListboxSelect>> ::about::choose
        make_link .about.x.link
        bind .about <FocusIn> { if {"%W" eq ".about"} { ::style::check } }
    }

    # An entry, so that the address can be selected and copied when no browser opens
    proc make_link {link} {
        variable url
        $link configure -textvariable ::about::url -state readonly -relief flat -borderwidth 0 -highlightthickness 0 \
            -cursor hand2 \
            -font [concat [font actual SunValleyBodyFont] {-underline 1}] -width [string length $url]
        color_link $link
        bind $link <<ThemeChanged>> {::about::color_link %W}
        bind $link <ButtonRelease-1> {::about::follow %W}
        bind $link <Return> ::about::open_url
    }

    proc color_link {link} {
        $link configure -readonlybackground [::style::color bg] -foreground [::style::color accent]
    }

    proc read_license {path} {
        set channel [open $path]
        # tcl8 reads a byte that is not UTF-8 as Latin-1 instead of raising an error
        fconfigure $channel -encoding utf-8 -profile tcl8
        try { read $channel } finally { close $channel }
    }

    proc choose {} {
        variable paths
        variable error
        set index [.about.x.list curselection]
        if {$index eq ""} return
        set license ""
        set error ""
        try {
            set license [read_license [lindex $paths $index]]
        } on error {message} {
            set error "Cannot read the license: $message"
            puts stderr $error
        }
        .about.x.text configure -state normal
        .about.x.text delete 1.0 end
        .about.x.text insert end $license
        .about.x.text configure -state disabled
    }

    # The end of a drag that selected part of the address is not a click
    proc follow {link} {
        if {![$link selection present]} open_url
    }

    proc open_url {} {
        variable url
        variable error ""
        # sh holds the pipe, not the browser, which may run as long as it likes
        set pipe [open |[list sh -c {xdg-open "$1" >/dev/null 2>&1; echo $?} sh $url]]
        fileevent $pipe readable [list ::about::opened $pipe]
    }

    proc opened {pipe} {
        variable error
        gets $pipe status
        close $pipe
        if {$status == 0} return
        set why [expr {$status == 127 ? "is not installed" : "failed with status $status"}]
        set error "Cannot open the browser: xdg-open $why"
        puts stderr $error
    }
}
