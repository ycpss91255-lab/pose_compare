#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
mkdir -p target
log=$(mktemp target/e2e.XXXXXXXX)
trap 'rm -f "$log"' EXIT

rc=0
output=$(timeout --kill-after=5 35m bash -ec '
  source script/local/_compose.sh
  timeout --kill-after=5 15m ./script/build.sh test >&2
  rs_compose_run test ro -e CARGO_NET_OFFLINE=true -e ROS_LOCALHOST_ONLY=1 \
    -- "exec timeout --kill-after=5 19m ./script/local/e2e_run.sh"
' 2>"$log") || rc=$?

if ((rc != 0)) && [[ "$output" != *"E2E FAIL" ]]; then
  tail -n 30 "$log"
  echo "$output"
  echo "E2E 執行失敗或逾時 (rc=$rc)"
  echo "E2E FAIL"
  exit "$rc"
fi
echo "$output"
exit "$rc"
