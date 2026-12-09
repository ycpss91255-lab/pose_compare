# Shared helpers for the specs that run the node pose_compare
# (06_pose_compare_node, 07_param_layers_qos, 09_logging, 10_ready,
# 11_pose_compare_io). Load after test_helper.
#
# The node subscribes ~/input/pose (vision_interfaces/msg/ObjectPoseArray)
# and publishes ~/output/comparison (vision_interfaces/msg/PoseComparisonArray);
# vision_interfaces v0.1.0 must be available to colcon and to the ros2 CLI.
# ROS package and crate: pose_compare_ros (PKG).
#
# Scheduler integration (pipeline_scheduler v0.1.1, contract 1.2 / 1.3 / 5;
# system decision 2026-12-09: no standalone mode): the node computes only
# when the scheduler commands it -- a StepCommand ONCE for its step (with the
# input of the same request_id) or CONTINUOUS until STOP. Without a command,
# an input gives no output. The specs play the scheduler with step_probe.py:
# roundtrip / expect_no_output send a ONCE for the message's request_id and
# then the message. SCHED_NODE / SCHED_STEP are the repo param file's
# scheduler.node / scheduler.step; a spec that starts the node with other
# values (-p scheduler.step:=...) sets them to match.
#
# The repo is colcon-built once per container run from its own writable
# copy (${RS_WS}/node_src). That copy also gets files planted under config/
# that are not top-level *.param.yaml (a base component directory
# config/shell/ and a stray top-level file): only the top-level
# *.param.yaml files may end up in share/pose_compare_ros/config/ (07 checks this).
#
# Each node test runs on its own ROS_DOMAIN_ID (localhost only), under a
# timeout; node_teardown stops the node (and the launch process).

PKG=pose_compare_ros
NODE_EXEC=pose_compare
NODE=/t/pose_compare
IN_TOPIC=/t/pose_compare/input/pose
OUT_TOPIC=/t/pose_compare/output/comparison
IN_TYPE=vision_interfaces/msg/ObjectPoseArray
OUT_TYPE=vision_interfaces/msg/PoseComparisonArray
NODE_WS="${RS_WS}/node_ws"
NODE_SRC="${RS_WS}/node_src"

# Files planted in the build copy, relative to its root (see above).
RS_PLANTED_CONFIG=(config/shell/x config/shell/extra.param.yaml config/notes.txt)

# Call from setup(): sources the install, sets the per-test node state.
# <domain base>: ROS_DOMAIN_ID = base + test number (one base per file).
node_setup() {
  if [[ -f "${NODE_WS}/install/setup.bash" ]]; then
    # shellcheck disable=SC1091
    source "${NODE_WS}/install/setup.bash"
  fi
  NODE_LOG="${BATS_TEST_TMPDIR}/node.log"
  NODE_PID=""
  PUB_PID=""
  SCHED_NODE="$(repo_sched_param node)"
  SCHED_STEP="$(repo_sched_param step)"
  STATUS_FILE="${BATS_TEST_TMPDIR}/step_status.jsonl"
  OUTPUT_FILE="${BATS_TEST_TMPDIR}/outputs.jsonl"
  : >"${STATUS_FILE}"
  : >"${OUTPUT_FILE}"
  export ROS_DOMAIN_ID=$(($1 + BATS_TEST_NUMBER))
  ROSOUT_LOG="${BATS_TEST_TMPDIR}/rosout.yaml"
  ROSOUT_PID=""
  export ROS_LOCALHOST_ONLY=1
}

# repo_sched_param <name>: scheduler.<name> of the repo param file (empty
# when it has none).
repo_sched_param() {
  python3 -c '
import sys, yaml
p = yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"]
print(p.get("scheduler", {}).get(sys.argv[2], ""))
' "${RS_SRC}/config/pose_compare.param.yaml" "$1" 2>/dev/null || true
}

# Call from teardown().
node_teardown() {
  # First the /rosout recorder: the `wait` below would wait for it too.
  stop_rosout
  local pid
  for pid in "${PUB_PID}" "${NODE_PID}"; do
    [[ -n "${pid}" ]] || continue
    # GNU timeout leads its own process group: signal the whole group so
    # `ros2 launch` and the node it started both go.
    kill -INT -- "-${pid}" 2>/dev/null || kill -INT "${pid}" 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      kill -0 "${pid}" 2>/dev/null || break
      sleep 0.5
    done
    kill -KILL -- "-${pid}" 2>/dev/null || kill -KILL "${pid}" 2>/dev/null || true
  done
  wait 2>/dev/null || true
  # `ros2 topic pub` has no --no-daemon and starts a ros2 daemon: stop it.
  ros2 daemon stop >/dev/null 2>&1 || true
}

