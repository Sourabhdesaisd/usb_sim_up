#!/usr/bin/env python3
"""Run the USB PHY UVM test list with reproducible seeds using Cadence Xcelium."""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
LIST = HERE / "tests.f"


def load_tests():
    tests = []
    for raw in LIST.read_text().splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        fields = line.split()
        tests.append((fields[0], fields[1], fields[2] if len(fields) > 2 else "PASS"))
    return tests


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--random-packets", type=int, default=500)
    parser.add_argument("--test", default="", help="Run one UVM test class only")
    parser.add_argument("--stop-on-fail", action="store_true")
    args = parser.parse_args()

    if not shutil_which("xrun"):
        print("ERROR: xrun is not in PATH; regression was not launched.", file=sys.stderr)
        return 127

    tests = load_tests()
    if args.test:
        tests = [item for item in tests if item[1] == args.test or item[0] == args.test]
        if not tests:
            print(f"ERROR: test '{args.test}' is not present in tests.f", file=sys.stderr)
            return 2

    results = []
    for index, (test_id, test_name, expected) in enumerate(tests):
        seed = args.seed + index
        log = HERE / f"{test_id}_{test_name}.log"
        command = [
            "xrun", "-64bit", "-uvm", "-sv", "-access", "+rwc",
            "-coverage", "all", "-timescale", "1ns/1ps",
            "-f", "filelist.f", "-top", "tb_top",
            f"+UVM_TESTNAME={test_name}", f"-svseed", str(seed),
            f"+USB_RANDOM_PKTS={args.random_packets}", "-l", str(log),
        ]
        print(f"\n[{test_id}] {test_name} seed={seed} expected={expected}")
        run = subprocess.run(command, cwd=HERE, text=True,
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        output = run.stdout or ""
        if log.exists():
            try:
                output += log.read_text(errors="replace")
            except OSError:
                pass

        has_uvm_error = "UVM_ERROR" in output or "UVM_FATAL" in output
        if expected == "EXPECTED_BLOCKED":
            # A compile/elaboration failure is not evidence that the intended
            # architectural blocker was exercised. Require the specific UVM tag.
            status = "BLOCKER_CONFIRMED" if "[USB_FEATURE_GAP]" in output else (
                "UNEXPECTED_PASS" if run.returncode == 0 and not has_uvm_error else "FAIL")
        elif expected == "EXPECTED_ASSERTION":
            # Require the actual SVA $error text, not merely a non-zero xrun exit.
            status = "ASSERTION_CONFIRMED" if "USB SIE contract violation" in output else (
                "UNEXPECTED_PASS" if run.returncode == 0 and not has_uvm_error else "FAIL")
        else:
            status = "PASS" if run.returncode == 0 and not has_uvm_error else "FAIL"
        results.append((test_id, test_name, expected, status, run.returncode))
        print(f"[{status}] {test_id} returncode={run.returncode} log={log.name}")
        if args.stop_on_fail and status in ("FAIL", "UNEXPECTED_PASS"):
            break

    summary = HERE / "regression_summary.txt"
    with summary.open("w") as stream:
        stream.write("USB PHY UVM regression summary\n")
        stream.write("ID | TEST | EXPECTED | STATUS | RETURN CODE\n")
        for row in results:
            stream.write(" | ".join(map(str, row)) + "\n")
    print(f"\nSummary: {summary}")
    failures = [r for r in results if r[3] in ("FAIL", "UNEXPECTED_PASS")]
    return 1 if failures else 0


def shutil_which(command: str) -> str | None:
    # Keep this runner dependency-free; avoid importing a third-party package.
    from shutil import which
    return which(command)


if __name__ == "__main__":
    raise SystemExit(main())
