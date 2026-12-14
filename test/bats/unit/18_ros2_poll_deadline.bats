#!/usr/bin/env bats

OUTER_LIMIT=60

setup() {
  load test_helper
  FAKE_BIN="${BATS_TEST_TMPDIR}/fake_bin"
  FAKE_COUNT="${BATS_TEST_TMPDIR}/ros2.count"
  mkdir -p "${FAKE_BIN}"
  cat >"${FAKE_BIN}/ros2" <<'SH'
#!/usr/bin/env bash
trap '' TERM INT HUP
n=$(($(cat "${FAKE_COUNT}" 2>/dev/null || echo 0) + 1))
echo "${n}" >"${FAKE_COUNT}"
while :; do sleep 1; done
SH
  chmod +x "${FAKE_BIN}/ros2"
  export FAKE_BIN FAKE_COUNT BATS_TEST_TMPDIR
}

extract_fn() {
  awk -v fn="$1" '
    $0 ~ "^" fn "\\(\\) \\{" { p = 1 }
    p { print }
    p && /^}$/ { p = 0 }
  ' "$2"
}

run_bounded() {
  local prelude="$1" call="$2"
  local script="${BATS_TEST_TMPDIR}/driver.bash"
  {
    echo "${prelude}"
    cat <<'SH'
NODE_LOG="${BATS_TEST_TMPDIR}/node.log"
PROBE_LOG="${NODE_LOG}"
: >"${NODE_LOG}"
sleep 600 3>&- &
NODE_PID=$!
PROBE_PID="${NODE_PID}"
trap 'kill "${NODE_PID}" 2>/dev/null' EXIT
export PATH="${FAKE_BIN}:${PATH}"
SH
    echo "${call}"
  } >"${script}"
  local start=${SECONDS}
  run timeout --kill-after=5 "${OUTER_LIMIT}" bash "${script}" 3>&-
  echo "exit=${status} elapsed=$((SECONDS - start))s ros2_calls=$(cat "${FAKE_COUNT}" 2>/dev/null || echo 0)"
  echo "${output}"
}

assert_gave_up_in_time() {
  [ "${status}" -ne 124 ] && [ "${status}" -ne 137 ] || {
    echo "helper did not return within ${OUTER_LIMIT}s (killed by the outer timeout)"
    return 1
  }
  [ "${status}" -ne 0 ]
}

node_helper_prelude() {
  echo "source '${BATS_TEST_DIRNAME}/node_helper.bash'"
  echo 'SCHED_NODE=""'
}

@test "node_helper wait_for_endpoints: a ros2 that never exits makes it fail within the total limit" {
  run_bounded "$(node_helper_prelude)" 'wait_for_endpoints'
  assert_gave_up_in_time
}

@test "05_topic_override wait_for_endpoints: a ros2 that never exits makes it fail within the total limit" {
  run_bounded "$(
    echo 'PROBE_NODE=/t/topic_probe'
    extract_fn node_topics "${BATS_TEST_DIRNAME}/05_topic_override.bats"
    extract_fn wait_for_endpoints "${BATS_TEST_DIRNAME}/05_topic_override.bats"
  )" 'wait_for_endpoints'
  assert_gave_up_in_time
}

@test "07_param_layers_qos endpoint_qos: a ros2 that never exits makes it fail within the total limit" {
  run_bounded "$(extract_fn endpoint_qos "${BATS_TEST_DIRNAME}/07_param_layers_qos.bats")" \
    'endpoint_qos /t/pose_compare/output/comparison PUBLISHER'
  assert_gave_up_in_time
}

@test "13_scheduler_step wait_for_topics: a ros2 that never exits makes it fail within the total limit" {
  run_bounded "$(
    node_helper_prelude
    extract_fn wait_for_topics "${BATS_TEST_DIRNAME}/13_scheduler_step.bats"
  )" 'wait_for_topics /t/pose_compare/input/pose /t/pose_compare/output/comparison'
  assert_gave_up_in_time
}