# colcon build the build copy once per container run (${PKG} and what it
# depends on); records exit status and log.
rs_node_build_once() {
  local ws="${NODE_WS}"
  if [[ ! -f "${ws}/build.status" ]]; then
    local src="${NODE_SRC}" rc=0 f
    rm -rf "${src}"
    mkdir -p "${src}" "${ws}"
    cp -a "${RS_SRC}/." "${src}/"
    rm -rf "${src}/target"
    for f in "${RS_PLANTED_CONFIG[@]}"; do
      mkdir -p "$(dirname "${src}/${f}")"
      echo "planted by the spec: must not be installed" >"${src}/${f}"
    done
    (
      cd "${ws}" &&
        COLCON_LOG_PATH="${ws}/log" colcon build \
          --base-paths "${src}" \
          --packages-up-to "${PKG}" \
          --build-base "${ws}/build" \
          --install-base "${ws}/install" \
          --event-handlers console_direct+
    ) >"${ws}/build.log" 2>&1 || rc=$?
    echo "${rc}" >"${ws}/build.status"
  fi
}

# Fail the test (with the build log) unless colcon built ${PKG}.
require_build() {
  if [[ "$(cat "${NODE_WS}/build.status")" != "0" ]]; then
    echo "colcon build of ${PKG} failed:"
    tail -n 60 "${NODE_WS}/build.log"
    return 1
  fi
  [[ -f "${NODE_WS}/install/setup.bash" ]] || { echo "no install/setup.bash"; return 1; }
}

# share/${PKG} of the colcon install.
share_dir() {
  ros2 pkg prefix --share "${PKG}" 2>/dev/null
}

# Installed repo param file (fails if missing).
repo_params() {
  local f
  f="$(share_dir)/config/pose_compare.param.yaml"
  [[ -f "${f}" ]] || { echo "not installed: ${f}" >&2; return 1; }
  echo "${f}"
}

# Target arguments for a node run: -p target.enabled:=true and
# target.position.{x,y,z} (metres).  target_args <x> <y> <z>
target_args() {
  echo "-p target.enabled:=true -p target.position.x:=$1 -p target.position.y:=$2 -p target.position.z:=$3"
}

# start_node <cmd...>: run cmd under timeout (its own process group), in
# the background.
start_node() {
  timeout --signal=INT --kill-after=5 120 "$@" >"${NODE_LOG}" 2>&1 3>&- &
  NODE_PID=$!
}

# start_launch [<name>:=<value>...]: `ros2 launch` the installed
# pose_compare.launch.xml pushed into namespace /t, via a wrapper launch file
# that passes the given launch arguments to the include.
start_launch() {
  require_build || return 1
  local wrapper="${BATS_TEST_TMPDIR}/wrap.launch.xml" a args=""
  for a in "$@"; do
    args+="      <arg name=\"${a%%:=*}\" value=\"${a#*:=}\"/>"$'\n'
  done
  cat >"${wrapper}" <<XML
<launch>
  <group>
    <push-ros-namespace namespace="t"/>
    <include file="\$(find-pkg-share ${PKG})/launch/pose_compare.launch.xml">
${args}    </include>
  </group>
</launch>
XML
  start_node ros2 launch "${wrapper}"
}

# start_run <ros args...>: `ros2 run pose_compare_ros pose_compare` in
# namespace /t.
start_run() {
  require_build || return 1
  start_node ros2 run "${PKG}" "${NODE_EXEC}" --ros-args -r __ns:=/t "$@"
}

# All topics listed under "<section>:" of `ros2 node info`.
node_topics_all() {
  local section="$1" info="$2"
  awk -v want="  ${section}:" '
    /^  [A-Z][A-Za-z ]*:$/ { insec = ($0 == want); next }
    insec && /^    \// { sub(/^ +/, ""); sub(/:.*/, ""); print }
  ' <<<"${info}" | sort
}

# The data topics under "<section>:" of `ros2 node info`: minus the ones
# every node has and the scheduler's (<SCHED_NODE>/...).
node_topics() {
  node_topics_all "$@" | grep -vxE '/parameter_events|/rosout' |
    { if [[ -n "${SCHED_NODE}" ]]; then grep -vF "${SCHED_NODE}/"; else cat; fi; } || true
}

dump_node_log() {
  echo "node log:"
  cat "${NODE_LOG}"
}

# wait_for_endpoints: poll `ros2 node info /t/pose_compare` until it shows a
# subscriber and a publisher of its own (~30 s). Sets SUBS / PUBS.
wait_for_endpoints() {
  local info=""
  SUBS="" PUBS=""
  for _ in $(seq 1 15); do
    if ! kill -0 "${NODE_PID}" 2>/dev/null; then
      echo "node exited early"
      dump_node_log
      return 1
    fi
    info="$(ros2 node info --no-daemon --spin-time 1 "${NODE}" 2>/dev/null)" || true
    SUBS="$(node_topics Subscribers "${info}")"
    PUBS="$(node_topics Publishers "${info}")"
    [[ -n "${SUBS}" && -n "${PUBS}" ]] && return 0
    sleep 1
  done
  echo "timed out waiting for ${NODE} endpoints; last info:"
  echo "${info}"
  dump_node_log
  return 1
}

