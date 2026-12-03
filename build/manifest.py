#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""manifest.py: write BUILD-INFO.json, LICENSES/, README.md and the SPDX SBOM.

Called by build/manifest.sh with everything it needs in the environment.
Standard library only (Xcode's python3 is 3.9). Nothing here reads the
clock: every value comes from the inputs, so rebuilding gives the same bytes.
"""

import hashlib
import json
import os
import pathlib
import re
import shutil
import sqlite3
import subprocess
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))  # run with -I
import patch_header  # noqa: E402
import patches as patchsets  # noqa: E402

SCHEMA_VERSION = 1

env = os.environ
ARCH = env.get("WMB_ARCH") or "x86_64"   # the platform: macos-<ARCH>
W = pathlib.Path(env["W"])
T = pathlib.Path(env["T"])              # the release tree
SRC = pathlib.Path(env["BUILD_SRC"])     # the compiled source tree
OUT = pathlib.Path(env["WMB_OUT_DIR"])
TC = pathlib.Path(env["TC"])
ROOT = pathlib.Path(env["WMB_ROOT"])
BUILD_ID = env["BUILD_ID"]


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def kv_file(path):
    out = {}
    for line in pathlib.Path(path).read_text().splitlines():
        if "=" in line:
            k, v = line.split("=", 1)
            out[k] = v
    return out


# Which port installed a file, and its version, read from MacPorts' registry
# rather than asked of `port`: `port` refuses to start on a newer macOS than
# the one MacPorts was installed on ("OS platform mismatch"), which stopped
# every host build on meeka after its update to macOS 27 (2026-12-03). The
# toolchain is never changed after it's built, so reading its database is
# enough. It's opened read-only; VERSION is a collation MacPorts defines
# itself, registered here so that sqlite accepts the schema.
_registry = None


def registry():
    global _registry
    if _registry is None:
        db = TC / "var/macports/registry/registry.db"
        _registry = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
        _registry.create_collation("VERSION", lambda a, b: (a > b) - (a < b))
    return _registry


def port_for(path):
    # The active port that installed the file, as `port provides` gives it.
    row = registry().execute(
        "SELECT p.name FROM files f JOIN ports p ON p.id = f.id"
        " WHERE f.actual_path = ? AND f.active = 1", (str(path),)).fetchone()
    return row[0] if row else None


def port_version(name):
    # "3.8.13_0", as `port installed` shows the active one ("gnutls @3.8.13_0+...").
    row = registry().execute(
        "SELECT version, revision FROM ports WHERE name = ? AND state = 'installed'",
        (name,)).fetchone()
    return f"{row[0]}_{row[1]}" if row else None


def git(*args):
    try:
        return subprocess.run(["git", "-C", str(ROOT), *args], check=True,
                              capture_output=True, text=True).stdout.strip()
    except (subprocess.CalledProcessError, FileNotFoundError):
        return None


def patch_info(path):
    h = patch_header.parse(path)
    if h.errors:  # compile.sh checked these already; a change since then is a bug
        sys.exit(f"error: {path}: {h.errors[0][1]} (patches/README.md)")
    return patch_header.to_json(h)


def diff_sha256(path):
    """The sha256 of the diff alone (after the header's blank line), so two
    copies with the same code match whatever their headers say."""
    text = (ROOT / path).read_bytes()
    return hashlib.sha256(text.split(b"\n\n", 1)[1]).hexdigest()


# Each applied copy, by its file: which patch, set and versions it is.
COPIES = {c.file: c for p in patchsets.load(env["PATCH_BASE"]) for c in p.copies}


def patch_entry(f):
    """One applied patch as BUILD-INFO records it (the patch-sets plan's
    "What BUILD-INFO records"; the website reads these fields)."""
    c = COPIES.get(f)
    if c is None:
        sys.exit(f"error: {f} isn't a patch copy under patches/{env['PATCH_BASE']}/")
    header = patch_info(ROOT / f)
    return {
        "name": c.patch.name, "set": c.patch.set, "number": c.patch.number, "file": f,
        "versions": c.versions, "sha256": sha256(ROOT / f), "diff_sha256": diff_sha256(f),
        "summary": header.get("summary"), "category": header.get("category"),
        "kinds": header.get("kinds"), "feature": header.get("feature"),
        # One entry per source the patch comes from (the header's Origin
        # blocks): project, ported_here, and its sub-keys in snake_case.
        "origins": header.get("origins", []),
        "header": header,
    }


def feature_entries(applied):
    """The features the build's patches make up (their headers' Feature), each
    with its status for this Wine version from patches/features.md."""
    known = patchsets.features()
    out = []
    for name in sorted({p["feature"] for p in applied if p.get("feature")}):
        f = known.get(name, {})
        out.append({"name": name, "summary": f.get("summary"),
                    "status": f.get("status", {}).get(env["WINE_VERSION"]),
                    "patches": [p["name"] for p in applied if p.get("feature") == name]})
    return out


def patch_set_entry(name):
    info = patchsets.set_info(env["PATCH_BASE"], name)
    lo, hi = info["range"]
    return {"name": name, "summary": info["summary"], "range": f"{lo:04d}-{hi:04d}"}


# --- Components ---------------------------------------------------------------
components = []

components.append({
    "name": "wine",
    "version": env["WINE_VERSION"],
    "license": "LGPL-2.1-or-later",
    "source": {"url": env["WINE_URL"], "sha256": env["WINE_SHA256"],
               "signed_by": env.get("WINE_SIGNING_KEY")},
    # Each patch's parsed header (patches/README.md) goes in too, so the
    # build's page can say what each patch does and where it came from.
    "patches": [patch_entry(p) for p in env["PATCH_LIST"].split() if p],
})

licenses_dir = T / "LICENSES"
if licenses_dir.exists():
    shutil.rmtree(licenses_dir)
licenses_dir.mkdir()
(licenses_dir / "wine").mkdir()
for name in ("COPYING.LIB", "LICENSE", "AUTHORS"):
    shutil.copy(SRC / name, licenses_dir / "wine" / name)

bundled = []
seen_ports = {}
for line in (W / "bundled-libs.txt").read_text().splitlines():
    name, origin = line.split(" ", 1)
    p = port_for(origin)
    bundled.append({"file": f"lib/{name}", "port": p,
                    "sha256": sha256(T / "lib" / name)})
    if p and p not in seen_ports:
        seen_ports[p] = True

missing_licenses = []
# Every bundled library must come from a MacPorts port (whose licence texts
# the toolchain kept), except MoltenVK, handled below.
missing_licenses += [b["file"] + " (no MacPorts port)" for b in bundled
                     if b["port"] is None and b["file"] != "lib/libMoltenVK.dylib"]
for p in sorted(seen_ports):
    lic_src = TC / "share/wmb/licenses" / p
    lic_field = (lic_src / "MACPORTS-LICENSE-FIELD").read_text().strip() if lic_src.exists() else None
    components.append({"name": p, "version": port_version(p), "license_macports": lic_field,
                       "from": "MacPorts, built from source in the toolchain"})
    if lic_src.exists() and any(f.name != "MACPORTS-LICENSE-FIELD" for f in lic_src.iterdir()):
        shutil.copytree(lic_src, licenses_dir / p, ignore=shutil.ignore_patterns("MACPORTS-LICENSE-FIELD"))
    else:
        missing_licenses.append(p)

tc_info = {}
for line in (TC / "share/wmb/toolchain.txt").read_text().splitlines():
    if ": " in line and not line.startswith(" "):
        k, v = line.split(": ", 1)
        tc_info[k] = v
tc_archive_sha = ((TC / ".archive-sha256").read_text().strip()
                  if (TC / ".archive-sha256").exists() else None)

for key, name, lic in (("moltenvk", "MoltenVK", "Apache-2.0"),
                       ("gstreamer", "GStreamer.framework", "LGPL-2.0-or-later")):
    # "<version> <sha256>", and for an arm64 toolchain's GStreamer more after
    # (its devel package's sha256 and a note).
    version, digest = tc_info[key].split()[:2]
    components.append({"name": name, "version": version, "license": lic, "sha256": digest})

# MoltenVK's LICENSE, kept from its release archive by the toolchain.
mvk_lic = TC / "share/wmb/licenses/MoltenVK"
if mvk_lic.is_dir() and any(mvk_lic.iterdir()):
    shutil.copytree(mvk_lic, licenses_dir / "MoltenVK")
else:
    missing_licenses.append("MoltenVK")
# GStreamer.framework ships the licences of most of what's in it; point at
# them rather than keep a second copy. The parts whose licences it leaves out
# are in build/licenses/GStreamer.framework/, taken from the framework's
# archived source (its README), and go in beside the link.
gst_lic = "lib/GStreamer.framework/Versions/1.0/share/licenses"
if (T / gst_lic).is_dir() and any((T / gst_lic).iterdir()):
    (licenses_dir / "GStreamer.framework").symlink_to("../" + gst_lic)
    shutil.copytree(ROOT / "build/licenses/GStreamer.framework",
                    licenses_dir / "GStreamer.framework-additions")
else:
    missing_licenses.append("GStreamer.framework")

# Code a patch adds to Wine under its own licence. bcdec (the BC7 decoder
# winemac-bc7-texture-decode adds) is MIT or the Unlicense, at the user's
# choice; ship its text, so the MIT notice goes with the binaries.
bcdec = SRC / "dlls/winemac.drv/opengl_bcdec.h"
if bcdec.exists():
    text = bcdec.read_text(encoding="utf-8-sig")
    m = re.search(r"/\* LICENSE:\n(.*?)\*/\s*$", text, re.S)
    v = re.match(r"/\* bcdec\.h - v(\S+)", text)
    components.append({"name": "bcdec", "version": v.group(1) if v else None,
                       "license": "MIT OR Unlicense",
                       "from": "dlls/winemac.drv/opengl_bcdec.h, added by winemac-bc7-texture-decode"})
    if m:
        (licenses_dir / "bcdec").mkdir()
        (licenses_dir / "bcdec" / "LICENSE").write_text(m.group(1).strip() + "\n")
    else:
        missing_licenses.append("bcdec")

# Components the flavour bundles (components.sh), each with its licences
# and the parts of it that went into its files.
for cj in sorted((W / "components").glob("*/component.json")):
    c = json.loads(cj.read_text())
    lic = cj.parent / "licenses"
    if lic.is_dir() and (lic / "LICENSE").exists():
        shutil.copytree(lic, licenses_dir / c["name"])
    else:
        missing_licenses.append(c["name"])
    components.append({"name": c["name"], "id": c["id"], "version": c["version"], "license": c["license"],
                       "from": "built from source with the build (build/components.sh)",
                       "homepage": c["homepage"], "source": c["source"],
                       "parts": c["submodules_in_files"], "installed": c["files"],
                       "patches": c["patches"],
                       # Tools outside the toolchain whose output is in its files
                       # (DXMT: Xcode's Metal compiler).
                       **({"built_with": c["tools"]} if c.get("tools") else {})})

# What package.sh put in: on arm64, Mono's arm64 package (only with an x86
# emulator bundled: its installer runs an x86 program) and no Gecko.
if ARCH == "arm64":
    mono_file = ({"url": env["MONO_ARM64_URL"], "sha256": env["MONO_ARM64_SHA256"]}
                 if (T / "share/wine/mono").is_dir() else None)
else:
    components.append({"name": "wine-gecko", "version": env["GECKO_VERSION"], "license": "MPL-2.0",
                       "files": [{"url": env["GECKO_X86_URL"], "sha256": env["GECKO_X86_SHA256"]},
                                 {"url": env["GECKO_X86_64_URL"], "sha256": env["GECKO_X86_64_SHA256"]}]})
    mono_file = {"url": env["MONO_URL"], "sha256": env["MONO_SHA256"]}
if mono_file:
    components.append({"name": "wine-mono", "version": env["MONO_VERSION"],
                       "license": "MIT AND others (see its own licence files)",
                       "files": [mono_file]})

# --- BUILD-INFO.json ------------------------------------------------------------
compile_env = kv_file(W / "compile-env.txt")
commit = git("rev-parse", "HEAD")
dirty = bool(git("status", "--porcelain")) if commit else None

info = {
    "schema_version": SCHEMA_VERSION,
    "build_id": BUILD_ID,
    "build_name": env["BUILD_NAME"],
    "flavour": env["FLAVOUR"],
    "flavour_description": env.get("FLAVOUR_DESCRIPTION", ""),
    # The flavour's patch sets, in layer order; the patches themselves are
    # under components (wine).
    "patch_base": env["PATCH_BASE"],
    "patch_sets": [patch_set_entry(s) for s in env["PATCH_SETS_LIST"].split()],
    # Features several patches make up (patches/features.md), with whether
    # each works on this Wine version.
    "features": feature_entries(components[0]["patches"]),
    "wine_version": env["WINE_VERSION"],
    # What `wine --version` prints: WineHQ's version string, plus the
    # flavour's label from the version-label patch set (the smoke test
    # checks the build prints exactly this).
    "wine_version_string": f"wine-{env['WINE_VERSION']}" + (
        f" ({env['FLAVOUR']})" if "version-label" in env["PATCH_SETS_LIST"].split() else ""),
    "build_number": int(env["BUILD_NUMBER"]),
    "platform": f"macos-{ARCH}",
    "minimum_macos": env["DEPLOYMENT_TARGET"],
    "source_date_epoch": int(env["WINE_RELEASE_EPOCH"]),
    # Who signed the Mach-O files (build/sign.sh): a Developer ID team, or
    # None for ad hoc. Whether Apple notarized them is in the release's
    # <build ID>.notary.json: notarizing ends after this file is archived.
    "signature": {"team": env.get("WMB_SIGN_TEAM") or None},
    "recipe": {"repository": env.get("WMB_REPO_URL"), "commit": commit, "uncommitted_changes": dirty},
    "environment": {
        "lane": env.get("WMB_LANE", "local"),
        "tart_image": tc_info.get("tart_image"),
        "macos": compile_env.get("MACOS"),
        "xcode": compile_env.get("XCODE"),
        "sdk": compile_env.get("SDK"),
        "cc": compile_env.get("CC_VERSION"),
        "mingw_cc": compile_env.get("MINGW_CC_VERSION"),
        # No CI run here: this file is inside the tarball, and a rebuild must
        # match it byte for byte. The run is in the release notes and the
        # provenance attestation.
    },
    "toolchain": {
        "id": env["TOOLCHAIN"],
        # The archive it was installed from; None if built in place.
        "archive_sha256": tc_archive_sha,
        **{k: v for k, v in tc_info.items() if k != "toolchain"},
    },
    "configure": {k: compile_env.get(k) for k in (
        "CONFIGURE_ARGS", "CC", "CFLAGS", "CPPFLAGS", "LDFLAGS",
        "CROSSCFLAGS", "CROSSLDFLAGS", "CROSSDEBUG", "MACOSX_DEPLOYMENT_TARGET")},
    "components": components,
    "bundled_libraries": bundled,
    "licenses_missing": missing_licenses,
}
text = json.dumps(info, indent=2, sort_keys=False) + "\n"
(T / "BUILD-INFO.json").write_text(text)
OUT.mkdir(parents=True, exist_ok=True)
(OUT / f"{BUILD_ID}.build-info.json").write_text(text)

# --- README.md -------------------------------------------------------------------
repo = env.get("WMB_REPO_URL") or "(repository not set)"
if env.get("WMB_SIGN_TEAM"):
    running = f"""    ./{BUILD_ID}/bin/wine winecfg

Its programs and libraries are signed with a Developer ID (team
{env['WMB_SIGN_TEAM']}) and notarized by Apple, so macOS runs them even when a
browser downloaded the archive. It checks each one with Apple, over the
network, the first time it's used."""
else:
    running = f"""    xattr -dr com.apple.quarantine {BUILD_ID}   # if it was downloaded by a browser
    ./{BUILD_ID}/bin/wine winecfg

This build is signed ad hoc, not notarized: a test build."""
(T / "README.md").write_text(f"""# {BUILD_ID}

Wine {env['WINE_VERSION']} for macOS (x86_64, runs under Rosetta 2 on Apple
silicon), built by wine-mac-builds: {repo}

- Flavour: `{env['FLAVOUR']}`. {env.get('FLAVOUR_DESCRIPTION', '')}
- Build number: {env['BUILD_NUMBER']}
- Minimum macOS: {env['DEPLOYMENT_TARGET']}

`BUILD-INFO.json` says exactly what went into this build: sources, patches,
toolchain, compiler flags and every bundled library. `LICENSES/` has the
licence of each component.

## Running it

{running}

This is not an official WineHQ build. Report problems with this build to
{repo}/issues, not to WineHQ, unless they also happen with WineHQ's own
packages.
""")

# --- SPDX SBOM -------------------------------------------------------------------
def spdx_id(name):
    return "SPDXRef-" + "".join(c if c.isalnum() or c in ".-" else "-" for c in name)


packages = []
for c in components:
    pkg = {
        "SPDXID": spdx_id(c["name"]),
        "name": c["name"],
        "versionInfo": c.get("version") or "NOASSERTION",
        "downloadLocation": (c.get("source") or {}).get("url") or
                            (f"git+{c['source']['git']}@{c['source']['commit']}" if (c.get("source") or {}).get("git") else None) or
                            ((c.get("files") or [{}])[0].get("url")) or "NOASSERTION",
        "licenseConcluded": "NOASSERTION",
        "licenseDeclared": c["license"] if c.get("license", "").replace("-", "").replace(".", "").replace(" ", "").isalnum() else "NOASSERTION",
        "copyrightText": "NOASSERTION",
        "filesAnalyzed": False,
    }
    if c.get("license_macports"):
        pkg["comment"] = f"MacPorts licence field: {c['license_macports']}"
    packages.append(pkg)

sbom = {
    "spdxVersion": "SPDX-2.3",
    "dataLicense": "CC0-1.0",
    "SPDXID": "SPDXRef-DOCUMENT",
    "name": BUILD_ID,
    "documentNamespace": f"{repo}/spdx/{BUILD_ID}",
    "creationInfo": {
        "created": subprocess.run(["date", "-u", "-r", env["WINE_RELEASE_EPOCH"], "+%Y-%m-%dT%H:%M:%SZ"],
                                  check=True, capture_output=True, text=True).stdout.strip(),
        "creators": ["Tool: wine-mac-builds build/manifest.py"],
    },
    "packages": packages,
    "relationships": [{"spdxElementId": "SPDXRef-DOCUMENT", "relationshipType": "DESCRIBES",
                       "relatedSpdxElement": spdx_id("wine")}] +
                     [{"spdxElementId": spdx_id("wine"), "relationshipType": "CONTAINS",
                       "relatedSpdxElement": p["SPDXID"]} for p in packages if p["name"] != "wine"],
}
(OUT / f"{BUILD_ID}.spdx.json").write_text(json.dumps(sbom, indent=2) + "\n")

# Shipping a library without its licence text breaks most of their licences,
# so this stops the build rather than warning.
if missing_licenses:
    sys.exit("error: no licence text for: " + ", ".join(missing_licenses))
