#!/usr/bin/env bats
# pose_compare#2, scheduler integration: the image has
# pipeline_scheduler_msgs of pipeline_scheduler v0.1.1 (doc/contract.md 1),
# built like vision_interfaces v0.1.0 (the pin itself: test/bats/repo/
# scheduler_step.bats). Its package.xml says 0.1.0 at the tag v0.1.1 (the
# messages did not change between the tags), so here: the package is
# installed with the contract's messages, fields and constants, for the
# ros2 CLI, Python and Rust (rosidl_generator_rs, read by ros-env).

setup() {
  load test_helper
}

@test "ros2 pkg prefix pipeline_scheduler_msgs succeeds" {
  run ros2 pkg prefix pipeline_scheduler_msgs
  echo "exit=${status} ${output}"
  [ "${status}" -eq 0 ]
}

@test "StepCommand, StepStatus, Wiring, WiringEntry and srv Run are installed" {
  local t
  for t in msg/StepCommand msg/StepStatus msg/Wiring msg/WiringEntry srv/Run; do
    run ros2 interface show "pipeline_scheduler_msgs/${t}"
    [ "${status}" -eq 0 ] || { echo "missing pipeline_scheduler_msgs/${t}: ${output}"; return 1; }
  done
}

@test "StepCommand, StepStatus and WiringEntry have the contract's fields and constants" {
  run python3 -c '
from pipeline_scheduler_msgs.msg import StepCommand, StepStatus, WiringEntry, Wiring
c, s, e, w = StepCommand(), StepStatus(), WiringEntry(), Wiring()
for f in ("request_id", "step", "mode", "params", "timeout_ms"):
    assert hasattr(c, f), "StepCommand." + f
for f in ("request_id", "step", "state", "detail", "duration_ms", "stamp"):
    assert hasattr(s, f), "StepStatus." + f
for f in ("step", "port", "topic"):
    assert hasattr(e, f), "WiringEntry." + f
assert hasattr(w, "entries"), "Wiring.entries"
assert (StepCommand.ONCE, StepCommand.CONTINUOUS, StepCommand.STOP) == (1, 2, 3)
assert (StepStatus.STARTED, StepStatus.DONE, StepStatus.FAILED,
        StepStatus.TIMEOUT, StepStatus.SKIPPED) == (1, 2, 3, 4, 5)
'
  echo "${output}"
  [ "${status}" -eq 0 ]
}

@test "Rust bindings were generated for pipeline_scheduler_msgs (share/pipeline_scheduler_msgs/rust)" {
  local prefix
  prefix="$(ros2 pkg prefix pipeline_scheduler_msgs 2>/dev/null)" || { echo "pipeline_scheduler_msgs not found"; false; }
  run find "${prefix}/share/pipeline_scheduler_msgs/rust" -name Cargo.toml
  echo "${output}"
  [ "${status}" -eq 0 ]
  [ -n "${output}" ]
}
