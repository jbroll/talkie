# output.tcl - Dedicated output thread for keyboard simulation
# Decouples uinput typing from audio callback and main thread

source [file join [file dirname [info script]] worker.tcl]

namespace eval ::output {
    variable worker_name "output"

    # Worker thread script (sent to worker thread)
    variable worker_script {
        package require Thread

        namespace eval ::output::worker {
            variable initialized 0
            variable main_tid ""
            variable can_type 0

            # Returns why nothing can be typed, or "". Text is shown either way
            proc init {main_tid_arg script_dir typing_delay device} {
                variable main_tid $main_tid_arg
                variable initialized
                variable can_type

                # Post-processing setup (textproc + feedback), formerly the GEC worker's job
                array set ::config { confidence_threshold 100 }
                package require json
                package require jbr::unix   ;# provides `cat` used by textproc_load_map
                package require jbr::pipe   ;# provides `pipe`/`|` used by textproc
                source [file join $script_dir textproc.tcl]
                source [file join $script_dir feedback.tcl]
                ::feedback::init

                set initialized 1

                lappend ::auto_path [file join $script_dir uinput lib uinput]
                try {
                    package require uinput
                    uinput::set_typing_delay $typing_delay
                    uinput::init $device
                    set can_type 1
                    return ""
                } on error {message} {
                    return $message
                }
            }

            proc type {text} {
                variable main_tid
                variable can_type
                if {!$can_type} return

                try {
                    uinput::type $text
                } on error {message} {
                    puts stderr "Output worker: typing error: $message"
                    return
                }
                set missing [lsort -unique [regexp -all -inline {[^ -~\t\n]} $text]]
                if {![llength $missing]} return
                set named [lmap c $missing {format "%s (U+%04X)" $c [scan $c %c]}]
                thread::send -async $main_tid [list ::audio::display_error \
                    "Not typed: [join $named ", "]. Talkie types only what a US keyboard has"]
            }

            # Post-process and type a final utterance.
            # Formerly split across the GEC worker's process_json/process_result.
            proc submit_final {text confidence vosk_ms {duration 0}} {
                variable initialized
                variable main_tid
                if {!$initialized} { return }

                # Killword filter (cheap, text-only; normalized: whisper
                # hallucinates " you" / "You." on silence at conf 100)
                set _norm [string trim [string tolower [regsub -all {\s+} [regsub -all {[.?!]+$} [string trim $text] ""] " "]]]
                if {$_norm in [list "" "the" "hm" "you" "thank you" "thanks for watching" "thank you for watching"]} {
                    thread::send -async $main_tid [list ::audio::display_partial ""]
                    return
                }

                # Utterance-level confidence filter
                if {$confidence < $::config(confidence_threshold)} {
                    puts stderr "OUTPUT-FILTER: conf $confidence < threshold $::config(confidence_threshold): $text"
                    thread::send -async $main_tid [list ::audio::display_partial ""]
                    return
                }

                # Vosk lgraph and the streaming Zipformer emit ALL-CAPS; lowercase
                # those so textproc's sentence-capitalization yields normal case.
                # Parakeet emits proper case + punctuation, so only lowercase text
                # that has no lowercase letters already.
                if {$text eq [string toupper $text]} {
                    set text [string tolower $text]
                }

                # Text processing (spacing, voice commands)
                set text [textproc $text]

                if {$text ne ""} {
                    ::feedback::inject $text
                    type $text
                }

                thread::send -async $main_tid [list ::audio::display_final $text $confidence $vosk_ms $duration]
            }

            # Reset textproc state (called when starting a new transcription)
            proc reset_textproc {} {
                catch { textproc_reset }
            }

            # Update a config value (e.g. confidence_threshold) from the main thread
            proc update_config {key value} {
                set ::config($key) $value
            }

            proc type_text {text} {
                variable initialized

                if {!$initialized} {
                    puts stderr "Output worker: not initialized, skipping text: $text"
                    return
                }

                type $text
            }

            proc set_delay {delay_ms} {
                variable can_type

                if {!$can_type} {
                    return
                }

                try {
                    uinput::set_typing_delay $delay_ms
                } on error {err info} {
                    puts stderr "Output worker: set_delay error: $err"
                }
            }

            proc close {} {
                variable can_type

                if {!$can_type} {
                    return
                }

                try {
                    uinput::cleanup
                    set can_type 0
                } on error {err info} {
                    puts stderr "Output worker: cleanup error: $err"
                }
            }
        }
    }

    # Initialize output thread
    proc initialize {} {
        variable worker_name
        variable worker_script

        # Get typing delay from config (default 10ms)
        set typing_delay 10
        if {[info exists ::config(typing_delay_ms)]} {
            set typing_delay $::config(typing_delay_ms)
        }

        try {
            ::worker::create $worker_name $worker_script
            set reason [::worker::send $worker_name [list ::output::worker::init \
                [thread::id] $::script_dir $typing_delay $::commands::uinput_device]]
        } on error {message} {
            ::worker::destroy $worker_name
            return [report "cannot type or show text: $message"]
        }
        set denied [::commands::uinput_error]
        if {$denied ne ""} { set reason $denied }
        if {$reason ne ""} {
            return [report "cannot type: $reason. https://apps.rkroll.com/talkie/ (\"Allow typing\") or docs/install.md says how to allow it"]
        }
        puts "✓ Output worker ready, typing delay ${typing_delay}ms"
    }

    proc report {message} {
        puts stderr "ERROR: Talkie $message"
        ::audio::display_error "Talkie $message"
    }

    # Asynchronously send text to output thread for typing
    proc type_async {text} {
        variable worker_name

        # Skip empty text
        if {$text eq ""} {
            return
        }

        # Log injection for feedback learning
        ::feedback::inject $text

        # Check if worker thread exists
        if {![::worker::exists $worker_name]} {
            puts stderr "Output thread not available, text dropped: $text"
            return
        }

        # Send text to worker thread (non-blocking)
        ::worker::send_async $worker_name [list ::output::worker::type_text $text]
    }

    # Update typing delay (synchronous, should be rare)
    proc set_typing_delay {delay_ms} {
        variable worker_name

        if {![::worker::exists $worker_name]} {
            return
        }

        ::worker::send $worker_name [list ::output::worker::set_delay $delay_ms]
    }

    # Worker thread ID (for the processing worker to send finals to)
    proc tid {} {
        variable worker_name
        return [::worker::tid $worker_name]
    }

    # Reset textproc state in the worker (new transcription starting)
    proc reset_textproc {} {
        variable worker_name
        if {[::worker::exists $worker_name]} {
            ::worker::send_async $worker_name {::output::worker::reset_textproc}
        }
    }

    # Push post-processing config (confidence_threshold) to the worker
    proc sync_config {} {
        variable worker_name
        if {![::worker::exists $worker_name]} {
            return
        }
        foreach key {confidence_threshold} {
            if {[info exists ::config($key)]} {
                ::worker::send_async $worker_name \
                    [list ::output::worker::update_config $key $::config($key)]
            }
        }
    }

    # Forward a single config change to the worker
    proc on_config_change {key value} {
        variable worker_name
        if {[::worker::exists $worker_name]} {
            ::worker::send_async $worker_name \
                [list ::output::worker::update_config $key $value]
        }
    }

    # Cleanup output thread
    proc cleanup {} {
        variable worker_name

        if {![::worker::exists $worker_name]} {
            return
        }

        puts "Cleaning up output thread..."

        # Close worker
        ::worker::send $worker_name {::output::worker::close}

        # Destroy worker
        ::worker::destroy $worker_name

        puts "Output thread cleanup complete"
    }
}
