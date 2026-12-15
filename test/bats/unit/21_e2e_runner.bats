setup() {
  load test_helper
  cd "$BATS_TEST_TMPDIR"
  mkdir -p script/local bin
  cp "$RS_SRC"/script/local/{e2e.sh,_compose.sh} script/local/
  printf '%s\n' '#!/bin/sh' 'exit 0' >script/build.sh
  cat >bin/docker <<'PY'
#!/usr/bin/env python3
import os
import sys
import time
from pathlib import Path

if sys.argv[1] != "compose" or "run" not in sys.argv:
    sys.exit(1)
Path("started").write_text(str(os.getpid()))
mode = os.environ["FAKE_MODE"]
if mode == "read":
    os.read(0, 1)
    Path("read-finished").touch()
elif mode in ("hang", "interrupt"):
    time.sleep(60)
sys.exit(17)
PY
  chmod +x script/build.sh bin/docker
}

check_runner() {
  FAKE_MODE="$1" PATH="$PWD/bin:$PATH" timeout --kill-after=2 12 python3 - <<'PY'
import os
import pty
import signal
import time
from pathlib import Path

mode = os.environ["FAKE_MODE"]
if mode == "hang":
    os.environ["E2E_TIMEOUT_SECONDS"] = "2"
started = Path("started")
output = Path("output")
pid, master = pty.fork()
if pid == 0:
    for sig in (signal.SIGINT, signal.SIGTTIN):
        signal.signal(sig, signal.SIG_DFL)
    with output.open("w") as stream:
        os.dup2(stream.fileno(), 1)
        os.dup2(stream.fileno(), 2)
    os.execl("./script/local/e2e.sh", "e2e.sh")

deadline = time.monotonic() + 5
sent = False
rc = None
try:
    while time.monotonic() < deadline:
        child, status = os.waitpid(pid, os.WNOHANG)
        if child:
            rc = os.waitstatus_to_exitcode(status)
            break
        if not sent and started.exists() and started.stat().st_size:
            if mode == "interrupt":
                os.killpg(pid, signal.SIGINT)
                deadline = time.monotonic() + 5
                print("sent SIGINT to foreground group")
            elif mode == "read":
                os.write(master, b"\x04")
            sent = True
        time.sleep(0.05)
    lines = output.read_text().splitlines()
    print(f"{mode}: rc={rc}, output={lines!r}")
    if rc is None:
        if started.exists():
            stat = Path("/proc") / started.read_text() / "stat"
            if stat.exists():
                print("docker process state:", stat.read_text().split()[2])
        raise SystemExit(f"{mode}: e2e.sh did not exit within 5s")
    if mode in ("read", "exit", "hang", "interrupt"):
        assert started.exists(), "docker compose run was never called"
    if mode == "read":
        assert Path("read-finished").exists(), "docker stdin read never completed"
    if mode == "interrupt":
        assert sent, "e2e.sh exited before SIGINT"
    if mode == "mktemp":
        assert Path("mktemp-failed").exists(), "mktemp was never called"
    assert rc != 0, "expected nonzero exit"
    assert lines and lines[-1] == "E2E FAIL", "missing final E2E FAIL"
finally:
    for entry in Path("/proc").glob("[0-9]*"):
        try:
            member = int(entry.name)
            if os.getsid(member) == pid:
                os.kill(member, signal.SIGKILL)
        except ProcessLookupError:
            pass
    os.close(master)
    if rc is None:
        os.waitpid(pid, 0)
PY
}

@test "e2e B1 docker can read stdin under a controlling pty without stopping the runner" {
  check_runner read
}

@test "e2e N4 docker nonzero exit produces a prompt E2E FAIL" {
  check_runner exit
}

@test "e2e N4 a hanging docker is bounded by E2E_TIMEOUT_SECONDS and ends with E2E FAIL" {
  check_runner hang
}

@test "e2e N1 SIGINT during compose run ends with E2E FAIL within five seconds" {
  check_runner interrupt
}

@test "e2e N5 unusable target directory ends with E2E FAIL" {
  touch target
  check_runner target
}

@test "e2e N5 mktemp failure ends with E2E FAIL" {
  printf '%s\n' '#!/bin/sh' 'touch mktemp-failed' 'exit 1' >bin/mktemp
  chmod +x bin/mktemp
  check_runner mktemp
}
