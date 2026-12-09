#!/usr/bin/env bats
# pose_compare#2: the node pose_compare, built and started.
#
# Structure under test:
#   - node `pose_compare`: the bin target of the ros crate (ros/src/main.rs,
#     Cargo package pose_compare_ros). It subscribes ~/input/pose
#     (vision_interfaces/msg/ObjectPoseArray) and publishes
#     ~/output/comparison (vision_interfaces/msg/PoseComparisonArray).
#     Message behaviour: 11_pose_compare_io.bats.
#   - ROS package pose_compare_ros: ros/package.xml, built with colcon
#     (colcon-ros-cargo), runnable as `ros2 run pose_compare_ros pose_compare`.
#   - config/pose_compare.param.yaml, schema/pose_compare.schema.json and
#     launch/pose_compare.launch.xml live at the repo root and are installed to
#     share/pose_compare_ros/{config,schema,launch}/ (how is up to the
#     implementation; only the result is checked).
#
# Build, node start/stop and topic helpers: node_helper.bash (the repo is
# colcon-built once per container run from a writable copy; each node test
# has its own ROS_DOMAIN_ID and stops the node in teardown).

setup_file() {
  load test_helper
  load node_helper
  rs_node_build_once
}

setup() {
  load test_helper
  load node_helper
  node_setup 140
}

teardown() {
  node_teardown
}

# --- build and install -------------------------------------------------------

@test "colcon builds the repo: ROS package pose_compare_ros with executable pose_compare" {
  require_build
  run ros2 pkg executables pose_compare_ros
  echo "${output}"
  [ "${status}" -eq 0 ]
  grep -qx 'pose_compare_ros pose_compare' <<<"${output}"
}

@test "pose_compare is the bin target of the ros crate (ros/src/main.rs)" {
  local meta
  meta="$(rs_cargo_metadata)"
  python3 -c '
import json, os, sys
meta = json.load(sys.stdin)
want = os.path.realpath(os.path.join(sys.argv[1], "ros", "src", "main.rs"))
for p in meta["packages"]:
    if p["name"] != "pose_compare_ros":
        continue
    for t in p["targets"]:
        if t["name"] == "pose_compare" and "bin" in t["kind"]:
            got = os.path.realpath(t["src_path"])
            if got != want:
                sys.exit("pose_compare bin src_path %s, want %s" % (got, want))
            sys.exit(0)
    sys.exit("pose_compare_ros has no bin target pose_compare: %s"
             % [(t["name"], t["kind"]) for t in p["targets"]])
sys.exit("no package pose_compare_ros")
' "$(rs_stage_src)" <<<"${meta}"
}

@test "config, schema and launch files are installed to share/pose_compare_ros" {
  require_build
  local share f
  share="$(share_dir)"
  echo "share=${share}"
  for f in config/pose_compare.param.yaml schema/pose_compare.schema.json launch/pose_compare.launch.xml; do
    [[ -f "${share}/${f}" ]] || { echo "missing ${share}/${f}"; return 1; }
    cmp -s "${share}/${f}" "${RS_SRC}/${f}" || { echo "${f} differs from the repo copy"; return 1; }
  done
}

# --- running node ------------------------------------------------------------

@test "ros2 launch (namespace /t): /t/pose_compare subscribes input/pose, publishes output/comparison" {
  start_launch
  wait_for_endpoints
  echo "subscribers: ${SUBS}"
  echo "publishers:  ${PUBS}"
  [ "${SUBS}" = "${IN_TOPIC}" ]
  [ "${PUBS}" = "${OUT_TOPIC}" ]
}

@test "endpoint types: input/pose is ObjectPoseArray, output/comparison is PoseComparisonArray" {
  start_launch
  wait_for_endpoints
  local in_t out_t
  in_t="$(ros2 topic info --no-daemon "${IN_TOPIC}" | awk '/^Type:/ {print $2}')"
  out_t="$(ros2 topic info --no-daemon "${OUT_TOPIC}" | awk '/^Type:/ {print $2}')"
  echo "input type [${in_t}] output type [${out_t}]"
  [ "${in_t}" = "${IN_TYPE}" ]
  [ "${out_t}" = "${OUT_TYPE}" ]
}

@test "ros2 launch with the repo param file only (target unset): the node starts and keeps running" {
  start_launch
  wait_for_endpoints
  sleep 2
  kill -0 "${NODE_PID}" 2>/dev/null || { echo "node exited"; dump_node_log; false; }
}

@test "ros2 run without a param file: exits non-zero and logs a missing parameter" {
  require_build
  local params names
  params="$(repo_params)"
  # Every parameter the repo file sets (dotted names); the log must name one.
  names="$(python3 -c '
import sys, yaml
def walk(d, pre):
    for k, v in d.items():
        if isinstance(v, dict):
            yield from walk(v, pre + k + ".")
        else:
            yield pre + k
for n in walk(yaml.safe_load(open(sys.argv[1]))["/**"]["ros__parameters"], ""):
    print(n)
' "${params}")"
  run timeout --signal=INT --kill-after=5 30 ros2 run pose_compare_ros "${NODE_EXEC}" --ros-args -r __ns:=/t
  echo "exit=${status}"
  echo "${output}"
  [ "${status}" -ne 0 ]
  [ "${status}" -ne 124 ] && [ "${status}" -ne 137 ] || { echo "node did not exit by itself (timeout: exit ${status})"; false; }
  grep -qFf <(printf '%s\n' "${names}") <<<"${output}" ||
    { echo "log names none of: ${names}"; false; }
}

