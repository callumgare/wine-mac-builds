#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
"""sources.py: assemble <build id>-sources/ and its SOURCES.json.

Called by build/manifest.sh after manifest.py. The asset holds what's
specific to this build:

  wine-<version>.tar.xz   WineHQ's source tarball, as pinned
  patches/                the patches applied: patches/<set>/<name>.patch,
                          and patches/series listing them in order
  recipe/                 this repo's tracked files, as built (the scripts
                          that control compiling and installing)
  macports/<port>/        each bundled port's Portfile and its files/
  components/<name>/      each bundled component's source as built from
                          (components.sh), and our patches to it
  SOURCES.json            every component's source: name, version, licence,
                          sha256, upstream URLs and our copy

Third-party sources (each bundled MacPorts port's distfiles, Gecko, Mono,
GStreamer)
aren't copied into every build: one copy of each version is kept on GitHub's
container registry, and never deleted while a build needs it
(build/publish_sources.py, run by the publish job).

Standard library only; nothing reads the clock.
"""

import hashlib
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys

SCHEMA_VERSION = 1

env = os.environ
W = pathlib.Path(env["W"])
T = pathlib.Path(env["T"])
TC = pathlib.Path(env["TC"])
ROOT = pathlib.Path(env["WMB_ROOT"])
CACHE = pathlib.Path(env["WMB_CACHE_DIR"])
BUILD_ID = env["BUILD_ID"]
S = W / "pkg" / f"{BUILD_ID}-sources"


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def run(*args, cwd=None):
    return subprocess.run(args, check=True, capture_output=True, text=True, cwd=cwd).stdout


def port(*args):
    """The toolchain's `port`, run so that it starts on a newer macOS than
    the one MacPorts was installed on. Otherwise it stops at once with "OS
    platform mismatch" (and asks for `port migrate`, which would rebuild
    every port): every host build on meeka failed here after its update
    to macOS 27 (2026-12-03). It skips that check only for selfupdate and
    migrate, so this runs a copy of the script that starts with the
    check's flag set, with the toolchain's own tclsh; the toolchain isn't
    changed. Portfiles are then read as on the newer macOS: on 27, every
    bundled port's distfiles (names and sha256) matched those recorded by
    macfixes 11.23 build1, made on 26."""
    script = W / "port-no-migration-check"
    if not script.exists():
        text = (TC / "bin/port").read_text()
        old = "array set global_options    {}\n"
        if old not in text:
            sys.exit(f"error: {TC}/bin/port has changed; update port() in build/sources.py")
        script.write_text(text.replace(old, "array set global_options    {ports_no_migration_check 1}\n", 1))
    return run(str(TC / "libexec/macports/bin/tclsh8.6"), str(script), *args)


def github_repo(url):
    # https://github.com/<owner>/<repo> -> <owner>/<repo>, lower case (as
    # container registry paths must be).
    m = re.match(r"https://github\.com/([^/]+/[^/]+?)(\.git)?/?$", url or "")
    if not m:
        sys.exit(f"error: can't tell the GitHub repo from WMB_REPO_URL={url!r}")
    return m.group(1).lower()


REPO = github_repo(env.get("WMB_REPO_URL"))


def copy_ref(component, version):
    return f"ghcr.io/{REPO}/source/{component.lower()}:{version}"


def port_distfiles(name):
    """Parse `port distfiles` (not -q: its output is ui_msg lines):

    [gnutls-3.8.9.tar.xz] /opt/.../var/macports/distfiles/gnutls/gnutls-3.8.9.tar.xz
     rmd160: ...
     sha256: ...
     size: ...
      https://...
    """
    out = port("distfiles", name)
    files, cur = [], None
    for line in out.splitlines():
        m = re.match(r"^\[(.+)\] (.+)$", line)
        if m:
            sub = m.group(2).split("/distfiles/", 1)[1]
            cur = {"name": m.group(1), "sha256": None, "upstream": [], "toolchain_path": sub}
            files.append(cur)
        elif cur and line.startswith(" sha256: "):
            cur["sha256"] = line.split(":", 1)[1].strip()
        elif cur and line.startswith("  ") and "://" in line:
            cur["upstream"].append(line.strip())
    for f in files:
        if not f["sha256"]:
            sys.exit(f"error: the {name} Portfile has no sha256 for {f['name']}")
    if not files:
        sys.exit(f"error: port distfiles {name} listed nothing")
    return files


if S.exists():
    shutil.rmtree(S)
S.mkdir(parents=True)
info = json.loads((T / "BUILD-INFO.json").read_text())
components = []

# --- Wine and the patches -------------------------------------------------------
wine_name = os.path.basename(env["WINE_URL"])
shutil.copy(CACHE / env["WINE_SHA256"] / wine_name, S / wine_name)
if sha256(S / wine_name) != env["WINE_SHA256"]:
    sys.exit(f"error: {wine_name} doesn't match its pinned sha256")
