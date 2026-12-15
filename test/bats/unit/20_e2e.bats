setup() {
  load test_helper
  actual="${BATS_TEST_TMPDIR}/actual.json"
  expected="${BATS_TEST_TMPDIR}/expected.json"
}

@test "e2e example has an enabled target, matching headers, synthetic poses and expected results" {
  python3 - "${RS_SRC}/example" <<'PY'
import json
import math
import sys
from pathlib import Path

import yaml

root = Path(sys.argv[1])
params = yaml.safe_load((root / "pose_compare.param.yaml").read_text())["/**"]["ros__parameters"]
data = json.loads((root / "input.json").read_text())
expected = json.loads((root / "expected.json").read_text())
assert params["target"]["enabled"] is True
assert params["scheduler"]["step"] == "pose_compare"
assert params["scheduler"]["node"] == "/vision/pipeline_scheduler"
target = params["target"]["position"]
assert target == {"x": 0.5, "y": 0.25, "z": 1.0}
assert data["header"]["request_id"] == "e2e-001"
assert data["header"]["frame_id"] == "cam"
for key in ("request_id", "frame_id"):
    assert expected["header"][key] == data["header"][key], key
assert expected["step_status"]["request_id"] == data["header"]["request_id"]
assert expected["step_status"]["state"] == "DONE"
assert expected["tolerance"] == 1e-9
assert len(data["poses"]) == len(expected["comparisons"]) >= 2
distances = []
for pose, result in zip(data["poses"], expected["comparisons"]):
    for key in ("prompt_name", "instance_id"):
        assert result[key] == pose[key], key
    delta = [pose["pose"]["position"][k] - target[k] for k in "xyz"]
    distance = math.hypot(*delta)
    distances.append(distance)
    for key, value in zip(("dx", "dy", "dz", "distance"), [*delta, distance]):
        assert math.isclose(result[key], value, rel_tol=0, abs_tol=expected["tolerance"]), key
assert any(not d.is_integer() for d in distances)
PY
}

compare_fixture() {
  python3 - "$actual" "$expected" "$@" <<'PY' || return 1
import copy
import json
import sys
from pathlib import Path

actual = {
    "header": {"request_id": "e2e-001", "frame_id": "cam"},
    "comparisons": [
        {"prompt_name": "cup", "instance_id": 3, "dx": 1.0, "dy": 1.0, "dz": 0.0,
         "distance": 1.4142135623730951},
        {"prompt_name": "box", "instance_id": 8, "dx": -1.0, "dy": 2.0, "dz": 2.0,
         "distance": 3.0},
    ],
    "step_status": {"request_id": "e2e-001", "state": "DONE"},
}
expected = copy.deepcopy(actual)
expected["tolerance"] = 1e-9
for change in sys.argv[3:]:
    field, value = change.split("=", 1)
    if field == "count":
        actual["comparisons"] = (actual["comparisons"] * 2)[:int(value)]
    elif field == "tolerance":
        expected[field] = float(value)
    else:
        group, key = field.split(".")
        item = expected["comparisons"][1] if group == "comparisons[1]" else expected[group]
        item[key] = type(item[key])(value)
Path(sys.argv[1]).write_text(json.dumps(actual))
Path(sys.argv[2]).write_text(json.dumps(expected))
PY
  run python3 "${RS_SRC}/script/local/e2e_compare.py" "$actual" "$expected"
  echo "exit=$status $output"
}

expect_verdict() {
  if [[ "$1" == PASS ]]; then
    [ "$status" -eq 0 ] || return 1
  else
    [ "$status" -ne 0 ] || return 1
  fi
  [[ "${lines[-1]}" == "E2E $1" ]]
}

@test "e2e compare accepts correct results and ends with E2E PASS" {
  compare_fixture
  expect_verdict PASS
}

@test "e2e compare prints actual, expected and tolerance for every field" {
  compare_fixture
  expect_verdict PASS
  local line
  while IFS= read -r line; do
    [ "$(grep -Fxc "$line" <<<"$output")" -eq 1 ] || { echo "wanted once: $line"; return 1; }
  done <<'ROWS'
header.request_id：e2e-001／e2e-001／0
header.frame_id：cam／cam／0
comparisons.length：2／2／0
comparisons[0].prompt_name：cup／cup／0
comparisons[0].instance_id：3／3／0
comparisons[0].dx：1.0／1.0／1e-09
comparisons[0].dy：1.0／1.0／1e-09
comparisons[0].dz：0.0／0.0／1e-09
comparisons[0].distance：1.4142135623730951／1.4142135623730951／1e-09
comparisons[1].prompt_name：box／box／0
comparisons[1].instance_id：8／8／0
comparisons[1].dx：-1.0／-1.0／1e-09
comparisons[1].dy：2.0／2.0／1e-09
comparisons[1].dz：2.0／2.0／1e-09
comparisons[1].distance：3.0／3.0／1e-09
step_status.state：DONE／DONE／0
step_status.request_id：e2e-001／e2e-001／0
ROWS
}

@test "e2e compare rejects a wrong expected value for each pose field" {
  local key value observed tolerance
  while read -r key value observed tolerance; do
    compare_fixture "comparisons[1].$key=$value" || return 1
    expect_verdict FAIL || return 1
    grep -Fxq "comparisons[1].$key：$observed／$value／$tolerance" <<<"$output" || return 1
  done <<'ROWS'
prompt_name bag box 0
instance_id 9 8 0
dx 0.0 -1.0 1e-09
dy 0.0 2.0 1e-09
dz 0.0 2.0 1e-09
distance 0.0 3.0 1e-09
ROWS
}

@test "e2e compare rejects mismatched output header and StepStatus fields independently" {
  local field value observed
  while read -r field value observed; do
    compare_fixture "$field=$value" || return 1
    expect_verdict FAIL || return 1
    grep -Fxq "$field：$observed／$value／0" <<<"$output" || return 1
  done <<'ROWS'
header.request_id wrong e2e-001
header.frame_id map cam
step_status.request_id wrong e2e-001
step_status.state FAILED DONE
ROWS
}

@test "e2e compare uses the absolute tolerance from expected.json" {
  compare_fixture comparisons[1].distance=3.000000002 tolerance=1e-8
  expect_verdict PASS
  compare_fixture comparisons[1].distance=3.000000002 tolerance=1e-9
  expect_verdict FAIL
}

@test "e2e compare rejects both missing and extra poses" {
  local count
  for count in 1 3; do
    compare_fixture "count=$count" || return 1
    expect_verdict FAIL || return 1
    grep -Fxq "comparisons.length：$count／2／0" <<<"$output" || return 1
  done
}
