#!/usr/bin/env bats

setup() {
  load test_helper
}

gate_workflows() {
  local f
  while IFS= read -r f; do
    if yq -e '.jobs | to_entries | map(select((.value.name // .key) == "gate")) | length > 0' \
      "${f}" >/dev/null 2>&1; then
      echo "${f}"
    fi
  done < <(rs_workflow_files)
}

@test "workflow files exist and parse as YAML" {
  run rs_workflow_files
  echo "${output}"
  [ -n "${output}" ]
  local f
  for f in ${output}; do
    yq -e '.jobs' "${f}" >/dev/null
  done
}

@test "a workflow defines a job whose check name is 'gate'" {
  run gate_workflows
  echo "workflows with a gate job: ${output:-<none>}"
  [ -n "${output}" ]
}

@test "the gate job reports a check named exactly 'gate' (no reusable call, no matrix)" {
  run gate_workflows
  echo "workflows with a gate job: ${output:-<none>}"
  [ -n "${output}" ]
  local f
  for f in ${output}; do
    yq -e '.jobs | to_entries | map(select((.value.name // .key) == "gate")) | .[0].value
           | (has("uses") | not) and (has("strategy") | not)' "${f}"
  done
}

@test "the workflow with the gate job listens to merge_group" {
  run gate_workflows
  echo "workflows with a gate job: ${output:-<none>}"
  [ -n "${output}" ]
  local f
  for f in ${output}; do
    yq -e '.on | (
             (tag == "!!str" and . == "merge_group") or
             (tag == "!!seq" and any_c(. == "merge_group")) or
             (tag == "!!map" and has("merge_group"))
           )' "${f}"
  done
}

@test "the gate job runs on pull_request too" {
  run gate_workflows
  [ -n "${output}" ]
  local f
  for f in ${output}; do
    yq -e '.on | (
             (tag == "!!str" and . == "pull_request") or
             (tag == "!!seq" and any_c(. == "pull_request")) or
             (tag == "!!map" and has("pull_request"))
           )' "${f}"
  done
}

gate_job='.jobs | to_entries | map(select((.value.name // .key) == "gate")) | .[0].value'
fmt_steps='.steps | map(select((.run // "") | split("\n") | any_c(. == "just lint fmt")))'

@test "the gate job runs the fmt check via 'just lint fmt'" {
  run gate_workflows
  [ -n "${output}" ]
  local f
  for f in ${output}; do
    yq -e "${gate_job} | ${fmt_steps} | length == 1" "${f}"
  done
}

@test "a failing fmt step fails the gate (no continue-on-error, no if bypass)" {
  run gate_workflows
  [ -n "${output}" ]
  local f
  for f in ${output}; do
    yq -e "${gate_job} | has(\"continue-on-error\") | not" "${f}"
    yq -e "${gate_job} | ${fmt_steps} | length > 0" "${f}"
    yq -e "${gate_job} | ${fmt_steps} | all_c((has(\"if\") | not) and ((.[\"continue-on-error\"] // false) == false))" "${f}"
  done
}

@test "the fmt step runs after just is installed" {
  run gate_workflows
  [ -n "${output}" ]
  local f fmt_idx install_idx
  for f in ${output}; do
    fmt_idx="$(yq "${gate_job} | .steps | to_entries | map(select((.value.run // \"\") | split(\"\n\") | any_c(. == \"just lint fmt\"))) | .[0].key" "${f}")"
    install_idx="$(yq "${gate_job} | .steps | to_entries | map(select((.value.run // \"\") | contains(\"install-just.sh\"))) | .[0].key" "${f}")"
    echo "fmt step index: ${fmt_idx}, install-just step index: ${install_idx}"
    [[ "${fmt_idx}" =~ ^[0-9]+$ ]]
    [[ "${install_idx}" =~ ^[0-9]+$ ]]
    [ "${fmt_idx}" -gt "${install_idx}" ]
  done
}

clippy_steps='.steps | map(select((.run // "") | split("\n") | any_c(. == "just lint clippy")))'

@test "the gate job runs the clippy check via 'just lint clippy'" {
  run gate_workflows
  [ -n "${output}" ]
  local f
  for f in ${output}; do
    yq -e "${gate_job} | ${clippy_steps} | length == 1" "${f}"
  done
}

@test "a failing clippy step fails the gate (no continue-on-error, no if bypass)" {
  run gate_workflows
  [ -n "${output}" ]
  local f
  for f in ${output}; do
    yq -e "${gate_job} | has(\"continue-on-error\") | not" "${f}"
    yq -e "${gate_job} | ${clippy_steps} | length > 0" "${f}"
    yq -e "${gate_job} | ${clippy_steps} | all_c((has(\"if\") | not) and ((.[\"continue-on-error\"] // false) == false))" "${f}"
  done
}

@test "the clippy step runs after the fmt step" {
  run gate_workflows
  [ -n "${output}" ]
  local f fmt_idx clippy_idx
  for f in ${output}; do
    fmt_idx="$(yq "${gate_job} | .steps | to_entries | map(select((.value.run // \"\") | split(\"\n\") | any_c(. == \"just lint fmt\"))) | .[0].key" "${f}")"
    clippy_idx="$(yq "${gate_job} | .steps | to_entries | map(select((.value.run // \"\") | split(\"\n\") | any_c(. == \"just lint clippy\"))) | .[0].key" "${f}")"
    echo "fmt step index: ${fmt_idx}, clippy step index: ${clippy_idx}"
    [[ "${fmt_idx}" =~ ^[0-9]+$ ]]
    [[ "${clippy_idx}" =~ ^[0-9]+$ ]]
    [ "${clippy_idx}" -gt "${fmt_idx}" ]
  done
}