# patches/<set>/<name>.patch, and patches/series (quilt's name) listing them
# in the order they were applied.
by_file = {p["file"]: p for c in info["components"] if c["name"] == "wine" for p in c["patches"]}
patches = []
(S / "patches").mkdir()
for f in env["PATCH_LIST"].split():
    if not f:
        continue
    entry = by_file[f]
    rel = f"{entry['set']}/{entry['name']}.patch"
    (S / "patches" / entry["set"]).mkdir(exist_ok=True)
    shutil.copy(ROOT / f, S / "patches" / rel)
    patches.append(rel)
(S / "patches" / "series").write_text(
    "# The patches this build applied, in this order, each with\n"
    "# `patch -p1` from the top of Wine's source folder.\n"
    "# (With quilt, from that folder: QUILT_PATCHES=../patches quilt push -a)\n"
    + "".join(rel + "\n" for rel in patches))
components.append({
    "name": "wine", "version": env["WINE_VERSION"], "license": "LGPL-2.1-or-later",
    "files": [{"name": wine_name, "sha256": env["WINE_SHA256"], "upstream": [env["WINE_URL"]],
               "path": wine_name}],
    "patches": ["patches/" + rel for rel in patches],
})

# --- The recipe: this repo's tracked files ------------------------------------
for rel in run("git", "-C", str(ROOT), "ls-files", "-z").split("\0"):
    if not rel or not (ROOT / rel).is_file():
        continue
    dest = S / "recipe" / rel
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(ROOT / rel, dest)

# --- Bundled MacPorts ports -------------------------------------------------------
gcenx_used = env.get("GCENX_PORTS_USED_LIST", "").split()
for c in info["components"]:
    if c.get("from") != "MacPorts, built from source in the toolchain":
        continue
    name, version = c["name"], c["version"]
    port_dir = pathlib.Path(port("-q", "dir", name).strip())
    shutil.copytree(port_dir, S / "macports" / name)
    from_overlay = any(port_dir.as_posix().endswith("/" + u) for u in gcenx_used)
    tree = ({"repository": env["GCENX_PORTS_REPO"], "commit": env["GCENX_PORTS_COMMIT"]} if from_overlay else
            {"repository": env["MACPORTS_PORTS_REPO"], "commit": env["MACPORTS_PORTS_COMMIT"]})
    # A main-tree port the toolchain patched (toolchain.sh,
    # MACPORTS_PORT_PATCHES): macports/<port>/ holds the patched Portfile.
    for pp in env.get("MACPORTS_PORT_PATCHES_LIST", "").split():
        if port_dir.as_posix().endswith("/" + pp):
            tree["patch"] = f"recipe/patches/macports/{pp}.patch"
    files = port_distfiles(name)
    for f in files:
        f["copy"] = copy_ref(name, version)
    components.append({
        "name": name, "version": version, "license_macports": c.get("license_macports"),
        "from": "MacPorts", "port_dir": f"macports/{name}/", "ports_tree": tree, "files": files,
    })

# --- Components the flavour bundles (components.sh) ------------------------------
# Built from a git commit and submodules, so there's no upstream tarball to
# point at: the source as fetched (components.sh archives it the same way
# every time) goes in the asset, with our patches beside it.
for cj in sorted((W / "components").glob("*/component.json")):
    c = json.loads(cj.read_text())
    d = S / "components" / c["id"]
    d.mkdir(parents=True)
    archive = cj.parent / c["source"]["archive"]
    shutil.copy(archive, d / archive.name)
    rels = []
    for p in c["patches"]:
        (d / "patches").mkdir(exist_ok=True)
        shutil.copy(ROOT / p["file"], d / "patches" / f"{p['name']}.patch")
        rels.append(f"components/{c['id']}/patches/{p['name']}.patch")
    if rels:
        (d / "patches" / "series").write_text(
            "# Applied in this order, each with `patch -p1` from the top of the source folder.\n"
            + "".join(r.rsplit("/", 1)[1] + "\n" for r in rels))
    components.append({
        "name": c["name"], "version": c["version"], "license": c["license"],
        "from": "built from source with the build",
        "source": {"git": c["source"]["git"], "commit": c["source"]["commit"],
                   "submodules": c["source"]["submodules"]},
        "files": [{"name": archive.name, "sha256": sha256(d / archive.name),
                   "path": f"components/{c['id']}/{archive.name}"}],
        "patches": rels,
    })

# --- Prebuilt add-ons -----------------------------------------------------------
for name, ver, url, sha, lic in (
        ("wine-gecko", env["GECKO_VERSION"], env["GECKO_SRC_URL"], env["GECKO_SRC_SHA256"], "MPL-2.0"),
        ("wine-mono", env["MONO_VERSION"], env["MONO_SRC_URL"], env["MONO_SRC_SHA256"],
         "MIT and LGPL-2.1 parts (see its COPYING)")):
    # Only the add-ons the build ships (arm64: no Gecko; Mono only with an
    # x86 emulator), as BUILD-INFO.json lists them.
    if not any(c.get("name") == name for c in info.get("components", [])):
        continue
    components.append({"name": name, "version": ver, "license": lic,
                       "files": [{"name": os.path.basename(url), "sha256": sha, "upstream": [url],
                                  "copy": copy_ref(name, ver)}]})
