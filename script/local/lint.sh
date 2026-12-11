#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=script/local/_compose.sh
source "$(dirname "${BASH_SOURCE[0]}")/_compose.sh"
cd "${repo_root}"

fmt_check='cargo fmt --all --check'
clippy_check='cargo clippy --workspace --all-targets --locked -- -D warnings'

case "$#:${1:-}" in
  0:) snippet="${fmt_check} && ${clippy_check}" ;;
  1:fmt) snippet="${fmt_check}" ;;
  1:clippy) snippet="${clippy_check}" ;;
  *)
    echo "lint.sh: usage: lint.sh [fmt|clippy]" >&2
    exit 2
    ;;
esac

./script/build.sh devel
rs_compose_run devel ro -- "${snippet}"
