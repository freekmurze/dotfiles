#!/usr/bin/env python3
"""Route lists from `route:list --json` in Laravel PHP, Laravel for Go or Laravel for Rust.

  python3 -I routes.py table <routes.json|->      Markdown table
  python3 -I routes.py diff <source.json> <port.json> [--ignore REGEX ...]
      --ignore drops URIs matching REGEX on both sides (package or framework routes
      such as '^/(_ignition|sanctum|up$|_workflow)').
      Compares (methods, uri) pairs, then each pair's middleware by short name
      (last path segment, case and underscores ignored, so `go.laravel.com/middleware.StartSession`
      and `laravel::session::start_session` both compare as `startsession`). Middleware names
      differ between frameworks; read the diff, don't expect zero.
      Exit 1 when routes are missing on either side.

Go and Rust emit [{"methods": [...], "uri", "name", "handler", "middleware": [...]}].
PHP emits [{"method": "GET|HEAD", "uri" (no leading slash), "name", "action", "middleware"}],
often after deprecation noise on stdout; anything before the first `[` is skipped.
URIs are compared with a leading slash. PHP middleware like `Authenticate:api` compares as `Authenticate`.
Go lists `/up`; Rust doesn't. Rust always lists `/_workflow/resume`. PHP lists package routes.
"""
import json
import re
import sys


def load(path):
    raw = sys.stdin.read() if path == "-" else open(path).read()
    data = json.loads(raw[raw.index("["):] if "[" in raw else raw)
    return data if isinstance(data, list) else data.get("routes", [])


def methods(r):
    m = r.get("methods") or r.get("method") or []
    m = m if isinstance(m, list) else str(m).split("|")
    if not m:
        return "ANY"  # Go lists catch-all routes with an empty method list
    return "|".join(x for x in m if x != "HEAD") or "HEAD"


def short(name):
    name = re.sub(r"\[.*\]$", "", str(name))
    if "\\" in name:  # PHP class name, maybe with ":params"
        name = name.split(":", 1)[0]
    return re.split(r"[./:\\]+", name)[-1]


def uri(r):
    # Go writes catch-alls as {name...}, Rust and PHP as {name}.
    return "/" + re.sub(r"\{(\w+)\.\.\.\}", r"{\1}", str(r.get("uri", "")).lstrip("/"))


def key(r):
    return (methods(r), uri(r))


if len(sys.argv) < 3 or sys.argv[1] not in ("table", "diff"):
    sys.exit(__doc__)

if sys.argv[1] == "table":
    rows = load(sys.argv[2])
    print("| Method | URI | Name | Handler | Middleware |\n|---|---|---|---|---|")
    for r in rows:
        mw = ", ".join(short(m) for m in r.get("middleware") or [])
        print(f"| {methods(r)} | {uri(r)} | {r.get('name') or ''} | {r.get('handler') or r.get('action') or ''} | {mw} |")
    print(f"\nTotal: {len(rows)}")
    sys.exit(0)

ignore = [re.compile(sys.argv[i + 1]) for i in range(4, len(sys.argv) - 1) if sys.argv[i] == "--ignore"]


def keep(r):
    return not any(p.search(uri(r)) for p in ignore)


src = {key(r): r for r in load(sys.argv[2]) if keep(r)}
dst = {key(r): r for r in load(sys.argv[3]) if keep(r)}
missing = sorted(set(src) - set(dst))
extra = sorted(set(dst) - set(src))
for k in missing:
    print(f"MISSING in port: {k[0]} {k[1]}")
for k in extra:
    print(f"EXTRA in port:   {k[0]} {k[1]}")
for k in sorted(set(src) & set(dst)):
    a = sorted(short(m) for m in src[k].get("middleware") or [])
    b = sorted(short(m) for m in dst[k].get("middleware") or [])
    # ResolveUser (Go/PHP) and resolve_user (Rust) are the same name.
    if sorted(x.replace("_", "").lower() for x in a) != sorted(x.replace("_", "").lower() for x in b):
        print(f"MIDDLEWARE {k[0]} {k[1]}: source {a} port {b}")
    if (src[k].get("name") or "") != (dst[k].get("name") or ""):
        print(f"NAME {k[0]} {k[1]}: source {src[k].get('name') or '-'} port {dst[k].get('name') or '-'}")
print(f"{len(src)} source routes, {len(dst)} port routes, {len(missing)} missing, {len(extra)} extra")
sys.exit(1 if missing or extra else 0)
