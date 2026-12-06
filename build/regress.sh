#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# regress.sh <flavour> <version>     test the packaged build (after smoke.sh)
# regress.sh --tree <release dir>    test an unpacked release, e.g. on a test Mac
#
# Runs the regression tests in tests/regress/: one small program per bug a
# game ran into, written once the fix was understood, so the bug can't come
# back unnoticed (tests/regress/README.md). A test is either
#
#   <name>.c   a Windows program, compiled and run with the build's wine, or
#   <name>.sh  a shell script, for checks made from the Mac side; it gets
#              T (the release tree), WINE, WINEPREFIX and OUT (a directory
#              of its own) in its environment,
#
# all sharing one fresh prefix, and judged by the exit code:
#
#   0 passed, 77 skipped (the test says why), anything else failed;
#   still running at its Timeout counts as hung, and so failed.
#
# A test's header comment (" * Key: value" in C, "# Key: value" in shell)
# says how to build and run it:
#
#   Arch: i686 and/or x86_64     (default i686; each listed is a separate run)
#   Libs: <linker flags>
#   Timeout: <seconds>           (default 60)
#   Guards: <patch name> ...     the patches it guards: it runs on builds whose
#                                flavour takes one of their patch sets, whether
#                                or not this version has the patch (a fix that's
#                                needed but missing should fail); without it, on
#                                every build. Several names mean any of them
#   Fails without on: ...        where it last failed without the fix (not read
#                                here; tests/regress/README.md)
#   Versions: <glob> ...         run only for these Wine versions (default all)
#   Env: <NAME=value> ...        set for the run
#   Wrapper: <helper> [args]     run "tests/regress/helpers/<helper> [args] <wine>
#                                <exe>" instead of "<wine> <exe>"
#   Log: <regex>                 must also appear in the run's output (for what
#                                only Wine's own messages show)
#   Screenshot: <check> <args>   the program prints "<name>: SCREENSHOT" once its
#                                window is up; the screen is captured and judged
#                                by tests/regress/screenshot.py <png> <log> <check>
#                                <args>
#
# WMB_REGRESS_GL=only runs just the tests wrapped in needs-opengl or
# needs-real-gpu (the ones a VM skips), and fails if the Mac offers no
# accelerated OpenGL (build/hostgl.sh uses it).
#
source "$(dirname "$0")/lib.sh"

