#!/bin/bash
# build-in-container.sh - compile everything and assemble the kit.
# /sources holds the verified sources, /kit this folder; the result goes to /out.
set -eo pipefail
source /opt/rh/gcc-toolset-14/enable
set -u

prefix=/opt/talkie-kit-build
vfs=/out/vfs
payload=$vfs/payload
lib=$payload/lib
export PATH=$prefix/bin:$PATH MAKEFLAGS=-j6

run() { "$@" >>/out/build.log 2>&1 || { tail -40 /out/build.log | cut -c1-300; echo "FAILED: $*" >&2; exit 1; }; }

for name in tcl tk thread critcl jbr.tcl tcllib portaudio; do
    mkdir -p /build/$name
    tar -xf /sources/$name -C /build/$name --strip-components=1
done
mkdir -p /build/talkie $lib $payload/src $payload/tools $payload/models/vad
tar -xf /sources/talkie.tar -C /build/talkie

echo "Building Tcl and Tk"
cd /build/tcl/unix
run ./configure --prefix=$prefix --disable-shared
run make
run make install-binaries install-libraries install-headers
cd /build/tk/unix
run ./configure --prefix=$prefix --with-tcl=/build/tcl/unix --enable-shared
run make
run make install-binaries install-libraries install-headers
cp -r $prefix/lib/libtcl9tk9.1.so $prefix/lib/tk9.1 $lib

echo "Building Thread"
cd /build/thread
# The source release leaves out the install script its Makefile calls
mkdir -p tclconfig
cp /build/tcl/unix/install-sh tclconfig
run ./configure --prefix=$prefix --with-tcl=/build/tcl/unix
run make
run make install-binaries install-libraries
cp -r $prefix/lib/thread3.0.5 $lib

echo "Building PortAudio"
cd /build/portaudio
run ./configure --prefix=$prefix --disable-shared --with-pic --with-alsa --without-jack --without-oss
run make -j1
run make -j1 install

echo "Building the bindings"
mkdir -p /build/critcl/lib/critcl/critcl_c/tcl9.1
cp $prefix/include/{tcl,tclDecls,tclPlatDecls,tk,tkDecls,tkPlatDecls}.h /build/critcl/lib/critcl/critcl_c/tcl9.1
critcl="tclsh9.1 /build/critcl/main.tcl"
export TALKIE_TCL_LIB=$prefix/lib TALKIE_PORTAUDIO=$prefix
export TALKIE_PORTAUDIO_LIBS="$prefix/lib/libportaudio.a -lasound -lm -lpthread"
for name in pa audio uinput; do
    run make -C /build/talkie/src/$name CRITCL="$critcl"
    mkdir -p $payload/src/$name/lib
    cp -r /build/talkie/src/$name/lib/$name $payload/src/$name/lib
done
cd /build/jbr.tcl/tkx
run $critcl -force -pkg -libdir lib TkX.tcl
cp -r lib/TkX $lib

echo "Assembling"
mkdir $lib/jbr $lib/tcllib
for name in unix filewatch print pipe layout/layout layout/layoutoption layout/layoutdialog layout/layoutoptmenu; do
    cp /build/jbr.tcl/$name.tcl $lib/jbr/${name##*/}-1.0.tm
done
cp /build/tcllib/modules/json/*.tcl $lib/tcllib
cp /build/talkie/talkie.map $payload
cp /build/talkie/src/*.tcl $payload/src
rm $payload/src/test_*.tcl
cp /build/talkie/tools/calibrate-vad.tcl $payload/tools
cp /sources/silero_vad_16k.* $payload/models/vad
find $payload -name teapot.txt -delete  # names the build machine and date
cp /kit/main.tcl $vfs

# zipfs mkimg replaces the zip attached to tclsh, which holds Tcl's own library
cp $prefix/bin/tclsh9.1 /out
# unzip exits 1 to warn about the program in front of the zip
unzip -q /out/tclsh9.1 'tcl_library/*' -d $vfs >>/out/build.log 2>&1 || [ $? = 1 ]

if grep -rl /home/ $vfs /out/tclsh9.1; then
    echo "These files name a folder under /home" >&2
    exit 1
fi
cd /out
find vfs tclsh9.1 -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum | cut -c1-16 >/build/kit-id
mv /build/kit-id $vfs
echo 'zipfs mkimg /out/talkie /out/vfs /out/vfs "" /out/tclsh9.1' >/build/image.tcl
tclsh9.1 /build/image.tcl
