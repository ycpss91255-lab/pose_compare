#!/usr/bin/env bats
# pose_compare#2: a failed request is reported in the log (doc/node-spec.md,
# "log" and "錯誤處理"; StepStatus FAILED comes with the scheduler kit).
#
# With no target (repo param file: target.enabled false) every request
# fails: no output, and /rosout gets a WARN or ERROR record from the node
# whose message names "target" and the request_id. A request that succeeds
# logs no WARN or worse. Repeated failures are throttled per call site: at
# most one record per site per second.
#
# Each test records /rosout (rcl_interfaces/msg/Log) with
# `ros2 topic echo --no-daemon` from before the node starts, under a
# timeout, then inspects the records. Node helpers: node_helper.bash.

# rcl_interfaces/msg/Log level of WARN.
ROS_WARN=30
# The failure records counted below contain this word.
FAIL_WORD=target

setup_file() {
  load test_helper
  load node_helper
  rs_node_build_once
}

setup() {
  load test_helper
  load node_helper
  node_setup 200
  ROSOUT_LOG="${BATS_TEST_TMPDIR}/rosout.yaml"
  ROSOUT_PID=""
}

teardown() {
  stop_rosout
  node_teardown
}

# send_requests <n> <request_id>: publish <n> ObjectPoseArrays at 10 Hz on
# the input, once the node's subscription is matched (so none is lost).
send_requests() {
  timeout --signal=INT --kill-after=5 30 ros2 topic pub -w 1 -t "$1" -r 10 \
    "${IN_TOPIC}" "${IN_TYPE}" "$(poses_msg "$2" obj:1:0.1:0.2:0.3)" >/dev/null 2>&1 3>&-
}

# Number of WARN-or-worse records from pose_compare containing FAIL_WORD.
fail_count() {
  rosout_records "${ROS_WARN}" | grep -c "${FAIL_WORD}" || true
}

# start_rosout: record /rosout in the background (unbuffered, so the file
# is up to date while the recorder runs).
start_rosout() {
  PYTHONUNBUFFERED=1 timeout --signal=INT --kill-after=5 120 \
    ros2 topic echo --no-daemon /rosout rcl_interfaces/msg/Log \
    >"${ROSOUT_LOG}" 2>&1 3>&- &
  ROSOUT_PID=$!
  sleep 2
}

stop_rosout() {
  [[ -n "${ROSOUT_PID}" ]] || return 0
  kill -INT -- "-${ROSOUT_PID}" 2>/dev/null || kill -INT "${ROSOUT_PID}" 2>/dev/null || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    kill -0 "${ROSOUT_PID}" 2>/dev/null || break
    sleep 0.5
  done
  kill -KILL -- "-${ROSOUT_PID}" 2>/dev/null || true
  ROSOUT_PID=""
}

# rosout_records <min level>: the recorded /rosout messages from a logger
# whose name contains pose_compare with level >= <min level>, one per line as
# "<level> <name> <msg>".
rosout_records() {
  python3 -c '
import sys, yaml
min_level = int(sys.argv[2])
for doc in open(sys.argv[1]).read().split("\n---"):
    try:
        m = yaml.safe_load(doc)
    except yaml.YAMLError:
        continue  # a record cut short by stopping the recorder
    if not isinstance(m, dict) or "level" not in m:
        continue
    if "pose_compare" in str(m.get("name", "")) and int(m["level"]) >= min_level:
        print(m["level"], m.get("name"), m.get("msg"))
' "${ROSOUT_LOG}" "$1"
}

# wait_for_fail <request_id>: poll the recording (~20 s) for a WARN-or-worse
# record from pose_compare containing FAIL_WORD and <request_id>.
wait_for_fail() {
  for _ in $(seq 1 20); do
    rosout_records "${ROS_WARN}" | grep "${FAIL_WORD}" | grep -qF "$1" && return 0
    sleep 1
  done
  return 1
}

@test "no target: no output, and /rosout gets a WARN or ERROR from pose_compare naming target and the request_id" {
  start_rosout
  start_run --params-file "$(repo_params)"
  expect_no_output "$(poses_msg r-notarget-1 obj:1:0.1:0.2:0.3)" 3
  if ! wait_for_fail r-notarget-1; then
    echo "no WARN/ERROR record from pose_compare naming '${FAIL_WORD}' and r-notarget-1; records >= WARN:"
    rosout_records "${ROS_WARN}"
    echo "all pose_compare records:"
    rosout_records 0
    echo "recorder output (head):"
    head -n 40 "${ROSOUT_LOG}"
    false
  fi
}

@test "target set: a request gets an output and no WARN (or worse) (control: a no-target node does warn)" {
  start_rosout
  # shellcheck disable=SC2046 # target_args gives separate words
  start_run --params-file "$(repo_params)" $(target_args 0.0 0.0 1.0)
  roundtrip "$(poses_msg r-ok-1 obj:1:0.1:0.2:0.3)"
  echo "${RECEIVED}"
  # Leave time for a (wrong) warning to arrive.
  sleep 3
  local recs
  recs="$(rosout_records "${ROS_WARN}")"
  echo "records >= WARN after r-ok-1: [${recs}]"
  [ -z "${recs}" ] || { echo "warning for a request that succeeded"; false; }
  # Control: the recording works (a failing request does show up). Stop
  # the recorder first: node_teardown waits for every background job,
  # the recorder included; then record afresh for the second node.
  stop_rosout
  node_teardown
  start_rosout
  start_run --params-file "$(repo_params)"
  expect_no_output "$(poses_msg r-control-1 obj:1:0.1:0.2:0.3)" 1
  wait_for_fail r-control-1 ||
    { echo "control failed: no failure record either (recorder or forwarding broken)"; false; }
}

@test "throttle: 5 failing requests within 1 s give one record; one more after > 1 s gives a second" {
  start_rosout
  start_run --params-file "$(repo_params)"
  wait_for_endpoints
  send_requests 5 r-burst
  sleep 2
  local n
  n="$(fail_count)"
  echo "after 5 failing requests in ~0.5 s: ${n} failure record(s)"
  [ "${n}" -eq 1 ] || { rosout_records "${ROS_WARN}"; false; }
  # More than a second after the first record.
  send_requests 1 r-later
  for _ in $(seq 1 10); do
    [ "$(fail_count)" -ge 2 ] && break
    sleep 0.5
  done
  sleep 1
  n="$(fail_count)"
  echo "after one more failing request > 1 s later: ${n} failure record(s)"
  [ "${n}" -eq 2 ] || { rosout_records "${ROS_WARN}"; false; }
}
