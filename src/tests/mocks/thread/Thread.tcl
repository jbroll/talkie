# Mock Thread package - lets engine.tcl / worker.tcl load in the test
# interpreter, which has no native Thread extension.
#
# Synchronous thread::send evaluates the script in the caller (good enough
# for a single-interpreter test); asynchronous send only records the call so
# tests can assert what a worker would have been asked to do.
package provide Thread 2.8

namespace eval ::thread {
    variable calls {}
    variable next_id 0
}

proc ::thread::id {} { return main }

proc ::thread::send {args} {
    variable calls
    set async 0
    if {[lindex $args 0] eq "-async"} {
        set async 1
        set args [lrange $args 1 end]
    }
    set tid [lindex $args 0]
    set script [lindex $args 1]
    lappend calls [dict create async $async tid $tid script $script]
    if {$async} { return }
    return [uplevel #0 $script]
}

proc ::thread::exists {tid} { return 1 }

proc ::thread::create {script} {
    variable next_id
    return "mock_thread_[incr next_id]"
}

proc ::thread::release {tid} { return }
proc ::thread::wait {} { return }

proc ::thread::calls {} {
    variable calls
    return $calls
}

proc ::thread::clear_calls {} {
    variable calls
    set calls {}
}
