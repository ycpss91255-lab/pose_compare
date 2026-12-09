#!/usr/bin/env bats
# pose_compare#2: package and crate names are unique system-wide
# (`<module>_core` / `<module>_ros`): the ROS package and the Cargo crate of
# ros/ are pose_compare_ros (the template's node_ros is gone); the core crate
# stays pose_compare_core. Test-tools image (yq), repo mounted read-only.

setup() {
  load test_helper
}

@test "ros/Cargo.toml: crate name is pose_compare_ros" {
  run yq -p toml -oy '.package.name' "${RS_SRC}/ros/Cargo.toml"
  echo "name=[${output}]"
  [ "${output}" = pose_compare_ros ]
}

@test "core/Cargo.toml: crate name stays pose_compare_core" {
  run yq -p toml -oy '.package.name' "${RS_SRC}/core/Cargo.toml"
  echo "name=[${output}]"
  [ "${output}" = pose_compare_core ]
}

@test "ros/package.xml: ROS package name is pose_compare_ros" {
  run yq -p xml -oy '.package.name' "${RS_SRC}/ros/package.xml"
  echo "name=[${output}]"
  [ "${output}" = pose_compare_ros ]
}

@test "Cargo.lock has pose_compare_ros and no node_ros package" {
  run yq -p toml -oy '.package[].name' "${RS_SRC}/Cargo.lock"
  echo "packages: ${output//$'\n'/ }"
  grep -qx pose_compare_ros <<<"${output}"
  ! grep -qx node_ros <<<"${output}"
}

@test "no tracked file names node_ros any more" {
  local hits
  # Every file of the repo except build output, logs, git metadata, the
  # template subtree (.base), the template's node spec (doc/node-spec.md,
  # which describes the template and names its node_ros), this spec and
  # test/sh/readme_test.sh (which checks the README no longer names it).
  hits="$(grep -rIl --exclude-dir=.git --exclude-dir=target --exclude-dir=log \
    --exclude-dir=.base --exclude-dir=.claude --exclude-dir=build --exclude-dir=install \
    --exclude=node-spec.md --exclude=package_name.bats --exclude=readme_test.sh \
    -w node_ros "${RS_SRC}" || true)"
  echo "files naming node_ros: [${hits}]"
  [ -z "${hits}" ]
}
