# Shared helpers for the specs that run the node pose_compare
# (06_pose_compare_node, 07_param_layers_qos, 09_logging, 10_ready,
# 11_pose_compare_io). Load after test_helper.
#
# The node subscribes ~/input/pose (vision_interfaces/msg/ObjectPoseArray)
# and publishes ~/output/comparison (vision_interfaces/msg/PoseComparisonArray);
# vision_interfaces v0.1.0 must be available to colcon and to the ros2 CLI.
#
# The repo is colcon-built once per container run from its own writable
# copy (${RS_WS}/node_src). That copy also gets files planted under config/
# that are not top-level *.param.yaml (a base component directory
# config/shell/ and a stray top-level file): only the top-level
# *.param.yaml files may end up in share/pose_compare_ros/config/ (07 checks this).
#
# Each node test runs on its own ROS_DOMAIN_ID (localhost only), under a
# timeout; node_teardown stops the node (and the launch process).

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
  export ROS_DOMAIN_ID=$(($1 + BATS_TEST_NUMBER))
  ROSOUT_LOG="${BATS_TEST_TMPDIR}/rosout.yaml"
  ROSOUT_PID=""
  export ROS_LOCALHOST_ONLY=1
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

# colcon build the build copy once per container run (pose_compare_ros and what it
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
          --packages-up-to pose_compare_ros \
          --build-base "${ws}/build" \
          --install-base "${ws}/install" \
          --event-handlers console_direct+
    ) >"${ws}/build.log" 2>&1 || rc=$?
    echo "${rc}" >"${ws}/build.status"
  fi
}

# Fail the test (with the build log) unless colcon built pose_compare_ros.
require_build() {
  if [[ "$(cat "${NODE_WS}/build.status")" != "0" ]]; then
    echo "colcon build of pose_compare_ros failed:"
    tail -n 60 "${NODE_WS}/build.log"
    return 1
  fi
  [[ -f "${NODE_WS}/install/setup.bash" ]] || { echo "no install/setup.bash"; return 1; }
}

# share/pose_compare_ros of the colcon install.
share_dir() {
  ros2 pkg prefix --share pose_compare_ros 2>/dev/null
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
    <include file="\$(find-pkg-share pose_compare_ros)/launch/pose_compare.launch.xml">
${args}    </include>
  </group>
</launch>
XML
  start_node ros2 launch "${wrapper}"
}

# start_run <ros args...>: `ros2 run pose_compare_ros pose_compare` in namespace /t.
start_run() {
  require_build || return 1
  start_node ros2 run pose_compare_ros "${NODE_EXEC}" --ros-args -r __ns:=/t "$@"
}

# Topics listed under "<section>:" of `ros2 node info`, minus the ones
# every node has.
node_topics() {
  local section="$1" info="$2"
  awk -v want="  ${section}:" '
    /^  [A-Z][A-Za-z ]*:$/ { insec = ($0 == want); next }
    insec && /^    \// { sub(/^ +/, ""); sub(/:.*/, ""); print }
  ' <<<"${info}" | grep -vxE '/parameter_events|/rosout' | sort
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

# roundtrip <msg>: publish the ObjectPoseArray <msg> (poses_msg) on the
# input until one PoseComparisonArray arrives on the output. Sets RECEIVED
# to that message as YAML (read it with received_get).
roundtrip() {
  local msg="$1" got="${BATS_TEST_TMPDIR}/echo.out"
  wait_for_endpoints || return 1
  timeout --kill-after=5 30 ros2 topic echo --no-daemon --once "${OUT_TOPIC}" "${OUT_TYPE}" \
    >"${got}" 2>&1 &
  local echo_pid=$!
  timeout --signal=INT --kill-after=5 40 ros2 topic pub -r 2 "${IN_TOPIC}" "${IN_TYPE}" \
    "${msg}" >/dev/null 2>&1 3>&- &
  PUB_PID=$!
  local rc=0
  wait "${echo_pid}" || rc=$?
  kill -INT "${PUB_PID}" 2>/dev/null || true
  if [[ "${rc}" -ne 0 ]]; then
    echo "no message on ${OUT_TOPIC} (echo exit ${rc}):"
    cat "${got}"
    dump_node_log
    return 1
  fi
  # shellcheck disable=SC2034 # read by the specs through received_get
  RECEIVED="$(sed '/^---$/d' "${got}")"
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

# expect_no_output <msg> <seconds>: publish <msg> (3 times, once the
# subscription is matched) and fail if anything arrives on the output
# within <seconds>.
expect_no_output() {
  local msg="$1" secs="$2" got="${BATS_TEST_TMPDIR}/silence.out"
  wait_for_endpoints || return 1
  timeout --signal=INT --kill-after=5 "$((secs + 10))" \
    ros2 topic echo --no-daemon --once "${OUT_TOPIC}" "${OUT_TYPE}" >"${got}" 2>&1 3>&- &
  local echo_pid=$!
  sleep 2
  timeout --signal=INT --kill-after=5 30 ros2 topic pub -w 1 -t 3 -r 2 "${IN_TOPIC}" "${IN_TYPE}" \
    "${msg}" >/dev/null 2>&1 3>&- || true
  sleep "${secs}"
  kill -INT -- "-${echo_pid}" 2>/dev/null || kill -INT "${echo_pid}" 2>/dev/null || true
  wait "${echo_pid}" 2>/dev/null || true
  if grep -q 'comparisons' "${got}"; then
    echo "unexpected message on ${OUT_TOPIC}:"
    cat "${got}"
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
