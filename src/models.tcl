# models.tcl - where models are on disk
namespace eval ::models {
    variable install [file dirname [file dirname [file normalize [info script]]]]

    proc data_home {} {
        expr {[info exists ::env(XDG_DATA_HOME)] && $::env(XDG_DATA_HOME) ne ""
            ? $::env(XDG_DATA_HOME)
            : [file join $::env(HOME) .local share]}
    }

    proc root {} {
        variable install
        if {[info exists ::env(TALKIE_MODELS)] && $::env(TALKIE_MODELS) ne ""} {
            return [file normalize $::env(TALKIE_MODELS)]
        }
        if {[info exists ::kit_id]} { return [file normalize [file join [data_home] talkie models]] }
        return [file join $install models]
    }

    proc path {model_dir name} { file join [root] $model_dir $name }

    # Silero is small and ships with the installation, whatever the root is
    proc silero {} {
        variable install
        file join $install models vad silero_vad_16k.xml
    }
}
