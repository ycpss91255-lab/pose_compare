#!/usr/bin/env bats
# pose_compare#2: the repo and node names follow the template's
# "從範本建立 node repo" steps 2 and 3. Repo (image) name and node name
# are both pose_compare; the ROS package and crate are pose_compare_ros.
# Test-tools image (yq), repo mounted read-only. The installed result is
# checked in test/bats/unit/06_pose_compare_node.bats.

NODE=pose_compare

setup() {
  load test_helper
}

# --- repo name: image and CI ---------------------------------------------------

@test "setup.toml pins the image name: first [[image.rules]] rule is string:pose_compare" {
  local rule
  rule="$(yq -p toml -oy '.image.rules[0].rule' "${RS_SRC}/setup.toml")"
  echo "first image rule: [${rule}]"
  [ "${rule}" = "string:pose_compare" ]
}

@test "every workflow job that sets with.image_name uses pose_compare" {
  local f got n=0 bad=""
  while IFS= read -r f; do
    while IFS= read -r got; do
      n=$((n + 1))
      echo "${f#"${RS_SRC}/"}: image_name=${got}"
      [ "${got}" = "${NODE}" ] || bad+=" ${got}"
    done < <(yq '.jobs[] | select(.with.image_name != null) | .with.image_name' "${f}")
  done < <(rs_workflow_files)
  [ "${n}" -gt 0 ] || { echo "no job sets with.image_name"; false; }
  [ -z "${bad}" ] || { echo "image_name not ${NODE}:${bad}"; false; }
}

@test "every workflow job that sets with.archive_name_prefix uses pose_compare" {
  local f got n=0 bad=""
  while IFS= read -r f; do
    while IFS= read -r got; do
      n=$((n + 1))
      echo "${f#"${RS_SRC}/"}: archive_name_prefix=${got}"
      [ "${got}" = "${NODE}" ] || bad+=" ${got}"
    done < <(yq '.jobs[] | select(.with.archive_name_prefix != null) | .with.archive_name_prefix' "${f}")
  done < <(rs_workflow_files)
  [ "${n}" -gt 0 ] || { echo "no job sets with.archive_name_prefix"; false; }
  [ -z "${bad}" ] || { echo "archive_name_prefix not ${NODE}:${bad}"; false; }
}

# --- node name: bin, config, schema, launch --------------------------------------

@test "ros/Cargo.toml: bin target pose_compare at src/main.rs, no bin ros_node" {
  local bins
  bins="$(yq -p toml -oy '(.bin // []) | .[] | .name + " " + .path' "${RS_SRC}/ros/Cargo.toml")"
  echo "bin targets: [${bins}]"
  grep -qx "${NODE} src/main.rs" <<<"${bins}"
  ! grep -q '^ros_node ' <<<"${bins}"
}

@test "ros/src/main.rs sets NODE_NAME to pose_compare" {
  grep -nE 'const NODE_NAME' "${RS_SRC}/ros/src/main.rs" || true
  grep -qE "^const NODE_NAME: &str = \"${NODE}\";" "${RS_SRC}/ros/src/main.rs"
}

@test "ros/share/config/pose_compare.param.yaml is a symlink to ../../../config/pose_compare.param.yaml" {
  local link="${RS_SRC}/ros/share/config/${NODE}.param.yaml"
  [ -L "${link}" ] || { echo "not a symlink: ros/share/config/${NODE}.param.yaml"; ls -la "${RS_SRC}/ros/share/config"; false; }
  echo "target: $(readlink "${link}")"
  [ "$(readlink "${link}")" = "../../../config/${NODE}.param.yaml" ]
  [ -f "${link}" ] || { echo "dangling symlink"; false; }
}

@test "no ros_node.* file is left in config/, schema/, launch/ or ros/share/config/" {
  local left
  left="$(cd "${RS_SRC}" && find config schema launch ros/share/config -maxdepth 1 -name 'ros_node.*' 2>/dev/null)"
  echo "left over: [${left}]"
  [ -z "${left}" ]
}

@test "launch/pose_compare.launch.xml: every node is exec/name pose_compare and loads config/pose_compare.param.yaml" {
  local f="${RS_SRC}/launch/${NODE}.launch.xml" execs names
  [ -f "${f}" ] || { echo "missing launch/${NODE}.launch.xml"; false; }
  execs="$(yq -p xml -oy '[.launch.node] | flatten | .[] | ."+@exec"' "${f}" | sort -u)"
  names="$(yq -p xml -oy '[.launch.node] | flatten | .[] | ."+@name"' "${f}" | sort -u)"
  echo "exec: [${execs}] name: [${names}]"
  [ "${execs}" = "${NODE}" ]
  [ "${names}" = "${NODE}" ]
  grep -qF "\$(find-pkg-share pose_compare_ros)/config/${NODE}.param.yaml" "${f}"
}
