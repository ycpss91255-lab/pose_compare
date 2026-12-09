#!/usr/bin/env bats
# pose_compare#2: the node under the scheduler (pipeline_scheduler v0.1.1,
# doc/contract.md 1.2, 1.3, 1.5, 4 and 5; integration crate
# pipeline_scheduler_step). No standalone mode (system decision
# 2026-12-09): the node computes only when the scheduler commands it.
#
#   <scheduler.node>/step_command  subscribed (StepCommand; only step ==
#                                  scheduler.step is handled)
#   <scheduler.node>/wiring        subscribed (Wiring, layer 4)
#   <scheduler.node>/step_status   published (StepStatus)
#   port pose        paired input: paired with a command by
#                    header.request_id
#   port comparison  output
#
# ONCE: STARTED, then (once the input of that request_id is there) one
# PoseComparisonArray and DONE; no target / no poses -> FAILED, no output,
# detail names the port input/pose and the reason. CONTINUOUS: every input
# is processed until STOP (DONE); a failed input is only logged (WARN),
# never reported FAILED (contract 5.2). Without a command an input gives no
# output. Layer 4: a Wiring entry for this step rewires the port's topic
# when scheduler.wiring.enabled is true and is ignored when it is false.
#
# The specs play the scheduler with step_probe.py (node_helper.bash).

setup_file() {
  load test_helper
  load node_helper
  rs_node_build_once
}

setup() {
  load test_helper
  load node_helper
  # ROS_DOMAIN_ID 111-140: Fast DDS allows at most 232, and the other
  # node specs use 101-109, 141-152, 171-186, 191-198, 201-204, 211-221.
  node_setup 110
}

teardown() {
  node_teardown
}

# start_target [<ros args>...]: the node with the repo param file and the
# target (0.5, 0.25, 1.0).
start_target() {
  # shellcheck disable=SC2046 # target_args gives separate words
  start_run --params-file "$(repo_params)" $(target_args 0.5 0.25 1.0) "$@"
}

# states_of <request_id>: the StepStatus states of the request, in order,
# space-separated (1 STARTED, 2 DONE, 3 FAILED).
states_of() {
  statuses_of "$1" | cut -d' ' -f1 | tr '\n' ' ' | sed 's/ $//'
}

# detail_of <request_id> <state>: the detail of its (first) <state> record.
detail_of() {
  statuses_of "$1" | awk -v s="$2" '$1 == s { sub(/^[0-9]+ /, ""); print; exit }'
}

# once <request_id> <msg json> [<timeout_ms>]: ONCE then the input, wait for
# its DONE / FAILED and 2 s more (a wrong output would show up).
once() {
  run_probe "$(plan '{"wait_match": 30}' "$(act_command "$1" "${MODE_ONCE}" "" "${3:-5000}")" \
    "$(act_publish "$2")" "$(act_until_end "$1")" '{"spin": 2}')"
}

show() {
  echo "StepStatus records:"
  cat "${STATUS_FILE}"
  echo "outputs:"
  cat "${OUTPUT_FILE}"
}

# --- endpoints ----------------------------------------------------------------

@test "repo param file names the scheduler (scheduler.node and scheduler.step are set)" {
  echo "scheduler.node=[${SCHED_NODE}] scheduler.step=[${SCHED_STEP}]"
  [ -n "${SCHED_NODE}" ]
  [ -n "${SCHED_STEP}" ]
}

@test "the node subscribes <scheduler.node>/step_command and /wiring and publishes <scheduler.node>/step_status" {
  start_target
  wait_for_endpoints
  local info subs pubs
  info="$(ros2 node info --no-daemon --spin-time 1 "${NODE}" 2>/dev/null)"
  subs="$(node_topics_all Subscribers "${info}")"
  pubs="$(node_topics_all Publishers "${info}")"
  echo "subscribers: ${subs//$'\n'/ }"
  echo "publishers: ${pubs//$'\n'/ }"
  grep -qx "${SCHED_NODE}/step_command" <<<"${subs}"
  grep -qx "${SCHED_NODE}/wiring" <<<"${subs}"
  grep -qx "${SCHED_NODE}/step_status" <<<"${pubs}"
  # The data ports stay where layers 1-3 put them.
  [ "$(node_topics Subscribers "${info}")" = "${IN_TOPIC}" ]
  [ "$(node_topics Publishers "${info}")" = "${OUT_TOPIC}" ]
}

