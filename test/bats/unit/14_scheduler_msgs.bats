setup() {
  load test_helper
}

@test "ros2 pkg prefix pipeline_scheduler_msgs succeeds" {
  run timeout --kill-after=5 60 ros2 pkg prefix pipeline_scheduler_msgs
  echo "exit=${status} ${output}"
  [ "${status}" -eq 0 ]
}

@test "StepCommand, StepStatus, Wiring, WiringEntry and srv Run are installed" {
  local t
  for t in msg/StepCommand msg/StepStatus msg/Wiring msg/WiringEntry srv/Run; do
    run timeout --kill-after=5 60 ros2 interface show "pipeline_scheduler_msgs/${t}"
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
  prefix="$(timeout --kill-after=5 60 ros2 pkg prefix pipeline_scheduler_msgs 2>/dev/null)" || { echo "pipeline_scheduler_msgs not found"; false; }
  run find "${prefix}/share/pipeline_scheduler_msgs/rust" -name Cargo.toml
  echo "${output}"
  [ "${status}" -eq 0 ]
  [ -n "${output}" ]
}
