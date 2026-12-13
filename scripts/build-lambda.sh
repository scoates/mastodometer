#!/bin/sh
# Builds build/lambda.zip: a static, stripped arm64 Linux binary named
# `bootstrap`, for the provided.al2023 runtime.
#
# Needs the Swift Static Linux SDK matching the toolchain in .swift-version.
# Extra arguments go to `swift build` (inside nono: --disable-sandbox).
set -eu
cd "$(dirname "$0")/.."

sdk=aarch64-swift-linux-musl
swift build -c release --swift-sdk "$sdk" --product MastodometerLambda -Xlinker -s "$@"
bin="$(swift build -c release --swift-sdk "$sdk" --show-bin-path "$@")/MastodometerLambda"

rm -rf build/lambda build/lambda.zip
mkdir -p build/lambda
cp "$bin" build/lambda/bootstrap
(cd build/lambda && zip -q -X ../lambda.zip bootstrap)
ls -l build/lambda.zip
