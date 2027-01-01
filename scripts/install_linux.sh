#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build_linux.sh "$@"
cmake --install .build/linux --prefix "${PREFIX:-$HOME/.local}"
