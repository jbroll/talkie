#!/bin/bash
# test-distros.sh KIT [SYSTEM...] - on each Linux system, in a container that has only the libraries the
# kit needs: --check, a transcription that must match the checkout's, and the window. Prints one line
# per system and exits 1 if any is not PASS. Needs podman, Xvfb, xwininfo, the built checkout
# (make -C src build), its models, and build/kit/tclsh9.1 from the build of KIT.
set -u
usage="usage: test-distros.sh KIT [SYSTEM...]"
kit=$(realpath -e "${1:?$usage}") || exit 2
shift
here=$(dirname "$(realpath "$0")")
repo=$(realpath "$here/../..")
logs=$repo/build/distros
name=talkie-distro-$$

apt='export DEBIAN_FRONTEND=noninteractive; apt-get update -q && apt-get install -y -q --no-install-recommends'
apt_libs='libstdc++6 libx11-6 libxft2 libxext6 libxrender1 libfontconfig1 libfreetype6 zlib1g fonts-dejavu-core'
dnf='dnf install -y -q --setopt=install_weak_deps=False'
dnf_libs='libstdc++ alsa-lib libX11 libXft libXext libXrender fontconfig freetype dejavu-sans-fonts'
zypper='zypper -n --gpg-auto-import-keys install --no-recommends'
zypper_libs='libstdc++6 libasound2 libX11-6 libXft2 libXext6 libXrender1 fontconfig libfreetype6 libz1 dejavu-fonts'

# system, image, command that installs the libraries
systems() {
    cat <<EOF
almalinux-8|docker.io/library/almalinux:8|$dnf $dnf_libs zlib
almalinux-9|docker.io/library/almalinux:9|$dnf $dnf_libs zlib
almalinux-10|docker.io/library/almalinux:10|$dnf $dnf_libs zlib-ng-compat
amazonlinux-2023|docker.io/library/amazonlinux:2023|$dnf $dnf_libs zlib
arch|docker.io/library/archlinux:latest|pacman -Syu --noconfirm gcc-libs alsa-lib libx11 libxft libxext libxrender fontconfig freetype2 zlib ttf-dejavu
debian-12|docker.io/library/debian:12|$apt $apt_libs libasound2
debian-13|docker.io/library/debian:13|$apt $apt_libs libasound2t64
fedora-43|docker.io/library/fedora:43|$dnf $dnf_libs zlib-ng-compat
fedora-44|docker.io/library/fedora:44|$dnf $dnf_libs zlib-ng-compat
opensuse-leap-15.6|docker.io/opensuse/leap:15.6|$zypper $zypper_libs
opensuse-leap-16.0|docker.io/opensuse/leap:16.0|$zypper $zypper_libs
opensuse-tumbleweed|docker.io/opensuse/tumbleweed:latest|$zypper $zypper_libs
ubuntu-20.04|docker.io/library/ubuntu:20.04|$apt $apt_libs libasound2
ubuntu-22.04|docker.io/library/ubuntu:22.04|$apt $apt_libs libasound2
ubuntu-24.04|docker.io/library/ubuntu:24.04|$apt $apt_libs libasound2t64
ubuntu-26.04|docker.io/library/ubuntu:26.04|$apt $apt_libs libasound2t64
void|ghcr.io/void-linux/void-glibc-full:latest|xbps-install -Syu xbps && xbps-install -y libstdc++ alsa-lib libX11 libXft libXext libXrender fontconfig freetype zlib dejavu-fonts-ttf
debian-12-broken-packages|docker.io/library/debian:12|$apt $apt_libs libasound2
EOF
}

# Waits for the kit's window on the display, and that it is still there a little later
window() {
    tclsh - "$1" "$2" <<'EOF'
lassign $argv stdin display container
proc shown {} {
    expr {![catch {exec xwininfo -display $::display -name Talkie} info] && [string match *IsViewable* $info]}
}
proc running {} {
    expr {![catch {exec podman inspect -f {{{.State.Running}}} $::container} r] && $r eq "true"}
}
set deadline [expr {[clock seconds] + 900}]
while {![shown]} {
    if {![running]} { puts "@window the container stopped before the window appeared"; exit 1 }
    if {[clock seconds] > $deadline} { puts "@window none after 900 s"; exit 1 }
    after 500
}
after 5000
if {![shown] || ![running]} { puts "@window gone 5 s after it appeared"; exit 1 }
EOF
}

