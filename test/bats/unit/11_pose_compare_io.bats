#!/usr/bin/env bats
# pose_compare#2: the node's message behaviour, end to end.
#
#   input  ~/input/pose        vision_interfaces/msg/ObjectPoseArray
#   output ~/output/comparison vision_interfaces/msg/PoseComparisonArray
#
# Requests are sent as the scheduler would (no standalone mode): a
# StepCommand ONCE, then the input of the same request_id (node_helper.bash;
# the scheduler behaviour itself: 13_scheduler_step.bats).
# One output message per request. The header is copied
# unchanged; each pose gives one comparison, in input order, with its
# prompt_name and instance_id copied and dx/dy/dz = measured position -
# target, distance = Euclidean norm (camera frame, metres; one target for
# every item). A failed request sends no message and the node keeps
# running:
#   - no target (target.enabled false, the repo default) -> FAILED (NoTarget)
#   - target set but no poses -> FAILED (NoItems)
# The failure log record: 09_logging.bats. The pure conversion:
# ros/tests/compare_array.rs.

setup_file() {
  load test_helper
  load node_helper
  rs_node_build_once
}

setup() {
  load test_helper
  load node_helper
  # ROS_DOMAIN_ID 191-198: Fast DDS allows at most 232, and the other
  # node specs use 101-109, 111-140, 141-152, 171-186, 201-204 and 211-221.
  node_setup 190
}

teardown() {
  node_teardown
}

# expect_record <request_id> <reason word>: /rosout (recorded since
# start_rosout) has a WARN-or-worse record from pose_compare whose message
# contains both.
expect_record() {
  wait_for_record "${ROS_WARN}" "$1" "$2" && return 0
  echo "no WARN/ERROR record from pose_compare with '$1' and '$2'; all pose_compare records:"
  rosout_records 0
  return 1
}

# check <python expression on m>: assert on the RECEIVED message.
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
    run ros2 interface show "${t}"
    echo "${t}: exit=${status}"
    echo "${output}"
    [ "${status}" -eq 0 ] || return 1
  done
}

@test "target set: one ObjectPoseArray gives one PoseComparisonArray with the header copied" {
  # shellcheck disable=SC2046 # target_args gives separate words
  start_run --params-file "$(repo_params)" $(target_args 0.5 0.25 1.0)
  roundtrip "$(poses_msg r-hdr-1 a:3:1.5:0.25:2.0)"
  echo "${RECEIVED}"
  check 'm["header"]["request_id"] == "r-hdr-1"'
  check 'm["header"]["stamp"] == {"sec": 12, "nanosec": 500000000}'
  check 'm["header"]["frame_id"] == "cam"'
}

@test "target set: one comparison per pose, in input order, with prompt_name and instance_id copied" {
  # shellcheck disable=SC2046
  start_run --params-file "$(repo_params)" $(target_args 0.5 0.25 1.0)
  roundtrip "$(poses_msg r-items-1 a:3:1.5:0.25:2.0 b:0:0.5:1.25:1.0 a:7:0.5:0.25:1.0)"
  echo "${RECEIVED}"
  check 'len(m["comparisons"]) == 3'
  check '[(c["prompt_name"], c["instance_id"]) for c in m["comparisons"]] == [("a", 3), ("b", 0), ("a", 7)]'
}

@test "target set: dx, dy, dz = measured - target and distance = their norm" {
  # shellcheck disable=SC2046
  start_run --params-file "$(repo_params)" $(target_args 0.5 0.25 1.0)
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
  # The request really arrived: a WARN-or-worse record with its id and the
  # NoTarget reason (no target is checked before the empty array).
  expect_record r-nt-2 target
}

@test "target set but no poses (NoItems): no output message, the node keeps running, and it logs NoItems for the request" {
  start_rosout
  # shellcheck disable=SC2046
  start_run --params-file "$(repo_params)" $(target_args 0.5 0.25 1.0)
  expect_no_output "$(poses_msg r-empty-1)" 3
  expect_record r-empty-1 "no pose"
}

@test "after a failed request the node still answers the next one" {
  # shellcheck disable=SC2046
  start_run --params-file "$(repo_params)" $(target_args 0.5 0.25 1.0)
  expect_no_output "$(poses_msg r-empty-2)" 2
  roundtrip "$(poses_msg r-after-1 a:3:1.5:0.25:2.0)"
  echo "${RECEIVED}"
  check 'm["header"]["request_id"] == "r-after-1"'
  check 'len(m["comparisons"]) == 1'
}