@test "the step topics use the contract's types (StepCommand, Wiring, StepStatus)" {
  start_target
  wait_for_endpoints
  local t
  for t in step_command:pipeline_scheduler_msgs/msg/StepCommand \
    wiring:pipeline_scheduler_msgs/msg/Wiring step_status:pipeline_scheduler_msgs/msg/StepStatus; do
    run ros2 topic type --no-daemon "${SCHED_NODE}/${t%%:*}"
    echo "${SCHED_NODE}/${t%%:*}: ${output}"
    [ "${output}" = "${t#*:}" ] || return 1
  done
}

# --- no command ------------------------------------------------------------------

@test "no command: an input alone gives no output and no StepStatus" {
  start_target
  wait_for_endpoints
  run_probe "$(plan '{"wait_match": 30}' "$(act_publish "$(poses_msg r-nocmd-1 a:3:1.5:0.25:2.0)")" \
    "$(act_publish "$(poses_msg r-nocmd-2 a:3:1.5:0.25:2.0)")" '{"spin": 3}')"
  show
  [ "$(output_count)" -eq 0 ]
  [ -z "$(statuses_of r-nocmd-1)" ]
  [ -z "$(statuses_of r-nocmd-2)" ]
  kill -0 "${NODE_PID}"
}

@test "a ONCE for another step is ignored: no StepStatus, no output" {
  start_target
  wait_for_endpoints
  run_probe "$(plan '{"wait_match": 30}' \
    "$(act_command r-other-1 "${MODE_ONCE}" "not_${SCHED_STEP}")" \
    "$(act_publish "$(poses_msg r-other-1 a:3:1.5:0.25:2.0)")" '{"spin": 3}')"
  show
  [ -z "$(statuses_of r-other-1)" ]
  [ "$(output_count)" -eq 0 ]
}

# --- ONCE ---------------------------------------------------------------------------

@test "ONCE: STARTED then DONE (empty detail, step = scheduler.step) and one output for the request" {
  start_target
  wait_for_endpoints
  once r-once-1 "$(poses_msg r-once-1 a:3:1.5:0.25:2.0)"
  show
  [ "$(states_of r-once-1)" = "${ST_STARTED} ${ST_DONE}" ]
  [ -z "$(detail_of r-once-1 "${ST_DONE}")" ]
  python3 -c '
import json, sys
steps = {json.loads(l)["step"] for l in open(sys.argv[1]) if json.loads(l)["request_id"] == "r-once-1"}
assert steps == {sys.argv[2]}, steps
' "${STATUS_FILE}" "${SCHED_STEP}"
  [ "$(outputs_of r-once-1 | grep -c .)" -eq 1 ]
  [ "$(output_count)" -eq 1 ]
  RECEIVED="$(outputs_of r-once-1)"
  [ "$(received_get 'len(m["comparisons"]) == 1 and abs(m["comparisons"][0]["dx"] - 1.0) < 1e-9')" = True ]
}

@test "ONCE: the input may come first -- a command for a buffered input runs at once" {
  start_target
  wait_for_endpoints
  run_probe "$(plan '{"wait_match": 30}' "$(act_publish "$(poses_msg r-early-1 a:3:1.5:0.25:2.0)")" \
    '{"spin": 1}' "$(act_command r-early-1 "${MODE_ONCE}")" "$(act_until_end r-early-1)" '{"spin": 1}')"
  show
  [ "$(states_of r-early-1)" = "${ST_STARTED} ${ST_DONE}" ]
  [ "$(outputs_of r-early-1 | grep -c .)" -eq 1 ]
}

@test "ONCE pairs by request_id: inputs A and B buffered, the command for B answers with B's data only" {
  start_target
  wait_for_endpoints
  run_probe "$(plan '{"wait_match": 30}' \
    "$(act_publish "$(poses_msg r-pair-a a:1:1.5:0.25:1.0)")" \
    "$(act_publish "$(poses_msg r-pair-b b:2:0.5:1.25:1.0 b:4:0.5:0.25:3.0)")" '{"spin": 1}' \
    "$(act_command r-pair-b "${MODE_ONCE}")" "$(act_until_end r-pair-b)" '{"spin": 1}')"
  show
  [ "$(output_count)" -eq 1 ]
  RECEIVED="$(outputs_of r-pair-b)"
  [ -n "${RECEIVED}" ]
  [ "$(received_get '[(c["prompt_name"], c["instance_id"]) for c in m["comparisons"]] == [("b", 2), ("b", 4)]')" = True ]
  [ "$(received_get 'abs(m["comparisons"][0]["dy"] - 1.0) < 1e-9')" = True ]
  [ -z "$(statuses_of r-pair-a)" ]
}

