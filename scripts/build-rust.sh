#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUST_DIR="$ROOT_DIR/rust-core"
OUT_DIR="$ROOT_DIR/build"
XCFRAMEWORK="$OUT_DIR/FramePulseFFI.xcframework"

MODE="${1:-all}" # device | sim | all

mkdir -p "$OUT_DIR"

echo "==> Building FramePulse Rust core (mode: $MODE)"
pushd "$RUST_DIR" >/dev/null

if [[ "$MODE" == "device" || "$MODE" == "all" ]]; then
  rustup target add aarch64-apple-ios
  IPHONEOS_DEPLOYMENT_TARGET=27.0 cargo build --release --target aarch64-apple-ios
fi

if [[ "$MODE" == "sim" || "$MODE" == "all" ]]; then
  rustup target add aarch64-apple-ios-sim
  IPHONEOS_DEPLOYMENT_TARGET=27.0 cargo build --release --target aarch64-apple-ios-sim
fi

popd >/dev/null

rm -rf "$XCFRAMEWORK"

XC_ARGS=()
if [[ "$MODE" == "device" || "$MODE" == "all" ]]; then
  XC_ARGS+=(
    -library "$RUST_DIR/target/aarch64-apple-ios/release/libframepulse_ffi.a"
    -headers "$RUST_DIR/include"
  )
fi
if [[ "$MODE" == "sim" || "$MODE" == "all" ]]; then
  XC_ARGS+=(
    -library "$RUST_DIR/target/aarch64-apple-ios-sim/release/libframepulse_ffi.a"
    -headers "$RUST_DIR/include"
  )
fi

xcodebuild -create-xcframework "${XC_ARGS[@]}" -output "$XCFRAMEWORK"
echo "==> Packaged $XCFRAMEWORK successfully."
