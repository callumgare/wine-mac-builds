#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""The components flavours bundle, and our patches to them (components/README.md).

    components.py check                       check every component patch's
                                              header and the layout, and that
                                              every flavour's BUNDLE_ lists name
                                              pinned versions
    components.py patches <name> <version>    the patch copies for that version,
                                              in order, repo-relative
    components.py json <name> <version>       those patches' headers, as JSON

Standard library only.
"""

import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
C = ROOT / "components"

REQUIRED = ["SPDX-License-Identifier", "Summary", "Origin", "Upstream", "Needed until", "Why"]
KEY_RE = re.compile(r"^([A-Z][A-Za-z -]*): ?(.*)$")
SUB_RE = re.compile(r"^  ([A-Z][A-Za-z ]*): ?(.*)$")
DIR_RE = re.compile(r"^(\d{4})-([a-z0-9]+(?:-[a-z0-9]+)*)$")
COPY_RE = re.compile(r"^(?P<slug>[a-z0-9-]+)@(?P<versions>[^/@]+)\.patch$")


def parse(path):
    """(fields, origins, errors) of one patch's header."""
    fields, origins, errors = {}, [], []
    key = origin = None
    lines = path.read_text(encoding="utf-8").split("\n")
    end = None
    for i, line in enumerate(lines, 1):
        if line == "":
            end = i
            break
        if origin is not None and line.startswith("  "):
            m = SUB_RE.match(line)
            if m:
                key = m.group(1)
                origin["keys"][key] = m.group(2)
            elif line.startswith("    ") and key:
                origin["keys"][key] += "\n" + line[4:]
            else:
                errors.append((i, "Origin sub-keys are indented two spaces, their continuations four"))
            continue
        if line[0] == " " and origin is None and key in fields:
            fields[key] += "\n" + line[1:]
            continue
        origin = None
        m = KEY_RE.match(line)
        if not m:
            errors.append((i, f"not a 'Key: value' line: {line[:60]!r}"))
            key = None
            continue
        key, value = m.group(1), m.group(2)
        if key == "Origin":
            origin = {"project": value, "keys": {}, "line": i}
            origins.append(origin)
            fields.setdefault("Origin", value)
            continue
        if key not in REQUIRED:
            errors.append((i, f"unknown key {key!r} (known: {', '.join(REQUIRED)})"))
        elif key in fields:
            errors.append((i, f"{key!r} given twice"))
        fields[key] = value
    if end is None or not any(l.startswith("diff --git ") for l in lines[end:end + 2]):
        errors.append((end or len(lines), "the header ends with a blank line, followed by the diff"))
    for k in REQUIRED:
        if k not in fields:
            errors.append((1, f"no {k}"))
    for o in origins:
        if o["project"] == "wine-mac-builds":
            if "Version" not in o["keys"]:
                errors.append((o["line"], "a wine-mac-builds Origin block names the Version it was written for"))
        elif not {"Commit", "Authors"} <= set(o["keys"]):
            errors.append((o["line"], f"an Origin block for {o['project']} gives its Commit and Authors"))
    return fields, origins, errors


def copies(name):
    """[(number, slug, versions, path)] of a component's patch copies."""
    out = []
    for d in sorted((C / name / "patches").glob("*")):
        m = DIR_RE.match(d.name)
        if not m:
            continue
        for f in sorted(d.glob("*.patch")):
            cm = COPY_RE.match(f.name)
            if cm:
                out.append((int(m.group(1)), cm.group("slug"), cm.group("versions").split(","), f))
    return out


def patches(name, version):
    return [p for n, s, vs, p in sorted(copies(name), key=lambda c: c[0]) if version in vs]


def flavour_bundles():
    """{(flavour file, variable): [name:version, ...]} from every flavour file."""
    out = {}
    for f in sorted((ROOT / "flavours").glob("*.sh")):
        for m in re.finditer(r"^(BUNDLE_\w+)=\((.*)\)$", f.read_text(), re.M):
            out[(f.relative_to(ROOT), m.group(1))] = m.group(2).split()
    return out


def check():
    errors = []
    for comp in sorted(p for p in C.iterdir() if p.is_dir()):
        pinned = {p.stem for p in comp.glob("*.sh")}
        numbers = {}
        pd = comp / "patches"
        for d in sorted(pd.glob("*")) if pd.is_dir() else []:
            rel = d.relative_to(ROOT)
            m = DIR_RE.match(d.name)
            if not m or not d.is_dir():
                errors.append(f"{rel}: patches are in <NNNN>-<slug>/ folders")
                continue
            n = int(m.group(1))
            if n in numbers:
                errors.append(f"{rel}: number {n:04d} is {numbers[n]}'s too")
            numbers[n] = d.name
            if not (1 <= n <= 1999):
                errors.append(f"{rel}: 0001-0999 for upstream commits, 1000-1999 for ours")
            for f in sorted(d.iterdir()):
                cm = COPY_RE.match(f.name)
                if not cm or cm.group("slug") != m.group(2):
                    errors.append(f"{f.relative_to(ROOT)}: copies are named {m.group(2)}@<versions>.patch")
                    continue
                for v in cm.group("versions").split(","):
                    if v not in pinned:
                        errors.append(f"{f.relative_to(ROOT)}: {comp.name} {v} isn't pinned (no {comp.name}/{v}.sh)")
                fields, origins, errs = parse(f)
                for line, msg in errs:
                    errors.append(f"{f.relative_to(ROOT)}:{line}: {msg}")
                ours = any(o["project"] == "wine-mac-builds" for o in origins)
                if ours != (n >= 1000):
                    errors.append(f"{f.relative_to(ROOT)}: changes of ours are numbered 1000-1999, "
                                  "the component's own commits 0001-0999")
    for (f, var), entries in flavour_bundles().items():
        if not re.match(r"^BUNDLE_(x86_64|arm64)_\w+$", var):
            errors.append(f"{f}: {var}: BUNDLE_<x86_64|arm64>_<Wine version>")
        for e in entries:
            name, _, version = e.partition(":")
            if not (C / name / f"{version}.sh").is_file():
                errors.append(f"{f}: {var}: {e}: no components/{name}/{version}.sh")
    return errors


def to_json(name, version):
    out = []
    for p in patches(name, version):
        fields, origins, _ = parse(p)
        out.append({"name": p.parent.name.split("-", 1)[1], "number": int(p.parent.name[:4]),
                    "file": str(p.relative_to(ROOT)), "summary": fields.get("Summary"),
                    "origins": [{"project": o["project"], **{k.lower(): v for k, v in o["keys"].items()}}
                                for o in origins],
                    "upstream": fields.get("Upstream"), "needed_until": fields.get("Needed until"),
                    "why": fields.get("Why")})
    return out


def main(argv):
    if argv[:1] == ["check"]:
        errors = check()
        for e in errors:
            print(e, file=sys.stderr)
        if errors:
            print(f"{len(errors)} problem(s) in components; the rules are in components/README.md", file=sys.stderr)
            return 1
        n = sum(len(copies(p.name)) for p in C.iterdir() if p.is_dir())
        print(f"{n} component patches OK", file=sys.stderr)
        return 0
    if len(argv) == 3 and argv[0] == "patches":
        for p in patches(argv[1], argv[2]):
            print(p.relative_to(ROOT))
        return 0
    if len(argv) == 3 and argv[0] == "json":
        print(json.dumps(to_json(argv[1], argv[2]), indent=2))
        return 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
