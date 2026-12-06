#!/bin/bash
# Build XHC2Rescan.kext with Xcode's clang (no project). Usage: DEVELOPER_DIR=... ./build.sh [SDK_HEADERS_DIR]
set -e
cd "$(dirname "$0")"
SDK=${1:-../MacKernelSDK}
CXX=$(xcrun -f clang++); CC=$(xcrun -f clang)
FLAGS="-arch x86_64 -mkernel -nostdinc -fapple-kext -fno-builtin -fno-common -mmacosx-version-min=10.14 -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -DAPPLE -DNeXT -I$SDK/Headers -O2 -Wall"
mkdir -p build/XHC2Rescan.kext/Contents/MacOS
$CC  $FLAGS -c kmod_info.c -o build/kmod_info.o
$CXX $FLAGS -std=c++17 -fno-rtti -fno-exceptions -c XHC2Rescan.cpp -o build/XHC2Rescan.o
$CXX -arch x86_64 -nostdlib -Xlinker -kext -Xlinker -export_dynamic -mmacosx-version-min=10.14 build/kmod_info.o build/XHC2Rescan.o -L$SDK/Library/x86_64 -L$(xcrun --show-sdk-path)/usr/lib -lkmod -lkmodc++ -lcc_kext -o build/XHC2Rescan.kext/Contents/MacOS/XHC2Rescan
cp Info.plist build/XHC2Rescan.kext/Contents/Info.plist
echo built
