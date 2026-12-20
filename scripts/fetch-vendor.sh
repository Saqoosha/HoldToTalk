#!/bin/bash
# Downloads the speaker recognition library and model into Vendor/ (not tracked).
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Vendor/lib
fetch() { # url sha256 destination
  if [ ! -f "$3" ]; then curl -fL --progress-bar -o "$3.part" "$1"; mv "$3.part" "$3"; fi
  echo "$2  $3" | shasum -a 256 -c -
}
R=https://github.com/k2-fsa/sherpa-onnx/releases/download
fetch $R/v2.0.4/sherpa-onnx-v2.0.4-osx-arm64-static-no-tts-lib.tar.bz2 c59422852f4af8d8efbc797785b9e0c0b09c973b2fc01020b375f33b08e71d2c Vendor/lib.tar.bz2
fetch https://raw.githubusercontent.com/k2-fsa/sherpa-onnx/v2.0.4/sherpa-onnx/c-api/c-api.h 584fab7e0a2e5efc2655fcf181f5949bf2fb506fbec0994c042cdf57b3ed277b Vendor/c-api.h
fetch $R/speaker-recongition-models/3dspeaker_speech_campplus_sv_zh_en_16k-common_advanced.onnx 53cab20ba8f2eb2f6e2d89ecc18e88ef3222169b61b4419cbc13666744a4574b Vendor/speaker.onnx
tar xjf Vendor/lib.tar.bz2 -C Vendor/lib --strip-components 2
fetch https://downloads.xiph.org/releases/speex/speexdsp-1.2.1.tar.gz 8c777343e4a6399569c72abc38a95b24db56882c83dbdb6c6424a5f4aeb54d3d Vendor/speexdsp.tar.gz


# Only the echo canceller is needed.
rm -rf Vendor/speexdsp; mkdir Vendor/speexdsp
tar xzf Vendor/speexdsp.tar.gz -C Vendor/speexdsp --strip-components 1
cat > Vendor/speexdsp/include/speex/speexdsp_config_types.h <<'H'
#include <stdint.h>
typedef int16_t spx_int16_t;
typedef uint16_t spx_uint16_t;
typedef int32_t spx_int32_t;
typedef uint32_t spx_uint32_t;
H
for f in mdf fftwrap smallft; do
  clang -c -O3 -w -arch arm64 -mmacosx-version-min=15.0 -DFLOATING_POINT -DUSE_SMALLFT -DEXPORT= \
    -IVendor/speexdsp/include Vendor/speexdsp/libspeexdsp/$f.c -o Vendor/speexdsp/$f.o
done
rm -f Vendor/lib/libspeexecho.a
ar rcs Vendor/lib/libspeexecho.a Vendor/speexdsp/*.o
