#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
cmake -S linux -B .build/linux -G Ninja -DCMAKE_BUILD_TYPE=RelWithDebInfo "$@"
cmake --build .build/linux --parallel "${CMAKE_BUILD_PARALLEL_LEVEL:-4}"
