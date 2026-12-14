PS_TAG=v0.2.0-rc2
PS_COMMIT=4158847167b48b495e1df2d3b0a1f8440e9233cd

setup() {
  load test_helper
  ROOT_TOML="${RS_SRC}/Cargo.toml"
  ROS_TOML="${RS_SRC}/ros/Cargo.toml"
  LOCK="${RS_SRC}/Cargo.lock"
}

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

@test "pipeline_scheduler_step is pinned to tag v0.2.0-rc2 (no branch, rev, path or version)" {
  local spec
  spec="$(dep_spec)"
  echo "spec: ${spec}"
  [ "$(yq -p json -r '.tag // ""' <<<"${spec}")" = "${PS_TAG}" ]
  [ "$(yq -p json -r '[.branch, .rev, .path, .version] | map(select(. != null)) | length' <<<"${spec}")" = 0 ]
}

@test "Cargo.lock has pipeline_scheduler_step from the tag v0.2.0-rc2 (commit of the tag)" {
  run yq -p toml -oy '.package[] | select(.name == "pipeline_scheduler_step") | .source' "${LOCK}"
  echo "source=[${output}]"
  [[ "${output}" =~ ^git\+https://github\.com/ycpss91255-lab/pipeline_scheduler(\.git)?\?tag=v0\.2\.0-rc2#${PS_COMMIT}$ ]]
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

@test "Dockerfile builds pipeline_scheduler_msgs from tag v0.2.0-rc2 and checks the tag's commit" {
  local df="${RS_SRC}/Dockerfile"
  grep -nE 'github\.com/ycpss91255-lab/pipeline_scheduler(\.git)?' "${df}" ||
    { echo "Dockerfile does not fetch ycpss91255-lab/pipeline_scheduler"; false; }
  grep -nE -- '--branch v0\.2\.0-rc2( |$)' "${df}" || { echo "no --branch v0.2.0-rc2"; false; }
  grep -nF "${PS_COMMIT}" "${df}" || { echo "commit of v0.2.0-rc2 not checked"; false; }
  grep -nF pipeline_scheduler_msgs "${df}" || { echo "pipeline_scheduler_msgs not built"; false; }
}

@test "Cargo.toml, Cargo.lock and Dockerfile pin pipeline_scheduler to the same tag and commit" {
  local df="${RS_SRC}/Dockerfile" toml_tag lock_src lock_tag lock_commit run_block df_tag df_commit
  toml_tag="$(yq -p json -r '.tag // ""' <<<"$(dep_spec)")"
  lock_src="$(yq -p toml -oy '.package[] | select(.name == "pipeline_scheduler_step") | .source' "${LOCK}")"
  lock_tag="$(sed -nE 's/.*[?]tag=([^#]+)#.*/\1/p' <<<"${lock_src}")"
  lock_commit="${lock_src##*#}"
  run_block="$(awk '/^RUN / { blk = "" } { blk = blk $0 "\n" } /pipeline_scheduler\.git/ { hit = 1 } hit && !/\\$/ { printf "%s", blk; exit }' "${df}")"
  df_tag="$(grep -oE -- '--branch [^ ]+' <<<"${run_block}" | head -n1 | cut -d' ' -f2)"
  df_commit="$(grep -oE '= [0-9a-f]{40}' <<<"${run_block}" | head -n1 | cut -d' ' -f2)"
  echo "Cargo.toml tag=[${toml_tag}] Cargo.lock tag=[${lock_tag}] commit=[${lock_commit}] Dockerfile tag=[${df_tag}] commit=[${df_commit}]"
  [ "${toml_tag}" = "${PS_TAG}" ]
  [ "${lock_tag}" = "${PS_TAG}" ]
  [ "${df_tag}" = "${PS_TAG}" ]
  [ "${lock_commit}" = "${PS_COMMIT}" ]
  [ "${df_commit}" = "${PS_COMMIT}" ]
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
