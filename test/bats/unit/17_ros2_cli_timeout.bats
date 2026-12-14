#!/usr/bin/env bats

setup() {
  load test_helper
  load node_helper
  SCHED_NODE=""
  NODE_LOG="${BATS_TEST_TMPDIR}/node.log"
  : >"${NODE_LOG}"
  sleep 300 &
  NODE_PID=$!
  export NODE NODE_PID NODE_LOG SCHED_NODE IN_TOPIC OUT_TOPIC IN_TYPE OUT_TYPE
  export -f node_topics dump_node_log wait_for_endpoints seen_node_info topic_type_of seen_topic_type hold_topics
}

teardown() {
  kill -KILL "${NODE_PID}" 2>/dev/null || true
  rs_hanging_ros2_stop
}

node_info_out() {
  rs_hanging_ros2 "${NODE}" "  Subscribers:" "    ${IN_TOPIC}: ${IN_TYPE}" "  Publishers:" "    ${OUT_TOPIC}: ${OUT_TYPE}"
}

@test "wait_for_endpoints: returns in time when ros2 never ends" {
  node_info_out
  rs_run_past_hanging_ros2 'wait_for_endpoints && [ "${SUBS}" = "${IN_TOPIC}" ] && [ "${PUBS}" = "${OUT_TOPIC}" ]'
}

@test "seen_node_info: returns in time when ros2 never ends" {
  node_info_out
  rs_run_past_hanging_ros2 seen_node_info
  [ "$(node_topics Subscribers "${output}")" = "${IN_TOPIC}" ]
}

@test "hold_topics: returns in time when ros2 never ends" {
  node_info_out
  rs_run_past_hanging_ros2 'hold_topics "${IN_TOPIC}" "${OUT_TOPIC}"'
}

@test "topic_type_of: returns in time when ros2 never ends" {
  rs_hanging_ros2 "Type: ${IN_TYPE}" "Publisher count: 1" "Subscription count: 1"
  rs_run_past_hanging_ros2 'topic_type_of "${IN_TOPIC}"'
  [ "${lines[-1]}" = "${IN_TYPE}" ]
}

@test "seen_topic_type: returns in time when ros2 never ends" {
  rs_hanging_ros2 pipeline_scheduler_msgs/msg/StepCommand
  rs_run_past_hanging_ros2 'seen_topic_type /sched/step_command'
  [ "${lines[-1]}" = pipeline_scheduler_msgs/msg/StepCommand ]
}
