#!/usr/bin/env python3
"""Diff two replay outputs (source app vs ported app).

Usage: python3 -I compare.py <source.json> <port.json> [--mask REGEX=REPLACEMENT ...]

Each file is a JSON list of {"req", "status", "body", optional "content_type"} as written by
the replay scripts (replay.php, replay_test.go, replay_test.rs). Works for any pair: PHP vs Go,
PHP vs Rust, Go vs Rust.

Byte-level comparison is the default, because API clients see bytes. Each difference is labelled:
  STATUS      status codes differ
  TYPE        Content-Type differs (only checked when both files record it)
  BYTES-ONLY  same decoded JSON, different bytes (escaping, key order, whitespace)
  BODY        different content
Masks normalise volatile values on both sides before comparing (issued tokens, "now"
timestamps), e.g.  --mask '"token":"[^"]+"="token":"<token>"'
Check what you masked separately (token cross-validation, a format regex), or it isn't checked.
Exit code 1 when anything differs.
"""
import json
import re
import sys

args = sys.argv[1:]
if len(args) < 2:
    sys.exit(__doc__)
left_path, right_path = args[0], args[1]
masks = []
i = 2
while i < len(args):
    if args[i] == "--mask" and i + 1 < len(args):
        pattern, _, replacement = args[i + 1].partition("=")
        masks.append((re.compile(pattern), replacement))
        i += 2
    else:
        sys.exit(f"unknown argument: {args[i]}")

left = json.load(open(left_path))
right = json.load(open(right_path))
if len(left) != len(right):
    print(f"request count differs: source {len(left)} port {len(right)}")


def norm(body):
    for pattern, replacement in masks:
        body = pattern.sub(replacement, body)
    return body


diffs = 0
for index, (a, b) in enumerate(zip(left, right)):
    ab, bb = norm(a["body"]), norm(b["body"])
    ta, tb = a.get("content_type"), b.get("content_type")
    type_differs = ta is not None and tb is not None and ta != tb
    if a["status"] == b["status"] and ab == bb and not type_differs:
        continue
    diffs += 1
    try:
        same_json = json.loads(ab) == json.loads(bb)
    except ValueError:
        same_json = False
    if a["status"] != b["status"]:
        kind = "STATUS"
    elif ab != bb:
        kind = "BYTES-ONLY" if same_json else "BODY"
    else:
        kind = "TYPE"
    print(f"#{index} {kind} {a['req']}: source {a['status']} port {b['status']}")
    if type_differs:
        print(f"   content-type: source {ta!r} port {tb!r}")
    print("   source:", ab[:600])
    print("   port  :", bb[:600])

print(f"{len(left)} requests, {diffs} differ")
sys.exit(1 if diffs else 0)
