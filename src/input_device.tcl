# input_device.tcl - find the configured microphone among PortAudio's devices.

namespace eval ::audio {
    # ALSA numbers its cards afresh at each boot: "Webcam (hw:2,0)" may return as "Webcam (hw:3,0)".
    proc without_card {name} { regsub {\(hw:\d+,} $name "(hw:*," }

    # Returns the device's dict from pa::list_devices, or "" when it is not there.
    # An exact name wins, then the same name on another card, then part of a name.
    proc match_input {preferred devices} {
        set inputs [lmap d $devices { if {[dict getdef $d maxInputChannels 0] <= 0} continue; set d }]
        foreach same {
            {$name eq $preferred}
            {[without_card $name] eq [without_card $preferred]}
            {$preferred ne "" && [string first $preferred $name] >= 0}
        } {
            foreach d $inputs {
                set name [dict get $d name]
                if $same { return $d }
            }
        }
        return ""
    }
}
