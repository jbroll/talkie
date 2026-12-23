#!/bin/sh
# in-distro.sh SYSTEM - the checks test-distros.sh runs inside a container, ending in the kit's window.
# The kit is /kit, its build's tclsh /tclsh, the models /models and the recording /sample.wav.
system=$1
export HOME=/root

if [ "$system" = almalinux-10 ]; then
    for f in /usr/lib64/libXss.so* /usr/lib/libXss.so*; do
        [ ! -e "$f" ] || echo "@fail $f is installed, so the window proves nothing about libXss"
    done
fi

# A json and a Thread that fail when loaded, wherever a system Tcl or a checkout would look
if [ "$system" = debian-12-broken-packages ]; then
    trap_index='package ifneeded json 99.0 {error TRAPPED-json}
package ifneeded json::write 99.0 {error TRAPPED-json-write}
package ifneeded Thread 99.0 {error TRAPPED-Thread}'
    for dir in /usr/lib /usr/lib64 /usr/local/lib /usr/share/tcltk /usr/lib/tcltk /usr/lib/tcl9.0 /usr/share/tcl9.0 \
        /usr/lib/x86_64-linux-gnu "$HOME/.local/lib/tcllib2.0" "$HOME/pkg/install/lib/thread3.0.5" \
        "$HOME/lib/tcl8/site-tcl" /trap; do
        mkdir -p "$dir/trap"
        echo "$trap_index" >"$dir/trap/pkgIndex.tcl"
    done
    for dir in /usr/share/tcltk/tcl9.0/tcl9/site-tcl /usr/local/lib/tcl9/site-tcl /usr/local/lib/tcl9/9.1; do
        mkdir -p "$dir"
        echo 'error TRAPPED-json-module' >"$dir/json-99.0.tm"
    done
    export TCLLIBPATH=/trap
    for package in json Thread; do
        echo "if {[catch {package require $package} e]} {puts \$e}" | /tclsh | grep -q "TRAPPED-$package" \
            || echo "@fail the broken $package package is not found by a plain tclsh"
    done
fi

# A default microphone, silent, so that the kit starts as it does on a desktop
echo "pcm.!default { type null }" >/etc/asound.conf

timeout -k 5 300 /kit --check 2>&1
echo "@check-exit $?"
timeout -k 5 600 /tclsh /transcribe.tcl "$HOME"/.cache/talkie/kit-* /models /sample.wav 2>&1
echo "@transcribe-exit $?"
# Not exec: timeout fails with status 125 as a container's first process on Fedora 44
timeout -k 5 300 /kit 2>&1
echo "@kit-exit $?"
