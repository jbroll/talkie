# Whether the desktop is set to light or dark
namespace eval ::appearance {
    proc run {args} {
        if {[auto_execok [lindex $args 0]] eq ""} { return "" }
        if {[catch {exec -ignorestderr {*}$args 2>/dev/null} out]} { return "" }
        return $out
    }

    # Read is deprecated in favor of ReadOne, but older portals have only Read
    proc portal {} {
        set name org.freedesktop.portal.Desktop
        set path /org/freedesktop/portal/desktop
        set method org.freedesktop.portal.Settings.Read
        set out [run gdbus call --session --timeout 1 --dest $name --object-path $path \
            --method $method org.freedesktop.appearance color-scheme]
        if {$out eq ""} {
            set out [run dbus-send --session --print-reply --reply-timeout=1000 --dest=$name $path \
                $method string:org.freedesktop.appearance string:color-scheme]
        }
        if {![regexp {uint32 ([12])\M} $out -> value]} { return "" }
        return [dict get {1 dark 2 light} $value]
    }

    proc from_theme {name} {
        if {$name eq ""} { return "" }
        return [expr {[string match -nocase *dark* $name] ? "dark" : "light"}]
    }

    proc xfce {} { from_theme [run xfconf-query -c xsettings -p /Net/ThemeName] }

    proc gnome {} {
        switch -glob [run gsettings get org.gnome.desktop.interface color-scheme] {
            *prefer-dark*  { return dark }
            *prefer-light* { return light }
        }
        from_theme [run gsettings get org.gnome.desktop.interface gtk-theme]
    }

    proc mode {} {
        set desktop ""
        if {[info exists ::env(XDG_CURRENT_DESKTOP)]} { set desktop $::env(XDG_CURRENT_DESKTOP) }
        set sources [list portal [expr {[string match -nocase *xfce* $desktop] ? "xfce" : "gnome"}]]
        foreach source $sources {
            set mode [$source]
            if {$mode ne ""} { return $mode }
        }
        return light
    }
}