run_system() {
    local system=$1 image=$2 install=$3
    local log=$logs/$system.log box=$name-$system image_tmp=localhost/$name:$system
    local xvfb xfd number failed=() out

    if ! timeout -k 30 900 podman run --timeout 900 --name "$box" "$image" sh -c "$install" >"$log" 2>&1 \
        || ! podman commit -q "$box" "$image_tmp" >>"$log" 2>&1; then
        podman rm -f "$box" >>"$log" 2>&1
        echo "SETUP-FAIL $system: the packages did not install, see $log"
        return 1
    fi
    podman rm "$box" >>"$log" 2>&1

    exec {xfd}< <(exec Xvfb -displayfd 1 -nolisten tcp -screen 0 1024x768x24 2>"$logs/$system.xvfb.log")
    xvfb=$!
    if ! read -r -t 60 number <&"$xfd"; then
        kill "$xvfb"
        podman rmi "$image_tmp" >>"$log" 2>&1
        echo "SETUP-FAIL $system: Xvfb did not start"
        return 1
    fi

    if ! podman run -d --timeout 900 --name "$box" --network=none -e "DISPLAY=:$number" \
        -v "/tmp/.X11-unix/X$number:/tmp/.X11-unix/X$number" \
        -v "$kit:/kit:ro" -v "$repo/build/kit/tclsh9.1:/tclsh:ro" \
        -v "$here/in-distro.sh:/in-distro.sh:ro" -v "$here/transcribe.tcl:/transcribe.tcl:ro" \
        -v "$repo/test_audio/voice-sample.wav:/sample.wav:ro" "${mounts[@]}" \
        "$image_tmp" sh /in-distro.sh "$system" >>"$log" 2>&1; then
        kill "$xvfb"
        podman rmi "$image_tmp" >>"$log" 2>&1
        echo "SETUP-FAIL $system: the container did not start, see $log"
        return 1
    fi

    window ":$number" "$box" >>"$log" || failed+=("no window")
    out=$logs/$system.out
    podman logs "$box" >"$out" 2>&1
    cat "$out" >>"$log"
    podman rm -f -t 2 "$box" >>"$log" 2>&1
    podman rmi "$image_tmp" >>"$log" 2>&1
    kill "$xvfb"
    exec {xfd}<&-

    grep -q '^@check-exit 0$' "$out" || failed+=("--check did not exit 0")
    [ "$(grep -cE '^(sherpa-onnx|vosk|whisper-cpp|whisper-ov): loads$' "$out")" = 4 ] || failed+=("not every engine loads")
    # --check exits 0 without libasound, which only the microphones need
    ! grep -q '^microphones: cannot list' "$out" || failed+=("--check cannot list microphones")
    grep -q '^@transcribe-exit 0$' "$out" || failed+=("transcription failed")
    grep '^@text ' "$out" | cmp -s - "$logs/expected" || failed+=("text differs from the checkout's")
    grep -q '^ERROR: whisper-ov model whisper-base.en-int8-ov is not installed$' "$out" || failed+=("no offer of the default model")
    grep -q '^ERROR: Talkie cannot type: .*/dev/uinput' "$out" || failed+=("no message about /dev/uinput")
    ! grep -q '^@fail ' "$out" || failed+=("$(grep '^@fail ' "$out" | cut -c7- | paste -sd';')")
    ! grep -q TRAPPED "$out" || failed+=("loaded a broken package")

    if [ ${#failed[@]} = 0 ]; then
        echo "PASS $system"
    else
        echo "FAIL $system: $(IFS=,; echo "${failed[*]}"), see $log"
        return 1
    fi
}

for tool in podman Xvfb xwininfo tclsh; do
    command -v $tool >/dev/null || { echo "test-distros.sh needs $tool" >&2; exit 2; }
done
[ -x "$repo/build/kit/tclsh9.1" ] || { echo "run tools/kit/build.sh first: no build/kit/tclsh9.1" >&2; exit 2; }

chosen=$(systems)
if [ $# != 0 ]; then
    chosen=$(for s in "$@"; do
        systems | grep "^$s|" || { echo "unknown system $s" >&2; exit 2; }
    done) || exit 2
fi

mounts=()
for model in whisper-ov/whisper-base.en-int8-ov whisper-cpp/ggml-base.en.bin vosk/vosk-model-en-us-0.22-lgraph \
    sherpa-onnx/sherpa-onnx-nemo-parakeet_tdt_ctc_110m-en-36000-int8; do
    real=$(realpath -e "$repo/models/$model") || exit 2
    mounts+=(-v "$real:/models/$model:ro")
done

rm -rf "$logs"
mkdir -p "$logs"
tclsh "$here/transcribe.tcl" "$repo" "$repo/models" "$repo/test_audio/voice-sample.wav" 2>"$logs/expected.log" \
    | grep '^@text ' >"$logs/expected"
if [ "${PIPESTATUS[0]}" != 0 ] || [ "$(wc -l <"$logs/expected")" != 4 ]; then
    echo "The checkout cannot transcribe the recording, see $logs/expected.log" >&2
    exit 2
fi

cleanup() {
    trap - EXIT INT TERM
    local pid
    for pid in $(jobs -rp); do pkill -P "$pid"; kill "$pid"; done 2>/dev/null
    podman ps -aq --filter "name=^$name-" | xargs -r podman rm -f -t 2 >/dev/null
    podman images -q "localhost/$name" | xargs -r podman rmi -f >/dev/null
}
trap cleanup EXIT
trap 'exit 130' INT TERM

status=0
running=0
while IFS='|' read -r -u 9 system image install; do
    if [ $running = 3 ]; then
        wait -n || status=1
        running=2
    fi
    run_system "$system" "$image" "$install" 9<&- &
    running=$((running + 1))
done 9<<<"$chosen"
for ((; running > 0; running--)); do wait -n || status=1; done
exit $status
