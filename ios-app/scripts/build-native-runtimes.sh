#!/usr/bin/env bash
set -euo pipefail

# 在 macOS 上为 Tsumigeya iOS 交叉编译原生 C++ 引擎运行库（XCFramework）：
#   - MkxpzIOS.xcframework      (RPG Maker XP / VX / VX Ace)
#   - ONScripterIOS.xcframework (NScripter / ONScripter)
#   - Krkrsdl2IOS.xcframework   (KiriKiri / KAG)
#
# 产物输出到 ios-app/Frameworks/；在 Xcode 中将生成的 .xcframework 添加到
# TsumigeyaIOS 的 Frameworks, Libraries, and Embedded Content 后，
# NativeRuntimeBridge.swift 会通过 #if canImport(...) 自动激活对应引擎。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
IOS_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
WORK_DIR="/tmp/tsmg-ios-native-build"
OUT_DIR="$IOS_ROOT/Frameworks"

TARGET="${1:-all}" # mkxpz | onscripter | krkrsdl2 | all

require_cmd() {
    if ! command -v "$1" >/dev/null 2>&1; then
        echo "缺少必要工具: $1" >&2
        exit 1
    fi
}

require_cmd xcodebuild
require_cmd cmake
require_cmd git

mkdir -p "$WORK_DIR" "$OUT_DIR"

build_onscripter() {
    echo "==> 构建 ONScripterIOS.xcframework (arm64 iphoneos + iphonesimulator)"
    local src="$WORK_DIR/onscripter-src"
    if [ ! -d "$src" ]; then
        git clone --depth 1 https://github.com/YuriSizuku/OnscripterYuri.git "$src"
    fi

    for sdk in iphoneos iphonesimulator; do
        local build_dir="$WORK_DIR/build-onscripter-$sdk"
        local archs="arm64"
        cmake -S "$src" -B "$build_dir" -G Xcode \
            -DCMAKE_SYSTEM_NAME=iOS \
            -DCMAKE_OSX_SYSROOT="$sdk" \
            -DCMAKE_OSX_ARCHITECTURES="$archs" \
            -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 \
            -DBUILD_SHARED_LIBS=OFF
        cmake --build "$build_dir" --config Release -- -sdk "$sdk" CODE_SIGNING_ALLOWED=NO
    done

    echo "ONScripter 静态库编译完成，请按需用 xcodebuild -create-xcframework 封装到 $OUT_DIR/ONScripterIOS.xcframework"
}

build_mkxpz() {
    echo "==> 构建 MkxpzIOS.xcframework (arm64 iphoneos + iphonesimulator)"
    local src="$WORK_DIR/mkxp-z-src"
    if [ ! -d "$src" ]; then
        git clone --depth 1 https://github.com/mkxp-z/mkxp-z.git "$src"
    fi

    echo "提示：mkxp-z 依赖 Ruby 3.x / SDL2 / ANGLE / PhysFS / Vorbis / Pixman 的 iOS 静态库。"
    echo "源码已准备在: $src"
    echo "请先准备对应 iOS 静态依赖前缀（DEPS_PREFIX），再执行 meson cross-compile 并将产物封装为："
    echo "  $OUT_DIR/MkxpzIOS.xcframework"
}

build_krkrsdl2() {
    echo "==> 构建 Krkrsdl2IOS.xcframework (arm64 iphoneos + iphonesimulator)"
    local src="$WORK_DIR/krkrsdl2-src"
    if [ ! -d "$src" ]; then
        git clone --depth 1 --recursive https://github.com/krkrsdl2/krkrsdl2.git "$src"
    fi

    for sdk in iphoneos iphonesimulator; do
        local build_dir="$WORK_DIR/build-krkrsdl2-$sdk"
        cmake -S "$src" -B "$build_dir" -G Xcode \
            -DCMAKE_SYSTEM_NAME=iOS \
            -DCMAKE_OSX_SYSROOT="$sdk" \
            -DCMAKE_OSX_ARCHITECTURES="arm64" \
            -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 \
            -DBUILD_SHARED_LIBS=OFF
        cmake --build "$build_dir" --config Release -- -sdk "$sdk" CODE_SIGNING_ALLOWED=NO
    done

    echo "krkrsdl2 静态库编译完成，请连同 NativeBridges/Krkrsdl2IOS 用 xcodebuild -create-xcframework 封装到 $OUT_DIR/Krkrsdl2IOS.xcframework"
}

case "$TARGET" in
    onscripter) build_onscripter ;;
    mkxpz) build_mkxpz ;;
    krkrsdl2) build_krkrsdl2 ;;
    all)
        build_onscripter
        build_mkxpz
        build_krkrsdl2
        ;;
    *)
        echo "用法: $0 [all|mkxpz|onscripter|krkrsdl2]" >&2
        exit 1
        ;;
esac