@test "ONCE pairs by request_id: the input of another request does not satisfy the command" {
  start_target
  wait_for_endpoints
  run_probe "$(plan '{"wait_match": 30}' "$(act_command r-want-1 "${MODE_ONCE}" "" 2000)" \
    "$(act_publish "$(poses_msg r-else-1 a:3:1.5:0.25:2.0)")" "$(act_until_end r-want-1 10)" '{"spin": 1}')"
  show
  [ "$(output_count)" -eq 0 ]
  [ "$(states_of r-want-1)" = "${ST_STARTED} ${ST_FAILED}" ]
  # The package's detail names the missing port: pose.
  grep -qF "'pose'" <<<"$(detail_of r-want-1 "${ST_FAILED}")"
}

@test "ONCE, no target (repo param file): STARTED then FAILED naming input/pose and target; no output" {
  start_run --params-file "$(repo_params)"
  wait_for_endpoints
  once r-nt-1 "$(poses_msg r-nt-1 a:3:1.5:0.25:2.0)"
  show
  [ "$(states_of r-nt-1)" = "${ST_STARTED} ${ST_FAILED}" ]
  local d
  d="$(detail_of r-nt-1 "${ST_FAILED}")"
  echo "detail=[${d}]"
  grep -qF input/pose <<<"${d}"
  grep -qF target <<<"${d}"
  [ "$(output_count)" -eq 0 ]
}

@test "ONCE, target set but no poses (NoItems): FAILED naming input/pose and no pose; no output" {
  start_target
  wait_for_endpoints
  once r-ni-1 "$(poses_msg r-ni-1)"
  show
  [ "$(states_of r-ni-1)" = "${ST_STARTED} ${ST_FAILED}" ]
  local d
  d="$(detail_of r-ni-1 "${ST_FAILED}")"
  echo "detail=[${d}]"
  grep -qF input/pose <<<"${d}"
  grep -qF "no pose" <<<"${d}"
  [ "$(output_count)" -eq 0 ]
}

@test "ONCE: a failed request does not stop the next one (FAILED, then DONE with output)" {
  start_target
  wait_for_endpoints
  once r-f-1 "$(poses_msg r-f-1)"
  once r-f-2 "$(poses_msg r-f-2 a:3:1.5:0.25:2.0)"
  show
  [ "$(states_of r-f-1)" = "${ST_STARTED} ${ST_FAILED}" ]
  [ "$(states_of r-f-2)" = "${ST_STARTED} ${ST_DONE}" ]
  [ "$(outputs_of r-f-2 | grep -c .)" -eq 1 ]
}

# --- CONTINUOUS -----------------------------------------------------------------------

@test "CONTINUOUS: STARTED, every input gives an output, STOP gives DONE, then inputs give none" {
  start_target
  wait_for_endpoints
  run_probe "$(plan '{"wait_match": 30}' "$(act_command r-cont-1 "${MODE_CONTINUOUS}")" '{"spin": 0.5}' \
    "$(act_publish "$(poses_msg r-in-1 a:1:1.5:0.25:2.0)")" \
    "$(act_publish "$(poses_msg r-in-2 a:2:0.5:1.25:1.0)")" \
    '{"until_outputs": 2, "timeout": 10}' \
    "$(act_command r-cont-1 "${MODE_STOP}")" \
    '{"until_status": {"request_id": "r-cont-1", "states": [2]}, "timeout": 10}' \
    "$(act_publish "$(poses_msg r-in-3 a:3:1.5:0.25:2.0)")" '{"spin": 2}')"
  show
  [ "$(states_of r-cont-1)" = "${ST_STARTED} ${ST_DONE}" ]
  [ "$(outputs_of r-in-1 | grep -c .)" -eq 1 ]
  [ "$(outputs_of r-in-2 | grep -c .)" -eq 1 ]
  [ -z "$(outputs_of r-in-3)" ]
}

