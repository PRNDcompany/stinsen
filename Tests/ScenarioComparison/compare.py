#!/usr/bin/env python3
"""Compare SCENARIO_EVENT lines emitted by the same tests on two Stinsen cores."""

import argparse
import csv
import json
from pathlib import Path

PREFIX = "SCENARIO_EVENT "
FIELDS = ("screens", "on_dismiss", "completion", "failures")


def events(path: Path) -> dict[str, dict]:
    found: dict[str, dict] = {}
    for line_number, line in enumerate(path.read_text().splitlines(), 1):
        if PREFIX not in line:
            continue
        event = json.loads(line.split(PREFIX, 1)[1])
        case_id = event.get("case_id")
        if not isinstance(case_id, str) or not case_id:
            raise ValueError(f"{path}:{line_number}: missing case_id")
        if case_id in found:
            raise ValueError(f"{path}:{line_number}: duplicate {case_id}")
        if (not isinstance(event.get("screens"), list)
                or not isinstance(event.get("on_dismiss"), int)
                or not isinstance(event.get("completion"), int)
                or not isinstance(event.get("failures"), list)):
            raise ValueError(f"{path}:{line_number}: invalid event fields for {case_id}")
        found[case_id] = event
    if not found:
        raise ValueError(f"{path}: no SCENARIO_EVENT lines")
    return found


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--legacy", type=Path, required=True)
    parser.add_argument("--new", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    legacy = events(args.legacy)
    new = events(args.new)
    if legacy.keys() != new.keys():
        raise ValueError(f"case sets differ: legacy-only={sorted(legacy.keys() - new.keys())}, "
                         f"new-only={sorted(new.keys() - legacy.keys())}")
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("w", newline="") as output:
        writer = csv.writer(output)
        writer.writerow(("case_id", "field", "legacy_2_1_1", "new_core", "same"))
        differences = 0
        for case_id in sorted(legacy):
            for field in FIELDS:
                left = json.dumps(legacy[case_id][field], ensure_ascii=False, separators=(",", ":"))
                right = json.dumps(new[case_id][field], ensure_ascii=False, separators=(",", ":"))
                same = left == right
                differences += not same
                writer.writerow((case_id, field, left, right, str(same).lower()))
    print(f"cases={len(legacy)} fields={len(legacy) * len(FIELDS)} differences={differences} output={args.output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
