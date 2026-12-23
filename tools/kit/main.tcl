# main.tcl - unpack the kit to the cache folder and run Talkie from there

# Talkie prints characters that a plain C locale cannot, which is otherwise an error
foreach channel {stdout stderr} { fconfigure $channel -profile replace }

namespace eval ::kit {
    variable id [string trim [readFile //zipfs:/app/kit-id]]
    variable cache [file normalize [file join [expr {
        [info exists ::env(XDG_CACHE_HOME)] && $::env(XDG_CACHE_HOME) ne ""
            ? $::env(XDG_CACHE_HOME) : [file join $::env(HOME) .cache]}] talkie]]
    variable folder [file join $cache kit-$id]
    variable script [file join $folder src talkie.tcl]
}

proc ::kit::fail {message} {
    puts stderr $message
    exit 1
}

proc ::kit::copy {from to} {
    file mkdir $to
    foreach f [glob -nocomplain -directory $from *] {
        set target [file join $to [file tail $f]]
        if {[file isdirectory $f]} { copy $f $target } else { file copy $f $target }
    }
}

proc ::kit::unpack {} {
    variable id
    variable cache
    variable folder
    puts stderr "Talkie: unpacking to $folder"
    set tmp $folder.[pid]
    set new [file join $tmp kit-$id]
    set failed [catch {
        file mkdir $cache
        file delete -force $tmp
        copy //zipfs:/app/payload $new
        file attributes [file join $new src talkie.tcl] -permissions 0755
        # Naming the parent makes this fail, not nest, when another start got there first
        file rename $new $cache
    } message]
    catch {file delete -force $tmp}
    if {$failed && ![file isdirectory $folder]} { fail "Talkie cannot unpack to $cache: $message" }
}

# The memory maps of every process, which name the libraries it loaded
proc ::kit::maps {} {
    set maps ""
    foreach f [glob -nocomplain -directory /proc -tails {[0-9]*}] {
        catch {append maps [readFile /proc/$f/maps binary]}
    }
    return $maps
}

proc ::kit::in_use {dir maps} {
    # kit-<id>.<pid> is being unpacked or removed by that process
    if {[regexp {\.(\d+)$} $dir -> pid]} { return [file exists /proc/$pid] }
    set real [file dirname [file normalize [file join $dir _]]]
    expr {[string first [encoding convertto [encoding system] $real/] $maps] >= 0}
}

proc ::kit::remove_old {} {
    variable cache
    variable folder
    set old [lmap dir [glob -nocomplain -types d -directory $cache kit-*] {
        # Another start may remove a folder at any point
        if {$dir eq $folder || [catch {file type $dir} type] || $type ne "directory"} continue
        set dir
    }]
    if {![llength $old]} return
    set maps [maps]
    foreach dir $old {
        if {[in_use $dir $maps]} continue
        try {
            # Renamed first, so that a deletion cut short never looks like a whole kit
            file rename $dir $dir.[pid]
            file delete -force $dir.[pid]
        } on error {message} {
            if {[file exists $dir] || [file exists $dir.[pid]]} { puts stderr "Talkie: cannot remove $dir: $message" }
        }
    }
}

if {![file isdirectory $::kit::folder]} { ::kit::unpack }
# Its owner could change what runs here
if {![file owned $::kit::folder]} {
    ::kit::fail "Talkie does not start from $::kit::folder: it belongs to another user. Set XDG_CACHE_HOME to a folder of your own and start Talkie again"
}
if {![file exists $::kit::script]} {
    ::kit::fail "Talkie cannot start: $::kit::script is missing. Delete $::kit::folder and start Talkie again"
}
# access(2) denies execution on a noexec mount, where no library could load
if {![file executable $::kit::script]} {
    ::kit::fail "Talkie cannot run from $::kit::cache: it is mounted noexec, or $::kit::script is not executable"
}
set ::env(TALKIE_KIT_ID) $::kit::id
set ::env(TALKIE_PROGRAM) [lindex [split [readFile /proc/self/cmdline] \0] 0]
set argv0 $::kit::script
source $argv0
::kit::remove_old
