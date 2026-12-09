#!/usr/bin/env bats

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
  hits="$(grep -rIl --exclude-dir=.git --exclude-dir=target --exclude-dir=log \
    --exclude-dir=.base --exclude-dir=.claude --exclude-dir=build --exclude-dir=install \
    --exclude=node-spec.md --exclude=package_name.bats \
    -w node_ros "${RS_SRC}" || true)"
  echo "files naming node_ros: [${hits}]"
  [ -z "${hits}" ]
}