# poses_msg <request_id> [<prompt_name>:<instance_id>:<x>:<y>:<z>]...: an
# ObjectPoseArray in `ros2 topic pub` YAML; header.frame_id is "cam",
# header.stamp 12.5 s; orientation identity, normal (0, 0, -1).
poses_msg() {
  python3 -c '
import json, sys
rid, items = sys.argv[1], sys.argv[2:]
poses = []
for it in items:
    name, iid, x, y, z = it.split(":")
    poses.append({
        "prompt_name": name, "instance_id": int(iid),
        "pose": {"position": {"x": float(x), "y": float(y), "z": float(z)},
                 "orientation": {"x": 0.0, "y": 0.0, "z": 0.0, "w": 1.0}},
        "normal": {"x": 0.0, "y": 0.0, "z": -1.0},
    })
print(json.dumps({"header": {"request_id": rid,
                             "stamp": {"sec": 12, "nanosec": 500000000},
                             "frame_id": "cam"},
                  "poses": poses}))
' "$@"
}

STEP_PROBE="${BATS_TEST_DIRNAME}/step_probe.py"

# Scheduler constants (contract 1.2 / 1.3).
MODE_ONCE=1
MODE_CONTINUOUS=2
MODE_STOP=3
ST_STARTED=1
ST_DONE=2
ST_FAILED=3

# plan <action json>...: a step_probe plan (JSON list) from its actions.
plan() {
  python3 -c 'import json, sys; print(json.dumps([json.loads(a) for a in sys.argv[1:]]))' "$@"
}

# act_command <request_id> <mode> [<step> [<timeout_ms>]]: a command action
# (step defaults to SCHED_STEP, timeout_ms to 5000).
act_command() {
  printf '{"command": {"request_id": "%s", "mode": %s, "step": "%s", "timeout_ms": %s}}' \
    "$1" "$2" "${3:-${SCHED_STEP}}" "${4:-5000}"
}

# act_publish <msg json> [<topic>]: publish an ObjectPoseArray (default IN_TOPIC).
act_publish() {
  printf '{"publish": %s, "topic": "%s"}' "$1" "${2:-${IN_TOPIC}}"
}

# act_until_end <request_id> [<timeout s>]: wait for its DONE or FAILED.
act_until_end() {
  printf '{"until_status": {"request_id": "%s", "states": [%s, %s]}, "timeout": %s}' \
    "$1" "${ST_DONE}" "${ST_FAILED}" "${2:-15}"
}

