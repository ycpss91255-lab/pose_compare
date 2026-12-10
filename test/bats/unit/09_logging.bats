#!/usr/bin/env bats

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
}

teardown() {
  stop_rosout
  node_teardown
}

send_requests() {
  local acts=('{"wait_match": 30}') i
  acts+=("$(act_publish "$(poses_msg "$2-1" obj:1:0.1:0.2:0.3)")")
  for i in $(seq 2 "$1"); do
    acts+=("$(act_publish "$(poses_msg "$2-${i}" obj:1:0.1:0.2:0.3)" | sed 's/}$/, "settle": 0.02}/')")
  done
  for i in $(seq 1 "$1"); do
    acts+=("$(act_command "$2-${i}" "${MODE_ONCE}" | sed 's/}$/, "settle": 0.02}/')")
  done
  acts+=("$(act_until_end "$2-$1")")
  run_probe "$(plan "${acts[@]}")"
}

fail_count() {
  rosout_records "${ROS_WARN}" "${FAIL_WORD}" | grep -c . || true
}

wait_for_fail() {
  wait_for_record "${ROS_WARN}" "${FAIL_WORD}" "$1"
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

@test "no target: the failure record names the port input/pose, the request_id and the reason" {
  start_rosout
  start_run --params-file "$(repo_params)"
  expect_no_output "$(poses_msg r-port-1 obj:1:0.1:0.2:0.3)" 2
  wait_for_fail r-port-1 || { echo "no failure record for r-port-1"; rosout_records 0; false; }
  if ! wait_for_record "${ROS_WARN}" input/pose r-port-1 "${FAIL_WORD}"; then
    echo "the failure record does not name the port input/pose; records >= WARN:"
    rosout_records "${ROS_WARN}"
    false
  fi
}

@test "target set: a request gets an output and no WARN (or worse) (control: a no-target node does warn)" {
  start_rosout
  local -a ta
  read -ra ta <<<"$(target_args 0.0 0.0 1.0)"
  start_run --params-file "$(repo_params)" "${ta[@]}"
  roundtrip "$(poses_msg r-ok-1 obj:1:0.1:0.2:0.3)"
  echo "${RECEIVED}"
  sleep 3
  local recs
  recs="$(rosout_records "${ROS_WARN}")"
  echo "records >= WARN after r-ok-1: [${recs}]"
  [ -z "${recs}" ] || { echo "warning for a request that succeeded"; false; }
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
  echo "after 5 failing requests in ~0.2 s: ${n} failure record(s)"
  [ "${n}" -eq 1 ] || { rosout_records "${ROS_WARN}"; false; }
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
