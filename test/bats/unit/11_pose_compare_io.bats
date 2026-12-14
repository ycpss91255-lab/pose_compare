#!/usr/bin/env bats

setup_file() {
  load test_helper
  load node_helper
  rs_node_build_once
}

setup() {
  load test_helper
  load node_helper
  node_setup 190
}

teardown() {
  node_teardown
}

expect_record() {
  wait_for_record "${ROS_WARN}" "$1" "$2" && return 0
  echo "no WARN/ERROR record from pose_compare with '$1' and '$2'; all pose_compare records:"
  rosout_records 0
  return 1
}

check() {
  local got
  got="$(received_get "$1")" || return 1
  echo "$1 -> ${got}"
  [ "${got}" = True ]
}

@test "vision_interfaces v0.1.0 messages are available to the ros2 CLI" {
  require_build
  local t
  for t in vision_interfaces/msg/ObjectPoseArray vision_interfaces/msg/PoseComparisonArray; do
    run timeout --kill-after=5 60 ros2 interface show "${t}"
    echo "${t}: exit=${status}"
    echo "${output}"
    [ "${status}" -eq 0 ] || return 1
  done
}

@test "target set: one ObjectPoseArray gives one PoseComparisonArray with the header copied" {
  local -a ta
  read -ra ta <<<"$(target_args 0.5 0.25 1.0)"
  start_run --params-file "$(repo_params)" "${ta[@]}"
  roundtrip "$(poses_msg r-hdr-1 a:3:1.5:0.25:2.0)"
  echo "${RECEIVED}"
  check 'm["header"]["request_id"] == "r-hdr-1"'
  check 'm["header"]["stamp"] == {"sec": 12, "nanosec": 500000000}'
  check 'm["header"]["frame_id"] == "cam"'
}

@test "target set: one comparison per pose, in input order, with prompt_name and instance_id copied" {
  local -a ta
  read -ra ta <<<"$(target_args 0.5 0.25 1.0)"
  start_run --params-file "$(repo_params)" "${ta[@]}"
  roundtrip "$(poses_msg r-items-1 a:3:1.5:0.25:2.0 b:0:0.5:1.25:1.0 a:7:0.5:0.25:1.0)"
  echo "${RECEIVED}"
  check 'len(m["comparisons"]) == 3'
  check '[(c["prompt_name"], c["instance_id"]) for c in m["comparisons"]] == [("a", 3), ("b", 0), ("a", 7)]'
}

@test "target set: dx, dy, dz = measured - target and distance = their norm" {
  local -a ta
  read -ra ta <<<"$(target_args 0.5 0.25 1.0)"
  start_run --params-file "$(repo_params)" "${ta[@]}"
  roundtrip "$(poses_msg r-val-1 a:3:1.5:0.25:2.0 b:0:0.5:1.25:1.0 a:7:0.5:0.25:1.0)"
  echo "${RECEIVED}"
  check 'all(abs(a - b) < 1e-9 for a, b in zip([m["comparisons"][0][k] for k in ("dx", "dy", "dz", "distance")], [1.0, 0.0, 1.0, 2 ** 0.5]))'
  check 'all(abs(a - b) < 1e-9 for a, b in zip([m["comparisons"][1][k] for k in ("dx", "dy", "dz", "distance")], [0.0, 1.0, 0.0, 1.0]))'
  check 'all(abs(m["comparisons"][2][k]) < 1e-9 for k in ("dx", "dy", "dz", "distance"))'
}

@test "no target (repo param file): no output message, and the node keeps running" {
  start_run --params-file "$(repo_params)"
  expect_no_output "$(poses_msg r-nt-1 a:3:1.5:0.25:2.0)" 3
}

@test "no target and no poses: no output message, the node keeps running, and it logs NoTarget for the request" {
  start_rosout
  start_run --params-file "$(repo_params)"
  expect_no_output "$(poses_msg r-nt-2)" 3
  expect_record r-nt-2 target
}

@test "target set but no poses (NoItems): no output message, the node keeps running, and it logs NoItems for the request" {
  start_rosout
  local -a ta
  read -ra ta <<<"$(target_args 0.5 0.25 1.0)"
  start_run --params-file "$(repo_params)" "${ta[@]}"
  expect_no_output "$(poses_msg r-empty-1)" 3
  expect_record r-empty-1 "no pose"
}

@test "after a failed request the node still answers the next one" {
  local -a ta
  read -ra ta <<<"$(target_args 0.5 0.25 1.0)"
  start_run --params-file "$(repo_params)" "${ta[@]}"
  expect_no_output "$(poses_msg r-empty-2)" 2
  roundtrip "$(poses_msg r-after-1 a:3:1.5:0.25:2.0)"
  echo "${RECEIVED}"
  check 'm["header"]["request_id"] == "r-after-1"'
  check 'len(m["comparisons"]) == 1'
}
