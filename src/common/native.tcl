# native.tcl - where a speech binding finds the headers and libraries it is built with.

# The kit's build sets TALKIE_NATIVE_LIBS; the kit then has the same libraries in lib/native/<name>.
proc native_library {name includes libdirs} {
    set rpaths $libdirs
    if {[info exists ::env(TALKIE_NATIVE_LIBS)]} {
        set libdirs [file join $::env(TALKIE_NATIVE_LIBS) $name]
        set includes [file join $libdirs include]
        set rpaths \$ORIGIN/../../../../../lib/native/$name
        # DT_RPATH: another copy in the user's LD_LIBRARY_PATH must not be loaded instead.
        critcl::ldflags -Wl,--disable-new-dtags
    }
    critcl::cflags {*}[lmap dir $includes { string cat -I $dir }]
    critcl::clibraries {*}[lmap dir $libdirs { string cat -L $dir }]
    critcl::ldflags {*}[lmap dir $rpaths { string cat -Wl,-rpath, $dir }]
}