if [[ ${1:-} == --tree ]]; then
    [[ $# -eq 2 ]] || die "usage: regress.sh --tree <release dir>"
    T="$(cd "$2" && pwd)"
    TREE_GIVEN=1
    [[ -x "$T/bin/wine" && -f "$T/BUILD-INFO.json" ]] || die "$T isn't an unpacked release (no bin/wine or BUILD-INFO.json)"
    read -r FLAVOUR VERSION BUILD_ID WMB_ARCH < <(/usr/bin/python3 -I -c '
import json, sys
d = json.load(open(sys.argv[1]))
print(d["flavour"], d["wine_version"], d["build_id"], d.get("platform", "macos-x86_64").removeprefix("macos-"))' "$T/BUILD-INFO.json")
    export WMB_ARCH
    # x86_64 builds run under Rosetta, arm64 ones natively.
    if [[ $WMB_ARCH == x86_64 ]]; then require_x86_64 "$@"; fi
    LOG="${WMB_WORK_DIR}/regress-$BUILD_ID"
    compiler() {
        local c
        for c in "$1-w64-mingw32-clang" "$1-w64-mingw32-gcc"; do
            command -v "$c" >/dev/null && { echo "$c"; return; }
        done
        die "no $1-w64-mingw32-clang or -gcc on PATH to compile the tests with"
    }
else
    [[ $# -eq 2 ]] || die "usage: regress.sh <flavour> <version> | --tree <release dir>"
    if [[ "${WMB_ARCH:-x86_64}" == x86_64 ]]; then require_x86_64 "$@"; fi
    FLAVOUR="$1"; VERSION="$2"
    load_build_inputs "$FLAVOUR" "$VERSION"
    load_toolchain "$TOOLCHAIN"
    export PATH; PATH="$(clean_path)"
    W="$WMB_WORK_DIR/$BUILD_ID"
    T="$W/pkg/$BUILD_ID"
    [[ -x "$T/bin/wine" ]] || die "no packaged build at $T; run package.sh first"
    LOG="$W/regress"
    compiler() { echo "$TC/libexec/llvm-mingw/bin/$1-w64-mingw32-clang"; }
fi

# The Windows programs this build can run: an x86_64 build's 64- and 32-bit
# ones; an arm64 build's aarch64 ones, and x86 ones only when it bundles an
# emulator (FEX). A test whose Arch: lists none of them is skipped.
case "$WMB_ARCH" in
    x86_64) RUNS=" i686 x86_64 " ;;
    arm64)
        RUNS=" aarch64 "
        [[ ! -f "$T/lib/wine/aarch64-windows/libwow64fex.dll" ]] || RUNS=" aarch64 i686 x86_64 " ;;
    *) die "regress: unknown platform macos-$WMB_ARCH" ;;
esac

rm -rf "$LOG"; mkdir -p "$LOG"
# A build's own run tests an APFS clone of its tree, as smoke.sh does:
# archive.sh is writing the tree's archives meanwhile and fails if anything
# in it changes, and macOS adds com.apple.macl to an app bundle the first
# time it runs (arm64's wine.app; wine 11.23 arm64, 2026-12-04).
if [[ -z ${TREE_GIVEN:-} ]]; then
    cp -cR "$T" "$LOG/tree" 2>/dev/null || { rm -rf "$LOG/tree"; cp -R "$T" "$LOG/tree"; }
    T="$LOG/tree"
fi
export WINEPREFIX="$LOG/prefix" WINEDEBUG=-all WINEDLLOVERRIDES="winedbg.exe=d;mscoree=;mshtml="
unset WINEARCH WINEDLLPATH WINELOADER DYLD_LIBRARY_PATH DYLD_FALLBACK_LIBRARY_PATH

# When wineserver has crashed, -k reaches nothing, and the prefix's processes
# (services.exe and the rest) stay for ever, translated, so tools/oahd-reset
# won't run (macfixes 10.18, 2026-12-06). Kill whatever still runs in the
# prefix: Wine's own programs work in its system32, and the test programs
# are named by their Windows path (Z:\...\regress-...\<test>.exe).
stop_wine() {
    "$T/bin/wineserver" -k >/dev/null 2>&1 || true
    local pid="" line args pids=() winlog="Z:${LOG//\//\\}\\"
    while IFS= read -r line; do
        case $line in
            p*) pid=${line#p} ;;
            n"$WINEPREFIX"/*) pids+=("$pid") ;;
        esac
    done < <(lsof -a -d cwd -u "$(id -u)" -Fpn 2>/dev/null || true)
    while read -r pid args; do
        [[ $args == "$winlog"* ]] && pids+=("$pid")
    done < <(ps -U "$(id -u)" -o pid=,args= 2>/dev/null || true)
    [[ ${#pids[@]} -eq 0 ]] || kill -9 "${pids[@]}" 2>/dev/null || true
}
trap stop_wine EXIT

# header <file> <key>: the value of " * <key>: <value>" (or "# <key>: <value>")
# in the test's header comment.
header() { sed -n -E "1,40s/^( \*|#) $2: (.*)$/\2/p" "$1" | head -1; }

# EXPECTED: the names of every patch in the patch sets this build's flavour
# takes (the sets BUILD-INFO.json records, or for a build from before patch
# sets, the flavour's sets now), space-separated.
EXPECTED=" $(/usr/bin/python3 -I - "$T/BUILD-INFO.json" "$WMB_ROOT/build" <<'PY'
import json, sys
sys.path.insert(0, sys.argv[2])
import patches
d = json.load(open(sys.argv[1]))
base = d.get("patch_base")
sets = [s["name"] for s in d.get("patch_sets", [])]
if not base:
    fl = patches.flavour(d["flavour"])
    base, sets = fl["base"], fl["sets"]
names = [p.name for p in patches.load(base) if p.set in sets]
# Components the build bundles (components.sh), as <id>: and each of their
# patches as <id>:<patch>, which a test can name in Needs and Guards.
for c in d.get("components", []):
    if c.get("id"):
        names.append(c["id"] + ":")
        names += [c["id"] + ":" + p["name"] for p in c.get("patches", [])]
print(" ".join(names))
PY
) "

# guarded <patch names...>: does this build's flavour take any of them (or
# are there none)? <component>:<patch> names a component's patch.
guarded() {
    local n
    [[ $# -eq 0 ]] && return 0
    for n in "$@"; do
        [[ $EXPECTED == *" $n "* ]] && return 0
    done
    return 1
}

# matches <word> <globs...>: is <word> one of the globs (or are there none)?
matches() {
    local w="$1" g; shift
    [[ $# -eq 0 ]] && return 0
    for g in "$@"; do
        # shellcheck disable=SC2053
        [[ $w == $g ]] && return 0
    done
    return 1
}

if [[ ${WMB_REGRESS_GL:-} == only ]]; then
    # Only the OpenGL tests, on a Mac that must have OpenGL: here a missing
    # renderer is a fault (no GUI session, say), not a reason to skip.
    "$WMB_ROOT/tests/regress/helpers/needs-opengl" /usr/bin/true ||
        die "WMB_REGRESS_GL=only, but this Mac (or session) offers no accelerated OpenGL"
fi
log "regress: $BUILD_ID ($FLAVOUR $VERSION), logs in $LOG"
log "regress: making a prefix"
/usr/bin/perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 600 "$T/bin/wine" wineboot -u > "$LOG/wineboot.log" 2>&1 ||
    die "wineboot failed or timed out (see $LOG/wineboot.log)"
stop_wine

passed=() skipped=() failed=()
for src in "$WMB_ROOT"/tests/regress/*.c "$WMB_ROOT"/tests/regress/*.sh; do
    [[ -f $src ]] || continue
    name="$(basename "$src")"; kind="${name##*.}"; name="${name%.*}"
    [[ -z ${WMB_REGRESS_ONLY:-} || $name == "$WMB_REGRESS_ONLY" ]] || continue
    read -r -a archs <<< "$(header "$src" Arch)"
    [[ ${#archs[@]} -gt 0 ]] || archs=(i686)
    [[ $kind == c ]] || archs=(sh)
    timeout="$(header "$src" Timeout)"; timeout="${timeout:-60}"
    read -r -a libs <<< "$(header "$src" Libs)"
    read -r -a guards <<< "$(header "$src" Guards)"
    read -r -a versions <<< "$(header "$src" Versions)"
    read -r -a envs <<< "$(header "$src" Env)"
    read -r -a wrapper <<< "$(header "$src" Wrapper)"
    read -r -a screenshot <<< "$(header "$src" Screenshot)"
    read -r -a platforms <<< "$(header "$src" Platforms)"
    read -r -a needs <<< "$(header "$src" Needs)"
    want_log="$(header "$src" Log)"

    if [[ -z ${WMB_REGRESS_ALL:-} ]] && { ! guarded ${guards[@]+"${guards[@]}"} || ! matches "$VERSION" ${versions[@]+"${versions[@]}"}; }; then
        continue  # not meant for this build; not worth a line
    fi
    # Platforms: the builds it's for (x86_64 for a Rosetta test); Needs: the
    # components it needs the build to bundle. Neither is skipped by
    # WMB_REGRESS_ALL: the test can't run without them.
    if ! matches "$WMB_ARCH" ${platforms[@]+"${platforms[@]}"}; then
        continue
    fi
    missing=""
    for n in ${needs[@]+"${needs[@]}"}; do
        [[ $EXPECTED == *" $n: "* ]] || missing+=" $n"
    done
    if [[ -n $missing ]]; then
        [[ -z ${WMB_REGRESS_ONLY:-} ]] || log "regress: $name: skipped (the build doesn't bundle$missing)"
        continue
    fi
    if [[ ${WMB_REGRESS_GL:-} == only && ${wrapper[0]:-} != needs-opengl && ${wrapper[0]:-} != needs-real-gpu ]]; then
        continue
    fi
    if [[ ${#screenshot[@]} -gt 0 && -n ${WMB_REGRESS_NO_SCREEN:-} ]]; then
        log "regress: $name: skipped (takes over the screen; WMB_REGRESS_NO_SCREEN is set)"
        skipped+=("$name"); continue
    fi
    # Whether this process may take screenshots at all, asked once: a job
    # whose responsible process lacks the Screen Recording permission (CI's
    # GUI-session jobs run under gui-helper) gets nothing from screencapture.
    if [[ ${#screenshot[@]} -gt 0 && -z ${screen_ok:-} ]]; then
        if screencapture -x "$LOG/screen-probe.png" 2> "$LOG/screen-probe.log" && [[ -s $LOG/screen-probe.png ]]; then
            screen_ok=yes
        else
            screen_ok=no
            warn "regress: screencapture doesn't work here (no Screen Recording permission?): $(head -c 200 "$LOG/screen-probe.log")"
        fi
        rm -f "$LOG/screen-probe.png"
    fi
    if [[ ${#screenshot[@]} -gt 0 && $screen_ok == no ]]; then
        log "regress: $name: skipped (takes a screenshot, and screencapture doesn't work here)"
        skipped+=("$name"); continue
    fi

    runnable=()
    for arch in "${archs[@]}"; do
        if [[ $arch == sh || $RUNS == *" $arch "* ]]; then runnable+=("$arch"); fi
    done
    if [[ ${#runnable[@]} -eq 0 ]]; then
        log "regress: $name: skipped (${archs[*]} programs; this build runs:$RUNS)"
        skipped+=("$name"); continue
    fi
    archs=("${runnable[@]}")
    for arch in "${archs[@]}"; do
        id="$name" base="$name"
        [[ ${#archs[@]} -eq 1 ]] || id="$name ($arch)" base="$name-$arch"
        out="$LOG/$base.log"
        if [[ $kind == sh ]]; then
            mkdir -p "$LOG/$base"
            cmd=(/usr/bin/env T="$T" WINE="$T/bin/wine" OUT="$LOG/$base" /bin/bash "$src")
        else
            exe="$LOG/$base.exe"
            if ! "$(compiler "$arch")" -O2 -o "$exe" "$src" ${libs[@]+"${libs[@]}"} > "$LOG/$base.compile.log" 2>&1; then
                cat "$LOG/$base.compile.log" >&2
                log "regress: $id: FAILED (didn't compile)"
                failed+=("$id"); continue
            fi
            cmd=("$T/bin/wine" "$exe")
            if [[ ${#wrapper[@]} -gt 0 ]]; then
                cmd=("$WMB_ROOT/tests/regress/helpers/${wrapper[0]}" "${wrapper[@]:1}" "${cmd[@]}")
            fi
        fi
        [[ ${#envs[@]} -eq 0 ]] || cmd=(/usr/bin/env "${envs[@]}" "${cmd[@]}")
        timed=(/usr/bin/perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$timeout" "${cmd[@]}")

        rc=0
        if [[ ${#screenshot[@]} -eq 0 ]]; then
            "${timed[@]}" > "$out" 2>&1 || rc=$?
        else
            "${timed[@]}" > "$out" 2>&1 &
            pid=$!
            for ((i = 0; i < timeout * 2; i++)); do
                grep -a -q "^$name: SCREENSHOT" "$out" 2>/dev/null && break
                kill -0 "$pid" 2>/dev/null || break
                sleep 0.5
            done
            if grep -a -q "^$name: SCREENSHOT" "$out"; then
                screencapture -x "$LOG/$base.png" 2>> "$out" || echo "$name: screencapture failed" >> "$out"
            fi
            wait "$pid" || rc=$?
            if [[ $rc -eq 0 ]]; then
                if [[ ! -s "$LOG/$base.png" ]]; then
                    echo "$name: no screenshot was taken" >> "$out"; rc=1
                else
                    /usr/bin/python3 -I "$WMB_ROOT/tests/regress/screenshot.py" "$LOG/$base.png" "$out" "${screenshot[@]}" > "$LOG/$base.judged" 2>&1 || rc=$?
                    cat "$LOG/$base.judged" >> "$out"
                fi
            fi
        fi
        stop_wine
        if [[ $rc -eq 0 && -n $want_log ]] && ! grep -a -q -E "$want_log" "$out"; then
            echo "$name: the output has no line matching /$want_log/" >> "$out"; rc=1
        fi

        grep -a -E "^($name|screenshot):" "$out" | sed 's/^/  /' >&2 || true
        case $rc in
            0)   log "regress: $id: passed"; passed+=("$id") ;;
            77)  log "regress: $id: skipped"; skipped+=("$id") ;;
            142) log "regress: $id: FAILED (hung; still running after ${timeout}s, see $out)"; failed+=("$id") ;;
            *)   log "regress: $id: FAILED (exit code $rc, see $out)"; failed+=("$id") ;;
        esac
    done
done

log "regress: ${#passed[@]} passed, ${#skipped[@]} skipped, ${#failed[@]} failed${failed[*]+: $(IFS=,; echo "${failed[*]}" | sed "s/,/, /g")}"
# For build/tests.py: the release's <build ID>.tests.json.
/usr/bin/python3 -I -c 'import json, sys
groups, cur = {"passed": [], "skipped": [], "failed": []}, None
for a in sys.argv[2:]:
    if a in ("--passed", "--skipped", "--failed"):
        cur = a[2:]
    else:
        groups[cur].append(a)
groups["opengl_only"] = sys.argv[1] == "only"
print(json.dumps(groups, indent=2))' "${WMB_REGRESS_GL:-}" --passed ${passed[@]+"${passed[@]}"} \
    --skipped ${skipped[@]+"${skipped[@]}"} --failed ${failed[@]+"${failed[@]}"} > "$LOG/results.json"
# A build's own full run (not --tree, one test, or only the OpenGL tests)
# also writes the release file <build ID>.tests.json, with smoke.sh's results.
if [[ -n ${W:-} && -z ${WMB_REGRESS_ONLY:-} && -z ${WMB_REGRESS_GL:-} && -f "$W/smoke/results.json" ]]; then
    /usr/bin/python3 -I "$WMB_ROOT/build/tests.py" write "$W" "$BUILD_ID" "$WMB_OUT_DIR"
fi
[[ ${#failed[@]} -eq 0 ]] || exit 1
rm -rf "$WINEPREFIX"
