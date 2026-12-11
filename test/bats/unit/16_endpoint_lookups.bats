#!/usr/bin/env bats

setup() {
  load test_helper
  load node_helper
  SCHED_NODE=""
  STUB_DIR="${BATS_TEST_TMPDIR}/stub"
  SAMPLES="${STUB_DIR}/samples"
  CALLS="${STUB_DIR}/calls"
  mkdir -p "${STUB_DIR}"
  : >"${CALLS}"
  cat >"${STUB_DIR}/ros2" <<'STUB'
#!/usr/bin/env bash
dir="$(dirname "$0")"
echo "$*" >>"${dir}/calls"
n="$(grep -c . "${dir}/calls")"
kind="$(sed -n "${n}p" "${dir}/samples")"
[[ -n "${kind}" ]] || kind="$(tail -n 1 "${dir}/samples")"
sleep 0.2
case "${kind}" in
  empty) exit 0 ;;
  missing) echo "Unable to find '${!#}'" >&2; exit 1 ;;
esac
if [[ "$1 $2" == "topic type" ]]; then
  case "${kind}:${!#}" in
    same:*/step_command) echo pipeline_scheduler_msgs/msg/StepCommand ;;
    same:*/wiring) echo pipeline_scheduler_msgs/msg/Wiring ;;
    same:*/step_status) echo pipeline_scheduler_msgs/msg/StepStatus ;;
    *) echo std_msgs/msg/String ;;
  esac
  exit 0
fi
if [[ "$1" == topic ]]; then
  case "${kind}:${!#}" in
    same:*/input/pose) type=vision_interfaces/msg/ObjectPoseArray ;;
    same:*/output/comparison) type=vision_interfaces/msg/PoseComparisonArray ;;
    *) type=std_msgs/msg/String ;;
  esac
  printf 'Type: %s\nPublisher count: 1\nSubscription count: 1\n' "${type}"
  exit 0
fi
case "${kind}" in
  same) sub=/t/pose_compare/input/pose pub=/t/pose_compare/output/comparison ;;
  changed) sub=/w/pose pub=/w/comparison ;;
esac
printf '%s\n  Subscribers:\n    %s: vision_interfaces/msg/ObjectPoseArray\n  Publishers:\n    %s: vision_interfaces/msg/PoseComparisonArray\n' \
  "${!#}" "${sub}" "${pub}"
STUB
  chmod +x "${STUB_DIR}/ros2"
  PATH="${STUB_DIR}:${PATH}"
}

samples() {
  printf '%s\n' "$@" >"${SAMPLES}"
}

lookup() {
  local start="${SECONDS}"
  run "$@"
  ELAPSED=$((SECONDS - start))
  echo "status=${status} elapsed=${ELAPSED}s calls=$(grep -c . "${CALLS}")"
  echo "${output}"
}

node_ok() {
  [ "${status}" -eq 0 ]
  [ "$(node_topics Subscribers "${output}")" = "$1" ]
  [ "$(node_topics Publishers "${output}")" = "$2" ]
}

@test "seen_node_info: asks the stub ros2 for node info of the node, as before" {
  samples same
  lookup seen_node_info
  [ "$(head -n 1 "${CALLS}")" = "node info --no-daemon --spin-time 1 ${NODE}" ]
}

@test "seen_node_info: a node seen at once gives its info" {
  samples same
  lookup seen_node_info
  node_ok "${IN_TOPIC}" "${OUT_TOPIC}"
}

@test "seen_node_info: an empty sample (node not seen) is retried" {
  samples empty same
  lookup seen_node_info
  node_ok "${IN_TOPIC}" "${OUT_TOPIC}"
}

@test "seen_node_info: a failed sample (ros2 exits non-zero) is retried" {
  samples missing same
  lookup seen_node_info
  node_ok "${IN_TOPIC}" "${OUT_TOPIC}"
}

@test "seen_node_info: several unseen samples before the node is seen are retried" {
  samples empty missing empty missing same
  lookup seen_node_info
  node_ok "${IN_TOPIC}" "${OUT_TOPIC}"
}

@test "seen_node_info: a node never seen fails within 30 s and names the node" {
  samples empty
  lookup seen_node_info
  [ "${status}" -ne 0 ]
  [ "${ELAPSED}" -le 30 ]
  [[ "${output}" == *"${NODE}"* ]]
}