@test "ros2 run with a param file lacking a target parameter: fails naming it" {
  require_build
  local params p partial
  params="$(repo_params)"
  for p in target.enabled target.position.x target.position.y target.position.z; do
    partial="${BATS_TEST_TMPDIR}/no_${p}.param.yaml"
    python3 -c '
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
root = d["/**"]["ros__parameters"]
*path, last = sys.argv[3].split(".")
node = root
for k in path:
    node = node[k]
del node[last]
yaml.safe_dump(d, open(sys.argv[2], "w"))
' "${params}" "${partial}" "${p}"
    run timeout --signal=INT --kill-after=5 30 ros2 run pose_compare_ros "${NODE_EXEC}" \
      --ros-args -r __ns:=/t --params-file "${partial}"
    echo "without ${p}: exit=${status}"
    echo "${output}"
    [ "${status}" -ne 0 ] || return 1
    [ "${status}" -ne 124 ] && [ "${status}" -ne 137 ] || { echo "node did not exit by itself (timeout: exit ${status})"; return 1; }
    grep -qF "${p}" <<<"${output}" || { echo "log does not name ${p}"; return 1; }
  done
}

# drop_param <in> <out> <dotted.name>: copy of the param file without it.
# A parent map left empty is removed too (rcl rejects an empty map while
# parsing the file, before the node could name the missing parameter).
drop_param() {
  python3 -c '
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
*path, last = sys.argv[3].split(".")
chain = [d["/**"]["ros__parameters"]]
for k in path:
    chain.append(chain[-1][k])
del chain[-1][last]
for parent, k in reversed(list(zip(chain, path))):
    if parent[k]:
        break
    del parent[k]
yaml.safe_dump(d, open(sys.argv[2], "w"))
' "$@"
}

# expect_start_failure <what> <name> <ros args...>: the node exits by
# itself, non-zero, and its output names <name>.
expect_start_failure() {
  local what="$1" name="$2"
  shift 2
  run timeout --signal=INT --kill-after=5 30 ros2 run pose_compare_ros "${NODE_EXEC}" \
    --ros-args -r __ns:=/t "$@"
  echo "${what}: exit=${status}"
  echo "${output}"
  [ "${status}" -ne 0 ] || return 1
  [ "${status}" -ne 124 ] && [ "${status}" -ne 137 ] || { echo "node did not exit by itself (timeout: exit ${status})"; return 1; }
  grep -qF "${name}" <<<"${output}" || { echo "output does not name ${name}"; return 1; }
}

@test "ros2 run with a param file lacking a scheduler.* parameter: fails naming it (contract 5.1)" {
  require_build
  local params p partial
  params="$(repo_params)"
  for p in scheduler.step scheduler.node scheduler.wiring.enabled scheduler.input_buffer; do
    partial="${BATS_TEST_TMPDIR}/no_${p}.param.yaml"
    drop_param "${params}" "${partial}" "${p}" || { echo "repo param file has no ${p}"; return 1; }
    expect_start_failure "without ${p}" "${p}" --params-file "${partial}" || return 1
  done
}

@test "ros2 run with scheduler.node not absolute or scheduler.input_buffer 0: fails naming it (contract 1.5 / 5.1)" {
  require_build
  local params
  params="$(repo_params)"
  expect_start_failure "scheduler.node relative" scheduler.node \
    --params-file "${params}" -p scheduler.node:=pipeline_scheduler
  expect_start_failure "scheduler.node trailing /" scheduler.node \
    --params-file "${params}" -p scheduler.node:=/vision/pipeline_scheduler/
  expect_start_failure "scheduler.input_buffer 0" scheduler.input_buffer \
    --params-file "${params}" -p scheduler.input_buffer:=0
}

# --- repo param file vs schema (gate) -----------------------------------------
# In this suite, not test/bats/repo: param_schema.sh needs PyYAML and
# jsonschema, which the devel-test image has and the test-tools image lacks.
# The parameter and schema contents: 12_pose_compare_params.bats.

@test "repo root has config/pose_compare.param.yaml and schema/pose_compare.schema.json" {
  [ -f "${RS_SRC}/config/pose_compare.param.yaml" ] || { echo "missing config/pose_compare.param.yaml"; false; }
  [ -f "${RS_SRC}/schema/pose_compare.schema.json" ] || { echo "missing schema/pose_compare.schema.json"; false; }
}

@test "param_schema.sh --repo . passes on the repo root" {
  [ -f "${RS_SRC}/config/pose_compare.param.yaml" ] || { echo "missing config/pose_compare.param.yaml"; false; }
  cd "${RS_SRC}"
  run script/lint/param_schema.sh --repo .
  echo "exit=${status}"
  echo "${output}"
  [ "${status}" -eq 0 ]
}
