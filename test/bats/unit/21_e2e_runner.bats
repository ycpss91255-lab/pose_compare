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
mode = os.environ["FAKE_MODE"]
if mode in ("hang", "interrupt", "hup"):
    if os.fork() == 0:
        Path("child").write_text(str(os.getpid()))
        if os.fork() == 0:
            Path("grandchild").write_text(str(os.getpid()))
        time.sleep(60)
        sys.exit(0)
Path("started").write_text(str(os.getpid()))
if mode == "read":
    os.read(0, 1)
    Path("read-finished").touch()
elif mode == "tostop":
    while not Path("terminal-ready").exists():
        time.sleep(0.01)
    Path("writing-output").touch()
    print("fake docker output", flush=True)
elif mode in ("hang", "interrupt", "hup"):
    time.sleep(60)
sys.exit(17)
PY
  chmod +x script/build.sh bin/docker
}

check_runner() {
  FAKE_MODE="$1" PATH="$PWD/bin:$PATH" timeout --kill-after=2 12 python3 - <<'PY'
import errno
import os
import pty
import signal
import termios
import time
from pathlib import Path

mode = os.environ["FAKE_MODE"]
if mode == "hang":
    os.environ["E2E_TIMEOUT_SECONDS"] = "2"
if mode == "tostop":
    os.environ["E2E_TIMEOUT_SECONDS"] = "3"
started = Path("started")
output = Path("output")
tree = {"docker": started, "child": Path("child"), "grandchild": Path("grandchild")}
signals = {"interrupt": signal.SIGINT, "hup": signal.SIGHUP}

def terminal_output(fd):
    os.set_blocking(fd, False)
    data = bytearray()
    while True:
        try:
            chunk = os.read(fd, 4096)
        except OSError as exc:
            if exc.errno in (errno.EAGAIN, errno.EIO):
                break
            raise
        if not chunk:
            break
        data.extend(chunk)
    return data.decode().splitlines()

def check_tree_gone():
    pids = {name: int(path.read_text()) for name, path in tree.items()}
    end = time.monotonic() + 0.5
    while True:
        remaining = [name for name, member in pids.items() if Path(f"/proc/{member}").exists()]
        if not remaining or time.monotonic() >= end:
            return remaining
        time.sleep(0.02)

pid, master = pty.fork()
if pid == 0:
    for sig in (signal.SIGINT, signal.SIGHUP, signal.SIGTTIN, signal.SIGTTOU):
        signal.signal(sig, signal.SIG_DFL)
    if mode != "tostop":
        with output.open("w") as stream:
            os.dup2(stream.fileno(), 1)
            os.dup2(stream.fileno(), 2)
    os.execl("./script/local/e2e.sh", "e2e.sh")

limit = int(os.environ["E2E_TIMEOUT_SECONDS"]) if mode == "tostop" else 5
deadline = time.monotonic() + limit
sent = False
stopped = []
rc = None
try:
    while True:
        child, status = os.waitpid(pid, os.WNOHANG)
        if child:
            rc = os.waitstatus_to_exitcode(status)
            break
        if time.monotonic() >= deadline:
            break
        if not sent and started.exists() and started.stat().st_size:
            if mode in signals:
                if not all(path.exists() and path.stat().st_size for path in tree.values()):
                    time.sleep(0.02)
                    continue
                os.killpg(pid, signals[mode])
                deadline = time.monotonic() + limit
                print(f"sent {signals[mode].name} to foreground group")
            elif mode == "read":
                os.write(master, b"\x04")
            elif mode == "tostop":
                attrs = termios.tcgetattr(master)
                attrs[3] |= termios.TOSTOP
                termios.tcsetattr(master, termios.TCSANOW, attrs)
                Path("terminal-ready").touch()
            sent = True
        if mode == "tostop" and sent and not stopped:
            for stat in Path("/proc").glob("[0-9]*/stat"):
                try:
                    if os.getsid(int(stat.parent.name)) != pid:
                        continue
                    fields = stat.read_text().split()
                except (FileNotFoundError, ProcessLookupError):
                    continue
                if fields[2] == "T":
                    stopped.append(fields[1])
        time.sleep(max(0, min(0.05, deadline - time.monotonic())))
    lines = terminal_output(master) if mode == "tostop" else output.read_text().splitlines()
    print(f"{mode}: rc={rc}, output={lines!r}")
    if mode == "tostop":
        assert Path("writing-output").exists(), "docker never reached output under TOSTOP"
        print("stopped under TOSTOP:", stopped)
    if rc is None:
        if started.exists():
            stat = Path("/proc") / started.read_text() / "stat"
            if stat.exists():
                print("docker process state:", stat.read_text().split()[2])
        raise SystemExit(f"{mode}: e2e.sh did not exit within {limit}s")
    if mode in ("read", "exit", "hang", "interrupt", "hup", "tostop"):
        assert started.exists(), "docker compose run was never called"
    if mode == "invalid":
        assert not started.exists(), "invalid timeout reached docker compose run"
    if mode == "read":
        assert Path("read-finished").exists(), "docker stdin read never completed"
    if mode in signals:
        assert sent, f"e2e.sh exited before {signals[mode].name}"
    if mode in ("hang", "interrupt", "hup"):
        remaining = check_tree_gone()
        print("remaining before test cleanup:", remaining)
        assert not remaining, "docker process tree survived e2e.sh"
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

@test "e2e R1 docker output under stty tostop ends with E2E FAIL within E2E_TIMEOUT_SECONDS" {
  check_runner tostop
}

@test "e2e R2 SIGHUP stops the docker process tree and ends with E2E FAIL within five seconds" {
  check_runner hup
}

@test "e2e R4 E2E_TIMEOUT_SECONDS=0 fails before compose run" {
  E2E_TIMEOUT_SECONDS=0 check_runner invalid
}

@test "e2e R4 E2E_TIMEOUT_SECONDS=-1 fails before compose run" {
  E2E_TIMEOUT_SECONDS=-1 check_runner invalid
}

@test "e2e R4 E2E_TIMEOUT_SECONDS=abc fails before compose run" {
  E2E_TIMEOUT_SECONDS=abc check_runner invalid
}