@test "seen_node_info: a seen node with other topics gives those topics unchanged" {
  samples empty changed
  lookup seen_node_info
  node_ok /w/pose /w/comparison
}

@test "topic_type_of: asks the stub ros2 for topic info of the topic, as before" {
  samples same
  lookup topic_type_of "${IN_TOPIC}"
  [ "$(head -n 1 "${CALLS}")" = "topic info --no-daemon ${IN_TOPIC}" ]
}

@test "topic_type_of: a topic seen at once gives its type" {
  samples same
  lookup topic_type_of "${OUT_TOPIC}"
  [ "${status}" -eq 0 ]
  [ "${lines[-1]}" = "${OUT_TYPE}" ]
}

@test "topic_type_of: an empty sample (topic not seen) is retried" {
  samples empty same
  lookup topic_type_of "${IN_TOPIC}"
  [ "${status}" -eq 0 ]
  [ "${lines[-1]}" = "${IN_TYPE}" ]
}

@test "topic_type_of: a failed sample (ros2 exits non-zero) is retried" {
  samples missing same
  lookup topic_type_of "${IN_TOPIC}"
  [ "${status}" -eq 0 ]
  [ "${lines[-1]}" = "${IN_TYPE}" ]
}

@test "topic_type_of: several unseen samples before the topic is seen are retried" {
  samples empty missing empty missing same
  lookup topic_type_of "${OUT_TOPIC}"
  [ "${status}" -eq 0 ]
  [ "${lines[-1]}" = "${OUT_TYPE}" ]
}

@test "topic_type_of: a topic never seen fails within 30 s and names the topic" {
  samples empty
  lookup topic_type_of "${IN_TOPIC}"
  [ "${status}" -ne 0 ]
  [ "${ELAPSED}" -le 30 ]
  [[ "${output}" == *"${IN_TOPIC}"* ]]
}

@test "topic_type_of: a seen topic of another type gives that type unchanged" {
  samples empty changed
  lookup topic_type_of "${IN_TOPIC}"
  [ "${status}" -eq 0 ]
  [ "${lines[-1]}" = std_msgs/msg/String ]
}

@test "seen_topic_type: asks the stub ros2 for the type of the topic, as before" {
  samples same
  lookup seen_topic_type /sched/step_command
  [ "$(head -n 1 "${CALLS}")" = "topic type --no-daemon /sched/step_command" ]
}

@test "seen_topic_type: a topic seen at once gives its type" {
  samples same
  lookup seen_topic_type /sched/step_command
  [ "${status}" -eq 0 ]
  [ "${lines[-1]}" = pipeline_scheduler_msgs/msg/StepCommand ]
}

@test "seen_topic_type: an empty sample (topic not seen) is retried" {
  samples empty same
  lookup seen_topic_type /sched/wiring
  [ "${status}" -eq 0 ]
  [ "${lines[-1]}" = pipeline_scheduler_msgs/msg/Wiring ]
}

@test "seen_topic_type: a failed sample (ros2 exits non-zero) is retried" {
  samples missing same
  lookup seen_topic_type /sched/step_status
  [ "${status}" -eq 0 ]
  [ "${lines[-1]}" = pipeline_scheduler_msgs/msg/StepStatus ]
}

@test "seen_topic_type: several unseen samples before the topic is seen are retried" {
  samples empty missing empty missing same
  lookup seen_topic_type /sched/step_command
  [ "${status}" -eq 0 ]
  [ "${lines[-1]}" = pipeline_scheduler_msgs/msg/StepCommand ]
}

@test "seen_topic_type: a topic never seen fails within 30 s and names the topic" {
  samples empty
  lookup seen_topic_type /sched/wiring
  [ "${status}" -ne 0 ]
  [ "${ELAPSED}" -le 30 ]
  [[ "${output}" == *"/sched/wiring"* ]]
}

@test "seen_topic_type: a seen topic of another type gives that type unchanged" {
  samples empty changed
  lookup seen_topic_type /sched/step_command
  [ "${status}" -eq 0 ]
  [ "${lines[-1]}" = std_msgs/msg/String ]
}
