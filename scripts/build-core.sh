#!/bin/sh
# Builds the Rust core as build/lib/libswan.a (and macswan-cli).
#   scripts/build-core.sh              this Mac's architecture
#   PROFILE=quick scripts/build-core.sh  the same, in seconds, and a little slower to run
#   UNIVERSAL=1 scripts/build-core.sh  Apple silicon and Intel
set -e
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=26.0
mkdir -p build/lib build/bin
if [ -n "$UNIVERSAL" ]; then
    for t in aarch64-apple-darwin x86_64-apple-darwin; do cargo build --release --target $t -p swan-ffi -p macswan-cli; done
    lipo -create target/aarch64-apple-darwin/release/libswan.a target/x86_64-apple-darwin/release/libswan.a -output build/lib/libswan.new
    lipo -create target/aarch64-apple-darwin/release/macswan-cli target/x86_64-apple-darwin/release/macswan-cli -output build/bin/macswan-cli
else
    PROFILE=${PROFILE:-release}
    cargo build --profile "$PROFILE" -p swan-ffi -p macswan-cli
    cp "target/$PROFILE/libswan.a" build/lib/libswan.new
    cp "target/$PROFILE/macswan-cli" build/bin/
fi
# SwiftPM doesn't notice when a library it links changes, so make it link again.
if cmp -s build/lib/libswan.new build/lib/libswan.a; then
    rm build/lib/libswan.new
else
    mv build/lib/libswan.new build/lib/libswan.a
    rm -f .build/out/Products/*/MacSwan .build/out/Products/*/macswan-mcp
    rm -rf .build/out/Products/*/*.xctest
fi
