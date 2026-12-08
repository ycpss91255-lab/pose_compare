#!/usr/bin/env bats
# pose_compare#2: module.toml declares the node's ports for the scheduler
# (pipeline_scheduler module contract, doc/contract.md section 2):
#   [module] name = pose_compare
#   [[inputs]]  port = pose        type = vision_interfaces/msg/ObjectPoseArray
#   [[outputs]] port = comparison  type = vision_interfaces/msg/PoseComparisonArray
# Rules checked here (the contract crate's parse rules): known keys only,
# names non-empty, types `<pkg>/msg/<Type>`, no port name shared between
# inputs and outputs (G8). The ports must match the param file:
# topics.<dir>.<port> = ~/<dir>/<port> and qos.<dir>.<port>, and the param
# file has no other port. Test-tools image (yq), repo mounted read-only.

setup() {
  load test_helper
  MT="${RS_SRC}/module.toml"
  PARAMS="${RS_SRC}/config/pose_compare.param.yaml"
}

require_module_toml() {
  [ -f "${MT}" ] || { echo "missing module.toml"; return 1; }
}

# ports <inputs|outputs>: "<port> <type>" per declared port.
ports() {
  yq -p toml -oy "(.$1 // []) | .[] | .port + \" \" + .type" "${MT}"
}

@test "module.toml exists and [module].name is pose_compare" {
  require_module_toml
  local name
  name="$(yq -p toml -oy '.module.name' "${MT}")"
  echo "name=[${name}]"
  [ "${name}" = pose_compare ]
}

@test "module.toml has exactly one input: pose, vision_interfaces/msg/ObjectPoseArray" {
  require_module_toml
  local got
  got="$(ports inputs)"
  echo "inputs: [${got}]"
  [ "${got}" = "pose vision_interfaces/msg/ObjectPoseArray" ]
}

@test "module.toml has exactly one output: comparison, vision_interfaces/msg/PoseComparisonArray" {
  require_module_toml
  local got
  got="$(ports outputs)"
  echo "outputs: [${got}]"
  [ "${got}" = "comparison vision_interfaces/msg/PoseComparisonArray" ]
}

@test "module.toml: only known keys (module.name, inputs/outputs port+type, request_params.keys)" {
  require_module_toml
  local top mod portkeys rp
  top="$(yq -p toml -oy 'keys | .[]' "${MT}" | sort | tr '\n' ' ')"
  echo "top-level keys: [${top}]"
  [ -z "$(yq -p toml -oy 'keys | .[]' "${MT}" | grep -vxE 'module|inputs|outputs|request_params')" ]
  mod="$(yq -p toml -oy '.module | keys | .[]' "${MT}" | grep -vx name || true)"
  [ -z "${mod}" ] || { echo "unknown [module] keys: ${mod}"; false; }
  portkeys="$(yq -p toml -oy '((.inputs // []) + (.outputs // [])) | .[] | keys | .[]' "${MT}" | grep -vxE 'port|type' || true)"
  [ -z "${portkeys}" ] || { echo "unknown port keys: ${portkeys}"; false; }
  rp="$(yq -p toml -oy '(.request_params // {}) | keys | .[]' "${MT}" | grep -vx keys || true)"
  [ -z "${rp}" ] || { echo "unknown [request_params] keys: ${rp}"; false; }
}

@test "module.toml: ports and types non-empty, types are <pkg>/msg/<Type>" {
  require_module_toml
  local port type n=0
  while read -r port type; do
    n=$((n + 1))
    echo "port=[${port}] type=[${type}]"
    [[ -n "${port}" && "${port}" != null ]] || { echo "empty port"; return 1; }
    [[ "${type}" =~ ^[^/]+/msg/[^/]+$ ]] || { echo "bad type: ${type}"; return 1; }
  done < <(ports inputs; ports outputs)
  [ "${n}" -gt 0 ]
}

@test "module.toml: no port name is both an input and an output (G8)" {
  require_module_toml
  local shared
  shared="$(comm -12 <(ports inputs | awk '{print $1}' | sort -u) <(ports outputs | awk '{print $1}' | sort -u))"
  echo "shared: [${shared}]"
  [ -z "${shared}" ]
}

@test "module.toml ports match the param file: topics.<dir>.<port> = ~/<dir>/<port> and qos.<dir>.<port>, no other ports" {
  require_module_toml
  [ -f "${PARAMS}" ] || { echo "missing config/pose_compare.param.yaml"; false; }
  local side dir want got_topics got_qos port topic
  for side in inputs outputs; do
    dir="${side%s}"
    want="$(ports "${side}" | awk '{print $1}' | sort)"
    got_topics="$(yq ".\"/**\".ros__parameters.topics.${dir} // {} | keys | .[]" "${PARAMS}" | sort)"
    got_qos="$(yq ".\"/**\".ros__parameters.qos.${dir} // {} | keys | .[]" "${PARAMS}" | sort)"
    echo "${dir}: module.toml [${want}] topics [${got_topics}] qos [${got_qos}]"
    [ "${got_topics}" = "${want}" ] || return 1
    [ "${got_qos}" = "${want}" ] || return 1
    for port in ${want}; do
      topic="$(yq ".\"/**\".ros__parameters.topics.${dir}.${port}" "${PARAMS}")"
      echo "topics.${dir}.${port}=${topic}"
      [ "${topic}" = "~/${dir}/${port}" ] || return 1
    done
  done
}
