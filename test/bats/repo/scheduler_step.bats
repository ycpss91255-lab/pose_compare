#!/usr/bin/env bats
# pose_compare#2, scheduler integration (pipeline_scheduler v0.1.1,
# doc/contract.md 1 and 5):
#   - the crate pose_compare_ros depends on the integration crate
#     pipeline_scheduler_step (pipeline_scheduler's step/), pinned by git
#     tag v0.1.1 -- through [workspace.dependencies] or directly in
#     ros/Cargo.toml -- and Cargo.lock records it from that tag (the image
#     pre-fetches it, so `cargo --locked` builds offline: checked by the
#     colcon build of 06 and by 08_cargo_test);
#   - the ROS package depends on pipeline_scheduler_msgs, which the image
#     builds from the tag v0.1.1 with its commit checked, the same way as
#     vision_interfaces v0.1.0 (installed result: unit 14_scheduler_msgs);
#   - module.toml declares no [request_params]: pose_compare reads no
#     request parameter (contract 2).
# Test-tools image (yq), repo mounted read-only.

V011_COMMIT=bf204e5fc8f4dee7812587b9a2069679ab2cc7f4

setup() {
  load test_helper
  ROOT_TOML="${RS_SRC}/Cargo.toml"
  ROS_TOML="${RS_SRC}/ros/Cargo.toml"
  LOCK="${RS_SRC}/Cargo.lock"
}

# The dependency table of pipeline_scheduler_step as the ros crate resolves
# it (the workspace entry when ros/Cargo.toml says workspace = true), JSON.
dep_spec() {
  local ros
  ros="$(yq -p toml -oj '.dependencies.pipeline_scheduler_step // null' "${ROS_TOML}")"
  if [[ "$(yq -p json -r '.workspace // false' <<<"${ros}")" == true ]]; then
    yq -p toml -oj '.workspace.dependencies.pipeline_scheduler_step // null' "${ROOT_TOML}"
  else
    echo "${ros}"
  fi
}

@test "the ros crate depends on pipeline_scheduler_step" {
  run yq -p toml -oy '.dependencies | has("pipeline_scheduler_step")' "${ROS_TOML}"
  echo "${output}"
  [ "${output}" = true ]
}

@test "pipeline_scheduler_step comes from git ycpss91255-lab/pipeline_scheduler" {
  local spec url
  spec="$(dep_spec)"
  echo "spec: ${spec}"
  url="$(yq -p json -r '.git // ""' <<<"${spec}")"
  [[ "${url}" =~ ^https://github\.com/ycpss91255-lab/pipeline_scheduler(\.git)?$ ]]
}

@test "pipeline_scheduler_step is pinned to tag v0.1.1 (no branch, rev, path or version)" {
  local spec
  spec="$(dep_spec)"
  echo "spec: ${spec}"
  [ "$(yq -p json -r '.tag // ""' <<<"${spec}")" = v0.1.1 ]
  [ "$(yq -p json -r '[.branch, .rev, .path, .version] | map(select(. != null)) | length' <<<"${spec}")" = 0 ]
}

@test "Cargo.lock has pipeline_scheduler_step from the tag v0.1.1 (commit of the tag)" {
  run yq -p toml -oy '.package[] | select(.name == "pipeline_scheduler_step") | .source' "${LOCK}"
  echo "source=[${output}]"
  [[ "${output}" =~ ^git\+https://github\.com/ycpss91255-lab/pipeline_scheduler(\.git)?\?tag=v0\.1\.1#${V011_COMMIT}$ ]]
}

@test "Cargo.lock: pose_compare_ros depends on pipeline_scheduler_step" {
  run yq -p toml -r '.package[] | select(.name == "pose_compare_ros") | .dependencies[]' "${LOCK}"
  echo "pose_compare_ros deps: ${output//$'\n'/ }"
  grep -q '^pipeline_scheduler_step' <<<"${output}"
}

@test "ros/package.xml depends on pipeline_scheduler_msgs" {
  run yq -p xml -oy '[.package.depend] | flatten | .[]' "${RS_SRC}/ros/package.xml"
  echo "depends: ${output//$'\n'/ }"
  grep -qx pipeline_scheduler_msgs <<<"${output}"
}

@test "Dockerfile builds pipeline_scheduler_msgs from tag v0.1.1 and checks the tag's commit" {
  local df="${RS_SRC}/Dockerfile"
  grep -nE 'github\.com/ycpss91255-lab/pipeline_scheduler(\.git)?' "${df}" ||
    { echo "Dockerfile does not fetch ycpss91255-lab/pipeline_scheduler"; false; }
  grep -nE -- '--branch v0\.1\.1\b' "${df}" || { echo "no --branch v0.1.1"; false; }
  grep -nF "${V011_COMMIT}" "${df}" || { echo "commit of v0.1.1 not checked"; false; }
  grep -nF pipeline_scheduler_msgs "${df}" || { echo "pipeline_scheduler_msgs not built"; false; }
}

@test "Dockerfile still builds vision_interfaces v0.1.0" {
  grep -nE -- '--branch v0\.1\.0\b' "${RS_SRC}/Dockerfile"
  grep -nF ce678b05dd4c97e0e4b044ed746294329b6420c0 "${RS_SRC}/Dockerfile"
}

@test "module.toml declares no [request_params] (pose_compare reads no request parameter)" {
  run yq -p toml -oy 'has("request_params")' "${RS_SRC}/module.toml"
  echo "${output}"
  [ "${output}" = false ]
}
