#!/usr/bin/env python3
"""Mutation check: prove the ported tests can fail.

Usage: python3 -I mutate.py <mutants.json> -- <test command...>
  e.g. python3 -I mutate.py mutants.json -- go test ./tests/... -count=1
       python3 -I mutate.py mutants.json -- cargo test --quiet

mutants.json: [{"file": "handlers/posts/posts.go", "old": "exact text", "new": "replacement",
                "label": "policy allows all"}, ...]
Each mutant replaces the first occurrence of `old`, runs the command from the current
directory, then restores the file (always, even on Ctrl-C).

Verdicts:
  KILLED <tests>  the command failed with test failures; lists the failing tests
  SURVIVED        the command passed: no test covers this behaviour (or the mutant is
                  equivalent; say which in the report)
  NO-BUILD        the mutant didn't compile. It is NOT a survivor: rewrite it so it compiles.
Exit 1 when any mutant survived or didn't build.
"""
import json
import re
import subprocess
import sys

if "--" not in sys.argv or sys.argv.index("--") != 2:
    sys.exit(__doc__)
mutants = json.load(open(sys.argv[1]))
command = sys.argv[3:]

# Go: "--- FAIL: TestX", "[build failed]", "[setup failed]".
# Rust: "test tests::x ... FAILED", "error[E0", "could not compile".
FAIL_RE = re.compile(r"--- FAIL: (\S+)|^test (\S+) \.\.\. FAILED", re.M)
BUILD_RE = re.compile(r"\[build failed\]|\[setup failed\]|could not compile|^error\[E\d+\]", re.M)

bad = 0
for m in mutants:
    path, old, new = m["file"], m["old"], m["new"]
    label = m.get("label", f"{path}: {old[:30]}")
    original = open(path).read()
    if old not in original:
        print(f"{label:32s} -> SKIPPED (text not found in {path})")
        bad += 1
        continue
    try:
        open(path, "w").write(original.replace(old, new, 1))
        run = subprocess.run(command, capture_output=True, text=True)
        output = run.stdout + run.stderr
        failed = sorted({a or b for a, b in FAIL_RE.findall(output)})
        if failed:
            print(f"{label:32s} -> KILLED {', '.join(failed)}")
        elif BUILD_RE.search(output):
            print(f"{label:32s} -> NO-BUILD (rewrite the mutant)")
            bad += 1
        elif run.returncode != 0:
            print(f"{label:32s} -> KILLED (exit {run.returncode}, no test names parsed)")
        else:
            print(f"{label:32s} -> SURVIVED")
            bad += 1
    finally:
        open(path, "w").write(original)

sys.exit(1 if bad else 0)
