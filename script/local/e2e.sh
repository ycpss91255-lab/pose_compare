#!/usr/bin/env bash
set -euo pipefail

worker=
logs=
finish() {
  local rc=$?
  trap '' HUP INT TERM
  if ((rc != 0)); then
    if [[ -n "$worker" ]]; then
      kill -KILL -- "-$worker" 2>/dev/null || true
    fi
    if [[ -z "$logs" || ! -f "$logs/output" || "$(tail -n 1 "$logs/output")" != "E2E FAIL" ]]; then
      if [[ -n "$logs" && -f "$logs/errors" ]]; then
        tail -n 30 "$logs/errors"
      fi
      case "$rc" in
        124) echo "E2E 執行逾時" ;;
        129|130|143) echo "E2E 執行中斷 (rc=$rc)" ;;
        *) echo "E2E 執行失敗 (rc=$rc)" ;;
      esac
      echo "E2E FAIL"
    fi
  fi
  if [[ -n "$logs" ]]; then
    rm -f "$logs/errors" "$logs/output"
    rmdir "$logs"
  fi
}

interrupt() {
  trap '' HUP INT TERM
  if [[ -n "$worker" ]]; then
    kill -s "$1" -- "-$worker" 2>/dev/null || kill -s "$1" "$worker" 2>/dev/null || true
    wait "$worker" 2>/dev/null || true
  fi
  exit "$2"
}

trap finish EXIT
trap 'interrupt HUP 129' HUP
trap 'interrupt INT 130' INT
trap 'interrupt TERM 143' TERM
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
mkdir -p target
logs=$(mktemp -d target/e2e.XXXXXXXX)
seconds=${E2E_TIMEOUT_SECONDS:-2100}
if [[ ! "$seconds" =~ ^[1-9][0-9]*$ ]]; then
  echo "E2E_TIMEOUT_SECONDS 必須是正整數"
  exit 1
fi

env --default-signal=INT timeout --kill-after=2 "$seconds" bash -eo pipefail -c '
  trap "" TTOU
  source script/local/_compose.sh
  echo "建置映像…"
  timeout --foreground --kill-after=2 30m ./script/build.sh test >&2
  echo "啟動 test 容器…"
  rs_compose_run test ro -e CARGO_NET_OFFLINE=true -e ROS_LOCALHOST_ONLY=1 \
    -- "exec timeout --kill-after=5 19m ./script/local/e2e_run.sh" | tee "$1/output"
' bash "$logs" </dev/null 2>"$logs/errors" &
worker=$!
wait "$worker"