@test "CONTINUOUS: a failed input is only logged (WARN naming input/pose and its request_id), never FAILED" {
  start_rosout
  start_run --params-file "$(repo_params)"
  wait_for_endpoints
  run_probe "$(plan '{"wait_match": 30}' "$(act_command r-cont-2 "${MODE_CONTINUOUS}")" '{"spin": 0.5}' \
    "$(act_publish "$(poses_msg r-cin-1 a:1:1.5:0.25:2.0)")" '{"spin": 2}' \
    "$(act_command r-cont-2 "${MODE_STOP}")" \
    '{"until_status": {"request_id": "r-cont-2", "states": [2]}, "timeout": 10}')"
  show
  [ "$(states_of r-cont-2)" = "${ST_STARTED} ${ST_DONE}" ]
  [ -z "$(statuses_of r-cin-1)" ]
  [ "$(output_count)" -eq 0 ]
  wait_for_record "${ROS_WARN}" input/pose r-cin-1 target ||
    { echo "no WARN naming input/pose, r-cin-1 and target"; rosout_records 0; false; }
}

# --- Wiring (layer 4) --------------------------------------------------------------------

# announce <entries json>: publish one Wiring and let it settle (the node
# keeps the last announcement after the publisher is gone, contract 4.5).
announce() {
  run_probe "$(plan '{"wait_match": 30}' "{\"wiring\": $1}" '{"spin": 2}')"
}

# wait_for_topics <subscriber> <publisher>: poll the node's data topics
# (~20 s) until they are these.
wait_for_topics() {
  local info=""
  for _ in $(seq 1 20); do
    info="$(ros2 node info --no-daemon --spin-time 1 "${NODE}" 2>/dev/null)" || true
    [[ "$(node_topics Subscribers "${info}")" == "$1" && "$(node_topics Publishers "${info}")" == "$2" ]] && return 0
    sleep 1
  done
  echo "want sub [$1] pub [$2]; last info:"
  echo "${info}"
  return 1
}

@test "Wiring, enabled: this step's entries rewire pose and comparison, and ONCE runs on the new topics" {
  start_target -p scheduler.wiring.enabled:=true
  wait_for_endpoints
  announce "[[\"not_${SCHED_STEP}\", \"pose\", \"/w/other\"], [\"${SCHED_STEP}\", \"pose\", \"/w/pose\"], [\"${SCHED_STEP}\", \"comparison\", \"/w/comparison\"]]"
  wait_for_topics /w/pose /w/comparison
  run_probe "$(plan '{"wait_match": 30}' "$(act_command r-w-1 "${MODE_ONCE}")" \
    "$(act_publish "$(poses_msg r-w-1 a:3:1.5:0.25:2.0)" /w/pose)" "$(act_until_end r-w-1)" \
    '{"until_outputs": 1, "timeout": 3}')" /w/comparison
  show
  [ "$(states_of r-w-1)" = "${ST_STARTED} ${ST_DONE}" ]
  [ "$(outputs_of r-w-1 /w/comparison | grep -c .)" -eq 1 ]
}

@test "Wiring, disabled (scheduler.wiring.enabled false): the announcement is ignored" {
  start_target -p scheduler.wiring.enabled:=false
  wait_for_endpoints
  announce "[[\"${SCHED_STEP}\", \"pose\", \"/w/pose\"], [\"${SCHED_STEP}\", \"comparison\", \"/w/comparison\"]]"
  sleep 3
  wait_for_topics "${IN_TOPIC}" "${OUT_TOPIC}"
}

@test "Wiring for another step only: the node keeps its topics" {
  start_target -p scheduler.wiring.enabled:=true
  wait_for_endpoints
  announce "[[\"not_${SCHED_STEP}\", \"pose\", \"/w/pose\"], [\"not_${SCHED_STEP}\", \"comparison\", \"/w/comparison\"]]"
  sleep 3
  wait_for_topics "${IN_TOPIC}" "${OUT_TOPIC}"
}

# --- scheduler.* given at start ---------------------------------------------------------

@test "scheduler.step and scheduler.node from -p: the node follows the given step and scheduler" {
  start_target -p scheduler.step:=cmp_x -p scheduler.node:=/sched_t/pipeline_scheduler
  SCHED_STEP=cmp_x
  SCHED_NODE=/sched_t/pipeline_scheduler
  wait_for_endpoints
  once r-p-1 "$(poses_msg r-p-1 a:3:1.5:0.25:2.0)"
  show
  [ "$(states_of r-p-1)" = "${ST_STARTED} ${ST_DONE}" ]
  [ "$(outputs_of r-p-1 | grep -c .)" -eq 1 ]
}
