#!/bin/bash
# build-in-container.sh - compile everything and assemble the kit.
# /sources holds the verified sources, /whisper.cpp its build, /kit this folder; the result goes to /out.
set -eo pipefail
source /opt/rh/gcc-toolset-14/enable
set -u

prefix=/opt/talkie-kit-build
vfs=/out/vfs
payload=$vfs/payload
lib=$payload/lib
native=/build/native
export PATH=$prefix/bin:$PATH MAKEFLAGS=-j6

run() { "$@" >>/out/build.log 2>&1 || { tail -40 /out/build.log | cut -c1-300; echo "FAILED: $*" >&2; exit 1; }; }

for name in tcl tk thread critcl jbr.tcl tcllib portaudio; do
    mkdir -p /build/$name
    tar -xf /sources/$name -C /build/$name --strip-components=1
done
for name in openvino openvino-genai openvino-tokenizers vosk; do
    unzip -q /sources/$name -d /build/$name
done
mkdir -p /build/talkie $lib $payload/src $payload/tools $payload/models/{vad,sherpa-onnx}
tar -xf /sources/talkie.tar -C /build/talkie

echo "Building Tcl and Tk"
cd /build/tcl/unix
run ./configure --prefix=$prefix --disable-shared --disable-rpath
run make
run make install-binaries install-libraries install-headers
cd /build/tk/unix
run ./configure --prefix=$prefix --with-tcl=/build/tcl/unix --enable-shared --disable-xss --disable-rpath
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

echo "Collecting the speech libraries"
mkdir -p $native/{openvino,vosk/include,sherpa-onnx}
cd /build/openvino/openvino/libs
mv libopenvino{,_c,_ir_frontend}.so.2641 libopenvino_intel_{cpu,npu}_plugin.so libtbb.so.12 libtbbbind_2_5.so.3 \
    libtbbmalloc.so.2 libhwloc.so.15 $native/openvino
mv ../include $native/openvino
# GenAI looks for the tokenizers library beside itself
mv /build/openvino-genai/openvino_genai/libopenvino_genai.so.2641 $native/openvino
mv /build/openvino-tokenizers/openvino_tokenizers/lib/libopenvino_tokenizers.so $native/openvino
tar -xf /sources/openvino-genai-headers -C $native/openvino/include --strip-components=4 --wildcards '*/src/cpp/include'
mv /build/vosk/vosk/libvosk.so $native/vosk
cp /sources/vosk_api.h $native/vosk/include
tar -xf /sources/sherpa-onnx -C $native/sherpa-onnx --strip-components=1 --wildcards '*/include' '*/lib'
mv $native/sherpa-onnx/lib/lib{sherpa-onnx-c-api,onnxruntime}.so $native/sherpa-onnx
ln -s /whisper.cpp $native/whisper.cpp
for name in openvino vosk sherpa-onnx whisper.cpp; do mkdir -p $lib/native/$name; done
cp $native/openvino/*.so* $lib/native/openvino
cp $native/vosk/*.so $lib/native/vosk
cp $native/sherpa-onnx/*.so $lib/native/sherpa-onnx
# The zip has no links, so each library goes in once, under the name it is loaded by
cp -L $native/whisper.cpp/{*.so.1,libggml-cpu-*.so,libggml-vulkan.so} $lib/native/whisper.cpp
# The OpenVINO, Vosk and whisper.cpp libraries come stripped
strip --strip-unneeded $lib/*.so $lib/thread3.0.5/*.so $lib/native/sherpa-onnx/*.so

echo "Building the bindings"
mkdir -p /build/critcl/lib/critcl/critcl_c/tcl9.1
cp $prefix/include/{tcl,tclDecls,tclPlatDecls,tk,tkDecls,tkPlatDecls}.h /build/critcl/lib/critcl/critcl_c/tcl9.1
# critcl would make every folder it links from a run path
sed -i 's/^link_rpath .*/link_rpath/' /build/critcl/lib/critcl/Config
critcl="tclsh9.1 /build/critcl/main.tcl"
export TALKIE_TCL_LIB=$prefix/lib TALKIE_NATIVE_LIBS=$native TALKIE_PORTAUDIO=$prefix
export TALKIE_PORTAUDIO_LIBS="$prefix/lib/libportaudio.a -lasound -lm -lpthread"
for name in pa audio uinput ov vosk sherpa whispercpp; do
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
cp /build/talkie/talkie.map /sources/version $payload
cp /build/talkie/src/*.tcl $payload/src
rm $payload/src/test_*.tcl
cp /build/talkie/tools/calibrate-vad.tcl $payload/tools
cp /sources/silero_vad_16k.* $payload/models/vad
tar -xf /sources/parakeet-110m -C $payload/models/sherpa-onnx --exclude=test_wavs
chown -R root:root $payload/models
cp -r /sources/licenses $payload
# CC BY asks for the author and the changes
sed -i '1i Parakeet TDT-CTC 110M by NVIDIA, https://huggingface.co/nvidia/parakeet-tdt_ctc-110m\nThe sherpa-onnx project converted it to ONNX with 8-bit weights.\n' $payload/licenses/parakeet-110m
for name in tcl tk thread critcl tcllib; do cp /build/$name/license.terms $payload/licenses/$name; done
cp /build/portaudio/LICENSE.txt $payload/licenses/portaudio
for name in talkie jbr.tcl; do cp /build/$name/LICENSE $payload/licenses/$name; done
cp -r /build/openvino/*.dist-info/licenses $payload/licenses/openvino
for name in openvino-genai openvino-tokenizers; do
    mkdir $payload/licenses/$name
    cp /build/$name/*.dist-info/{LICENSE,third-party-programs.txt} $payload/licenses/$name
done
tar -xOf /sources/whisper.cpp --wildcards --no-wildcards-match-slash '*/LICENSE' >$payload/licenses/whisper.cpp
tar -xOf /sources/vulkan-headers --wildcards --no-wildcards-match-slash '*/LICENSE.md' >$payload/licenses/vulkan-headers
/kit/source-addresses.sh /kit/sources.txt >$payload/licenses/source-addresses
find $payload -name teapot.txt -delete  # names the build machine and date
cp /kit/main.tcl $vfs

# zipfs mkimg replaces the zip attached to tclsh, which holds Tcl's own library
cp $prefix/bin/tclsh9.1 /out
# unzip exits 1 to warn about the program in front of the zip
unzip -q /out/tclsh9.1 'tcl_library/*' -d $vfs >>/out/build.log 2>&1 || [ $? = 1 ]

/kit/check-symbols.sh /out
/kit/check-paths.sh /out
cd /out
find vfs tclsh9.1 -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum | cut -c1-16 >/build/kit-id
mv /build/kit-id $vfs
echo 'zipfs mkimg /out/talkie /out/vfs /out/vfs "" /out/tclsh9.1' >/build/image.tcl
tclsh9.1 /build/image.tcl