# run_probe <plan json> [<output topic>...]: run step_probe.py against
# SCHED_NODE (default output topic: OUT_TOPIC). Outputs go to OUTPUT_FILE,
# StepStatus records to STATUS_FILE.
run_probe() {
  [[ -n "${SCHED_NODE}" && -n "${SCHED_STEP}" ]] || {
    echo "no scheduler.node / scheduler.step (repo param file: node=[${SCHED_NODE}] step=[${SCHED_STEP}])"
    return 2
  }
  local p="${BATS_TEST_TMPDIR}/plan.json" outs=() t rc=0
  echo "$1" >"${p}"
  shift
  [[ $# -gt 0 ]] || set -- "${OUT_TOPIC}"
  for t in "$@"; do outs+=(--out "${t}"); done
  timeout --signal=INT --kill-after=5 90 python3 "${STEP_PROBE}" --sched "${SCHED_NODE}" \
    --plan "${p}" --outputs "${OUTPUT_FILE}" --statuses "${STATUS_FILE}" "${outs[@]}" \
    >"${BATS_TEST_TMPDIR}/probe.out" 2>&1 3>&- || rc=$?
  if [[ "${rc}" -ne 0 ]]; then
    echo "step_probe failed (exit ${rc}):"
    cat "${BATS_TEST_TMPDIR}/probe.out"
    dump_node_log
    return 1
  fi
}

# request_id_of <msg json>
request_id_of() {
  python3 -c 'import json, sys; print(json.loads(sys.argv[1])["header"]["request_id"])' "$1"
}

# statuses_of <request_id>: "<state> <detail>" per StepStatus of that
# request in STATUS_FILE, in order (1 STARTED, 2 DONE, 3 FAILED).
statuses_of() {
  python3 -c '
import json, sys
for line in open(sys.argv[1]):
    s = json.loads(line)
    if s["request_id"] == sys.argv[2]:
        print(s["state"], s["detail"])
' "${STATUS_FILE}" "$1"
}

# outputs_of <request_id> [<topic>]: the outputs (JSON, one per line) whose
# header.request_id is <request_id> (and that came on <topic>, if given).
outputs_of() {
  python3 -c '
import json, sys
for line in open(sys.argv[1]):
    o = json.loads(line)
    if o["msg"]["header"]["request_id"] == sys.argv[2] and (len(sys.argv) < 4 or o["topic"] == sys.argv[3]):
        print(json.dumps(o["msg"]))
' "${OUTPUT_FILE}" "$@"
}

# output_count: number of outputs recorded.
output_count() {
  grep -c . "${OUTPUT_FILE}" || true
}

# roundtrip <msg>: as the scheduler, send a StepCommand ONCE for the
# message's request_id, publish the ObjectPoseArray <msg> (poses_msg), wait
# for the request's DONE / FAILED and its output. Sets RECEIVED to that
# PoseComparisonArray as JSON (read it with received_get); fails if none.
roundtrip() {
  local msg="$1" rid
  rid="$(request_id_of "${msg}")"
  wait_for_endpoints || return 1
  run_probe "$(plan '{"wait_match": 30}' "$(act_command "${rid}" "${MODE_ONCE}")" \
    "$(act_publish "${msg}")" "$(act_until_end "${rid}")" \
    '{"until_outputs": 1, "timeout": 3}')" || return 1
  # shellcheck disable=SC2034 # read by the specs through received_get
  RECEIVED="$(outputs_of "${rid}" | head -n 1)"
  if [[ -z "${RECEIVED}" ]]; then
    echo "no PoseComparisonArray for ${rid} on ${OUT_TOPIC}; StepStatus of ${rid}:"
    statuses_of "${rid}"
    dump_node_log
    return 1
  fi
}

# received_get <python expression on m>: evaluate against the RECEIVED
# message (a dict), e.g. received_get 'm["comparisons"][0]["dx"]'.
received_get() {
  python3 -c '
import sys, yaml
m = yaml.safe_load(sys.stdin.read())
print(eval(sys.argv[1]))
' "$1" <<<"${RECEIVED}"
}

# expect_no_output <msg> <seconds>: as the scheduler, send a StepCommand
# ONCE for the message's request_id and publish <msg>; wait for the
# request's DONE / FAILED, listen <seconds> more and fail if an output for
# this request arrived or the node exited. (OUTPUT_FILE collects every probe
# run of the test, so only this request's outputs count.)
expect_no_output() {
  local msg="$1" secs="$2" rid got
  rid="$(request_id_of "${msg}")"
  wait_for_endpoints || return 1
  run_probe "$(plan '{"wait_match": 30}' "$(act_command "${rid}" "${MODE_ONCE}")" \
    "$(act_publish "${msg}")" "$(act_until_end "${rid}")" "{\"spin\": ${secs}}")" || return 1
  got="$(outputs_of "${rid}")"
  if [[ -n "${got}" ]]; then
    echo "unexpected message on ${OUT_TOPIC} for ${rid}:"
    echo "${got}"
    return 1
  fi
  if ! kill -0 "${NODE_PID}" 2>/dev/null; then
    echo "node exited"
    dump_node_log
    return 1
  fi
}

# rcl_interfaces/msg/Log level of WARN.
ROS_WARN=30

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
  [[ -n "${ROSOUT_PID:-}" ]] || return 0
  kill -INT -- "-${ROSOUT_PID}" 2>/dev/null || kill -INT "${ROSOUT_PID}" 2>/dev/null || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    kill -0 "${ROSOUT_PID}" 2>/dev/null || break
    sleep 0.5
  done
  kill -KILL -- "-${ROSOUT_PID}" 2>/dev/null || true
  ROSOUT_PID=""
}

# rosout_records <min level> [<string>...]: the recorded /rosout messages
# from a logger whose name contains pose_compare with level >= <min level>
# and whose message (msg field only) contains every <string>, one per line
# as "<level> <name> <msg>".
rosout_records() {
  python3 -c '
import sys, yaml
min_level, want = int(sys.argv[2]), sys.argv[3:]
for doc in open(sys.argv[1]).read().split("\n---"):
    try:
        m = yaml.safe_load(doc)
    except yaml.YAMLError:
        continue  # a record cut short by stopping the recorder
    if not isinstance(m, dict) or "level" not in m:
        continue
    msg = str(m.get("msg"))
    if ("pose_compare" in str(m.get("name", "")) and int(m["level"]) >= min_level
            and all(w in msg for w in want)):
        print(m["level"], m.get("name"), msg)
' "${ROSOUT_LOG}" "$@"
}

# wait_for_record <min level> <string>...: poll the recording (~20 s) until
# rosout_records finds a record.
wait_for_record() {
  for _ in $(seq 1 20); do
    [[ -n "$(rosout_records "$@")" ]] && return 0
    sleep 1
  done
  return 1
}
