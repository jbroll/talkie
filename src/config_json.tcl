proc config_json_encode {pairs} {
    catch {package require json::write}
    set fields {}
    foreach {key value} $pairs {
        if {$key eq "phrases"} {
            set value [json::write array-strings {*}$value]
        } elseif {![regexp {^(?:true|false|null)$} $value]
                  && ![regexp {^-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?$} $value]} {
            set value [json::write string $value]
        }
        lappend fields $key $value
    }
    return [json::write object {*}$fields]
}
