#!/bin/bash
set -eu
"$SRCROOT/../scripts/local-build" phase
export PATH="$PATH:$HOME/.cargo/bin"
export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-17.0}"
export CARGO_TARGET_DIR="$PROJECT_TEMP_DIR/rust"
crate="$SRCROOT/../motor/Cargo.toml"
profile=dev
archive_dir=debug
if [[ "$CONFIGURATION" == Release ]]; then
    profile=release
    archive_dir=release
fi
archives=()
for arch in $ARCHS; do
    case "$PLATFORM_NAME:$arch" in
        iphoneos:arm64) triple=aarch64-apple-ios ;;
        iphonesimulator:arm64) triple=aarch64-apple-ios-sim ;;
        iphonesimulator:x86_64) triple=x86_64-apple-ios ;;
        *) echo "Unsupported Rust target: $PLATFORM_NAME $arch" >&2; exit 1 ;;
    esac
    cargo build --locked --manifest-path "$crate" --target "$triple" --profile "$profile"
    archives+=("$CARGO_TARGET_DIR/$triple/$archive_dir/libunbuilt_motor.a")
done
mkdir -p "$DERIVED_FILE_DIR"
xcrun lipo -create "${archives[@]}" -output "$DERIVED_FILE_DIR/libunbuilt_motor.a"
