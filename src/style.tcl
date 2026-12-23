# Fonts, colors and the Sun Valley theme, light or dark as the desktop is
source [file join [file dirname [info script]] appearance.tcl]

namespace eval ::style {
    variable mode ""
    variable checked 0
    variable colors
    array set colors {
        light,dim #6b6b6b  light,panel #ffffff  light,line #d9d9d9  light,ok #0f7b0f  light,busy #9d5d00  light,error #c42b1c
        dark,dim  #9a9a9a  dark,panel  #242424  dark,line  #3a3a3a  dark,ok  #6ccb5f  dark,busy  #fce100  dark,error  #ff99a4
    }

    # The theme names these fonts but leaves them to the program
    proc fonts {} {
        set font [font actual TkDefaultFont]
        set size [dict get $font -size]
        font create SunValleyBodyFont {*}$font
        font create SunValleyCaptionFont {*}[dict replace $font -size [expr {$size < 0 ? min($size + 2, -1) : max($size - 1, 1)}]]
        font create StyleStrongFont {*}[dict replace $font -weight bold]
        font create StyleItalicFont {*}[dict replace $font -slant italic]
    }

    # A color of the theme (bg, fg, accent...) or one of Talkie's own
    proc color {name} {
        variable mode
        variable colors
        if {[info exists colors($mode,$name)]} { return $colors($mode,$name) }
        return [set ::ttk::theme::sv_${mode}::colors(-$name)]
    }

    proc use {new} {
        variable mode
        if {$new eq $mode} return
        set mode $new
        ttk::style theme use sun-valley-$mode
        ttk::style configure . -background [color bg] -foreground [color fg] -troughcolor [color bg] \
            -focuscolor [color selbg] -selectbackground [color selbg] -selectforeground [color selfg] \
            -insertwidth 1 -insertcolor [color fg] -fieldbackground [color bg] -font SunValleyBodyFont \
            -borderwidth 0 -relief flat
        ttk::style map . -foreground [list disabled [color disfg]]
        foreach {style name font} {
            Head  fg    StyleStrongFont       Dim  dim  SunValleyCaptionFont  Error   error SunValleyBodyFont
            Idle  dim   SunValleyBodyFont     Busy busy SunValleyBodyFont     Listening ok  SunValleyBodyFont
        } { ttk::style configure $style.TLabel -foreground [color $name] -font $font }
        # The widgets that Ttk does not have take their colors from the palette
        tk_setPalette background [color bg] foreground [color fg] highlightColor [color selbg] \
            selectBackground [color selbg] selectForeground [color selfg] \
            activeBackground [color selbg] activeForeground [color selfg]
        clear_labels .
        download_icon
    }

    # tk_setPalette gives Ttk labels a color of their own, which hides their style's
    proc clear_labels {w} {
        if {[winfo class $w] eq "TLabel"} { $w configure -foreground "" -background "" }
        foreach child [winfo children $w] { clear_labels $child }
    }

    proc download_icon {} {
        image create photo download_icon -format [list svg -scaletoheight [font metrics SunValleyBodyFont -linespace]] \
            -data [string map [list @COLOR@ [color fg]] {
                <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16" fill="none" stroke="@COLOR@" stroke-width="1.8">
                <path d="M8 1.5V10.5M4 6.8L8 10.8L12 6.8M2 10.5V14.2H14V10.5"/></svg>
            }]
    }

    # A text or list box with the colors of the current theme, now and after a change
    proc panel {w} {
        $w configure -background [color panel] -foreground [color fg] -font SunValleyBodyFont -relief flat -borderwidth 0 \
            -highlightthickness 1 -highlightbackground [color line] -highlightcolor [color line] \
            -selectbackground [color selbg] -selectforeground [color selfg]
        if {[winfo class $w] eq "Text"} {
            $w configure -padx 12 -pady 10 -insertbackground [color fg]
            $w tag configure when -foreground [color dim] -font SunValleyCaptionFont
            $w tag configure now -foreground [color dim] -font StyleItalicFont
            $w tag configure error -foreground [color error]
        }
        bind $w <<ThemeChanged>> {::style::panel %W}
        return $w
    }

    # The desktop has no signal that Tcl can hear, so the setting is read when a window gets the focus
    proc check {} {
        variable checked
        set now [clock milliseconds]
        if {$now - $checked < 2000} return
        use [::appearance::mode]
        set checked [clock milliseconds]
        # A portal that hangs would stop the window each time
        if {$checked - $now > 500} { set checked Inf }
    }

}

::style::fonts
source [file join [file dirname [info script]] theme light.tcl]
source [file join [file dirname [info script]] theme dark.tcl]
::style::check
