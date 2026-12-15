import json
import math
import sys
from pathlib import Path


def compare(actual, expected):
    tolerance = expected["tolerance"]
    if not math.isfinite(tolerance) or tolerance < 0:
        raise ValueError(f"無效容差 {tolerance}")
    mismatches = []

    def check(field, value, target, limit=0):
        print(f"{field}：{value}／{target}／{limit}")
        matches = math.isclose(value, target, rel_tol=0, abs_tol=limit) if limit else value == target
        if not matches:
            mismatches.append(field)

    for key in ("request_id", "frame_id"):
        check(f"header.{key}", actual["header"][key], expected["header"][key])
    results = actual["comparisons"]
    targets = expected["comparisons"]
    check("comparisons.length", len(results), len(targets))
    for i, (result, target) in enumerate(zip(results, targets)):
        for key in ("prompt_name", "instance_id", "dx", "dy", "dz", "distance"):
            limit = 0 if key in ("prompt_name", "instance_id") else tolerance
            check(f"comparisons[{i}].{key}", result[key], target[key], limit)
    for key in ("state", "request_id"):
        check(f"step_status.{key}", actual["step_status"][key], expected["step_status"][key])
    if mismatches:
        raise ValueError("比對不符 " + ", ".join(mismatches))


if __name__ == "__main__":
    try:
        compare(*(json.loads(Path(path).read_text()) for path in sys.argv[1:]))
    except (OSError, ValueError, KeyError, TypeError, OverflowError) as error:
        print(error)
        print("E2E FAIL")
        sys.exit(1)
    print("E2E PASS")
