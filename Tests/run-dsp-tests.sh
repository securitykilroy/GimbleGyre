#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
build_dir=$(mktemp -d "${TMPDIR:-/private/tmp}/gyre-dsp-tests.XXXXXX")
flags=(-O1)
if [[ "${1:-}" == "--tsan" ]]; then flags+=(-fsanitize=thread -g); fi
xcrun clang++ -std=c++20 -fblocks "${flags[@]}" -isysroot "$(xcrun --show-sdk-path)" \
    -I GimbleGyreExtension/DSP -I GimbleGyreExtension/Parameters \
    Tests/DSPRegressionTests.mm -framework AudioToolbox -framework Foundation \
    -o "$build_dir/dsp-tests"
"$build_dir/dsp-tests"