components.append({
    "name": "MoltenVK", "version": env["MOLTENVK_VERSION"], "license": "Apache-2.0",
    "note": "Khronos's prebuilt release. A permissive licence: no source obligation, so no copy is kept.",
    "files": [{"name": os.path.basename(env["MOLTENVK_URL"]), "sha256": env["MOLTENVK_SHA256"],
               "upstream": [env["MOLTENVK_URL"]]}],
    "source": f"https://github.com/KhronosGroup/MoltenVK/tree/v{env['MOLTENVK_VERSION']}",
})
if env.get("GSTREAMER_PKG_URL"):
    # An arm64 toolchain's: freedesktop.org's packages, thinned to arm64.
    gst_files = [{"name": os.path.basename(env[f"{k}_URL"]), "sha256": env[f"{k}_SHA256"],
                  "upstream": [env[f"{k}_URL"]], "note": "the framework as bundled (thinned); not kept"}
                 for k in ("GSTREAMER_PKG", "GSTREAMER_DEVEL_PKG")]
    gst_upstream = f"https://gitlab.freedesktop.org/gstreamer/cerbero/-/tree/{env['GSTREAMER_VERSION']}"
else:
    gst_files = [{"name": os.path.basename(env["GSTREAMER_URL"]), "sha256": env["GSTREAMER_SHA256"],
                  "upstream": [env["GSTREAMER_URL"]], "note": "the framework as bundled; not kept"}]
    gst_upstream = f"https://github.com/Sikarugir-App/gstreamer/tree/{env['GSTREAMER_VERSION']}"
if env.get("GSTREAMER_PKG_URL"):
    # freedesktop.org's packages are built at the release tag, so the
    # bundle-source is the source of the rest; svt-jpeg-xs isn't in them.
    gst_keys = ("BUNDLE", "FREI0R", "DVDNAV", "DVDREAD")
    gst_complete_note = ("Its corresponding source is kept: upstream's cerbero bundle-source for the "
                         "release the packages were built from, and the recipes the bundle leaves out "
                         "whose files ship (frei0r-plugins, libdvdnav, libdvdread), from cerbero's "
                         "recipe URLs.")
else:
    gst_keys = ("BUNDLE", "CERBERO", "MODULES", "FREI0R", "DVDNAV", "DVDREAD", "SVTJPEGXS")
    gst_complete_note = ("Its corresponding source is kept: upstream's cerbero bundle-source for the "
                         "release, the cerbero and GStreamer commits the framework's share/versions.txt "
                         "names, and the recipes the bundle leaves out whose files ship (frei0r-plugins, "
                         "libdvdnav, libdvdread, svt-jpeg-xs), from cerbero's recipe URLs.")
gst_src = [(env.get(f"GSTREAMER_SRC_{k}_URL"), env.get(f"GSTREAMER_SRC_{k}_SHA256")) for k in gst_keys]
if all(url and sha for url, sha in gst_src):
    gst_note = gst_complete_note
    for url, sha in gst_src:
        # GitHub's tag archives are named after the tag alone (v2.3.3.tar.gz).
        m = re.match(r"https://github\.com/[^/]+/([^/]+)/archive/refs/tags/([^/]+)$", url)
        name = f"{m.group(1)}-{m.group(2)}" if m else os.path.basename(url)
        gst_files.append({"name": name, "sha256": sha, "upstream": [url],
                          "copy": copy_ref("GStreamer.framework", env["GSTREAMER_VERSION"])})
else:
    gst_note = ("Not yet resolved: the framework's complete corresponding source (everything cerbero "
                "built into it) isn't archived for this toolchain.")
components.append({
    "name": "GStreamer.framework", "version": env["GSTREAMER_VERSION"],
    "license": "LGPL-2.0-or-later, and its parts' own licences",
    "note": gst_note,
    "files": gst_files,
    "source": gst_upstream,
})

sources = {
    "schema_version": SCHEMA_VERSION,
    "build_id": BUILD_ID,
    "recipe": {"repository": env.get("WMB_REPO_URL"), "commit": info["recipe"]["commit"],
               "path": "recipe/"},
    "toolchain_sources": {
        "toolchain": env["TOOLCHAIN"],
        "registry_blob": f"ghcr.io/{env['TOOLCHAIN_ARCHIVE_REPO']}@sha256:{env['TOOLCHAIN_SOURCES_SHA256']}",
        "sha256": env["TOOLCHAIN_SOURCES_SHA256"],
        "top_folder": f"toolchain-{env['TOOLCHAIN']}-macos-{env.get('TOOLCHAIN_ARCH') or 'x86_64'}-sources",
    },
    "components": components,
}
(S / "SOURCES.json").write_text(json.dumps(sources, indent=2) + "\n")
print(f"sources: {len(components)} components, "
      f"{sum(1 for c in components for f in c['files'] if f.get('copy'))} files kept on the registry",
      file=sys.stderr)
