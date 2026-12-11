#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# vm.sh [--keep] <wmb command...>
#
# Runs a wmb command (toolchain, build, ...) inside a fresh clone of the
# toolchain's pinned Tart image, then deletes the clone. Needs Apple silicon
# and Tart (https://tart.run).
#
#   ./wmb vm toolchain 20261111 --archive
#   ./wmb vm build wine 11.21
#   ./wmb vm quick macfixes 11.22
#
# `quick` runs in a VM that is kept between quick builds (wmb-quick-<toolchain
# id>), shut down in between, so it can reuse the source trees it compiled
# before. Delete it with `tart delete` to start again from nothing. Its
# builds aren't for release: the VM isn't fresh. WMB_TESTS is passed in.
#
# Shared with the VM (WMB_VM_SHARE, default ./vm-share):
#   repo/   a copy of this checkout, refreshed on every run (and copied into
#           the VM, not used from the share)
#   cache/  downloads (by sha256), kept between runs
#   out/    finished artifacts, including toolchain archives
#   logs/   one log per run
#
# With WMB_VM_CCACHE=1 the compiler cache (build/compile.sh) lives on
# ccache.img in the share: an APFS disk image attached to the VM as a second
# disk, so it outlives the VM. Not a folder on the share: virtiofs can serve
# a file's old contents after it changes, and the cache once returned the
# wrong object from there. One VM at a time can use it
# (ccache.lock); a second runs without it.
#
# The build itself runs on the VM's own disk, which is faster than the share.
#
# arm64 (WMB_ARCH=arm64, a toolchain with TOOLCHAIN_ARCH=arm64): the image is
# macOS 27, so this Mac must run macOS 27 too. The guest has no keychain, so
# it can't give wine.app the Developer ID signature it needs to launch: the
# guest's sign.sh leaves wine.app as a tar file in sign/<run>/ on the share,
# this script signs it with WMB_LOADER_IDENTITY (required for builds) and
# answers with a new file (a new name, since virtiofs can serve a replaced
# file's old contents), and the guest carries on with smoke and regress.
#
# After a successful build or quick build, the OpenGL regression tests run
# on this Mac itself (build/hostgl.sh), since the VM has no accelerated
# OpenGL.
#
# Environment: TART_HOME (where Tart keeps images), WMB_VM_CPUS,
# WMB_VM_MEMORY_MB, WMB_BUILD_NUMBER (passed into the VM; default 0),
# WMB_VM_CCACHE, WMB_VM_CCACHE_GB (the disk image's size; default 40),
# WMB_VM_HOST_GL (0 skips the host OpenGL tests).

source "$(dirname "$0")/lib.sh"

KEEP=0
if [[ "${1:-}" == "--keep" ]]; then KEEP=1; shift; fi
[[ $# -ge 1 ]] || die "usage: vm.sh [--keep] <wmb command...>"

# Which image: the toolchain's.
QUICK=0
case "$1" in
    toolchain) tc_id="${2:?toolchain id}" ;;
    quick)
        QUICK=1
        # Chosen here, so the host knows the build's name.
        WMB_QUICK="${WMB_QUICK:-$(date -u +%Y%m%dT%H%M%S)}"
        export WMB_QUICK
        load_build_inputs "${2:?flavour}" "${3:?version}"
        tc_id="$TOOLCHAIN" ;;
    build|compile|components|package|smoke|regress|manifest|archive)
        load_build_inputs "${2:?flavour}" "${3:?version}"
        tc_id="$TOOLCHAIN" ;;
    *) die "vm: don't know which image '$1' needs" ;;
esac
load_toolchain "$tc_id"
# arm64 (WMB_ARCH=arm64): the arm64 toolchain's image is macOS 27, which
# needs a macOS 27 host. The guest can't sign wine.app with the Developer
# ID (no keychain), so this script signs it for the guest
# (serve_sign_requests below), with WMB_LOADER_IDENTITY from this Mac's
# login keychain: check now that it can.
ARM64=0
if [[ ${TOOLCHAIN_ARCH:-x86_64} == arm64 ]]; then
    ARM64=1
    (( $(sw_vers -productVersion | cut -d. -f1) >= 27 )) ||
        die "vm: arm64 VMs run macOS 27, which needs macOS 27 on this Mac"
    if [[ $1 != toolchain ]]; then
        [[ -n ${WMB_LOADER_IDENTITY:-} ]] ||
            die "vm: arm64 builds need WMB_LOADER_IDENTITY, to sign the guest's wine.app"
        WMB_LANE= check_loader_signing
    fi
fi

command -v tart >/dev/null || die "tart isn't installed (brew install openai/tools/tart)"
# A process launchd started (a runner run as a LaunchAgent) can't read a
# removable volume without Full Disk Access: say so rather than fail later.
for d in "${TART_HOME:-$HOME/.tart}" "${WMB_VM_SHARE:-}"; do
    [[ -n $d && -d $d ]] || continue
    ls "$d" >/dev/null 2>&1 ||
        die "vm: can't read $d (macOS blocks removable volumes for processes launchd started, unless they have Full Disk Access)"
done
# A build VM's disk grows by the whole build, and the ccache disk image
# (WMB_VM_CCACHE_GB) by up to its size; the kept quick VM grows by about
# 8 GB per new version.
if [[ $QUICK -eq 1 ]]; then require_free_gb "${TART_HOME:-$HOME/.tart}" 15 "a VM quick build"
else require_free_gb "${TART_HOME:-$HOME/.tart}" 50 "a VM build"; fi
SHARE="${WMB_VM_SHARE:-$WMB_ROOT/vm-share}"
mkdir -p "$SHARE/repo" "$SHARE/cache" "$SHARE/out" "$SHARE/logs"
rsync -a --delete --exclude /vm-share --exclude /work --exclude /out --exclude /.cache \
    "$WMB_ROOT/" "$SHARE/repo/"

# RUN names this run's files in logs/.
if [[ $QUICK -eq 1 ]]; then
    VM="wmb-quick-$tc_id"
    RUN="$VM-$WMB_QUICK"
else
    VM="wmb-$(date +%Y%m%d-%H%M%S)-$$"
    RUN="$VM"
fi
LOG="$SHARE/logs/$RUN.log"
CPUS="${WMB_VM_CPUS:-$(( $(sysctl -n hw.ncpu) - 2 ))}"
MEM="${WMB_VM_MEMORY_MB:-$(( $(sysctl -n hw.memsize) / 1048576 * 2 / 3 ))}"

# --- Compiler cache disk -------------------------------------------------------
CCACHE_IMG=""
CCACHE_LOCK="$SHARE/ccache.lock"
CCACHE_VOLUME="wmb-ccache"
take_ccache_lock() {
    if mkdir "$CCACHE_LOCK" 2>/dev/null; then echo $$ > "$CCACHE_LOCK/pid"; return 0; fi
    # A lock whose owner has gone (a killed run) is stale.
    local owner; owner="$(cat "$CCACHE_LOCK/pid" 2>/dev/null || true)"
    if [[ -n "$owner" ]] && ! kill -0 "$owner" 2>/dev/null; then
        echo $$ > "$CCACHE_LOCK/pid"; return 0
    fi
    return 1
}
# limit <seconds> <command…>: run it, killed after that long (perl, as
# macOS has no timeout command).
limit() { perl -e 'alarm shift; exec @ARGV or die "$ARGV[0]: $!\n"' "$@"; }
make_ccache_image() {
    local img="$1" dev
    log "Creating $img (${WMB_VM_CCACHE_GB:-40} GB, sparse, APFS volume $CCACHE_VOLUME)"
    dd if=/dev/zero of="$img.new" bs=1 count=0 seek="${WMB_VM_CCACHE_GB:-40}g" 2>/dev/null
    # A disk the Mac's disk service never finishes with blocks every attach
    # on the Mac (AGENTS.md, Tart build VMs), so each step has a time limit
    # (a long one: killing an attach part-way through leaves it orphaned),
    # and the image is always detached.
    dev="$(limit 600 hdiutil attach -imagekey diskimage-class=CRawDiskImage -nomount "$img.new" | awk 'NR==1 {print $1}')"
    [[ "$dev" == /dev/disk* ]] || die "couldn't attach $img.new (look for it in hdiutil info)"
    if ! limit 600 diskutil eraseDisk APFS "$CCACHE_VOLUME" GPT "$dev" >/dev/null; then
        limit 600 hdiutil detach "$dev" >/dev/null || warn "hdiutil detach $dev didn't finish"
        die "couldn't format $img.new as APFS"
    fi
    limit 600 hdiutil detach "$dev" >/dev/null ||
        die "hdiutil detach $dev didn't finish: check hdiutil info before attaching anything else"
    mv "$img.new" "$img"
}
# (Not for quick builds: they reuse their compiled tree instead.)
if [[ "${WMB_VM_CCACHE:-0}" == 1 && $QUICK -eq 0 ]]; then
    if take_ccache_lock; then
        CCACHE_IMG="$SHARE/ccache.img"
        [[ -f "$CCACHE_IMG" ]] || make_ccache_image "$CCACHE_IMG"
    else
        log "The ccache disk is in use by another VM ($CCACHE_LOCK); building without it"
    fi
fi

cleanup() {
    # `tart stop` cuts the power, losing writes the guest hasn't flushed,
    # which makes a kept VM misleading to debug. Flush and shut down first.
    tart exec "$VM" /bin/sync >/dev/null 2>&1 || true
    tart exec "$VM" sudo shutdown -h now >/dev/null 2>&1 || true
    for _ in $(seq 30); do vm_running || break; sleep 2; done
    tart stop "$VM" >/dev/null 2>&1 || true
    if [[ -n "$CCACHE_IMG" ]]; then rm -rf "$CCACHE_LOCK"; fi
    rm -rf "$SIGN_DIR"
    if [[ $QUICK -eq 1 ]]; then
        log "Shut down $VM, kept for the next quick build"
    elif [[ $KEEP -eq 1 ]]; then
        log "Kept VM $VM (tart run $VM; tart delete $VM when done)"
    else
        tart delete "$VM" >/dev/null 2>&1 || true
    fi
}
# serve_sign_requests: sign each wine.app the guest has handed over
# (sign.sh's host_sign_loader) as sign.sh signs it outside a VM, and
# answer under a new name.
SIGN_DIR="$SHARE/sign/$RUN"
[[ $ARM64 -eq 0 ]] || mkdir -p "$SIGN_DIR"
serve_sign_requests() {
    local req base t
    for req in "$SIGN_DIR"/*.req.tar; do
        [[ -f $req ]] || continue
        base="${req%.req.tar}"
        [[ -f $base.signed.tar || -f $base.failed ]] && continue
        t="$(mktemp -d)"
        if tar -xf "$req" -C "$t" &&
            codesign --force --sign "$WMB_LOADER_IDENTITY" --identifier au.gare.callum.wine \
                --entitlements "$WMB_ROOT/build/entitlements-loader.plist" "$t/wine.app" 2> "$t/err" &&
            (cd "$t" && COPYFILE_DISABLE=1 tar -cf "$base.signed.part" wine.app); then
            mv "$base.signed.part" "$base.signed.tar"
            log "Signed the guest's wine.app with $WMB_LOADER_IDENTITY"
        else
            cat "$t/err" > "$base.failed" 2>/dev/null || echo "couldn't sign it" > "$base.failed"
            warn "couldn't sign the guest's wine.app: $(cat "$base.failed")"
        fi
        rm -rf "$t"
    done
}
# Not `tart list` or `tart get`: for an ASIF disk image (the macOS 27
# images) they run `diskutil image info`, which once wedged the Mac's disk
# image service (see AGENTS.md, Tart build VMs).
vm_running() { pgrep -qf "tart run ${VM}( |\$)"; }
# Nor Tart's automatic pruning, which `tart clone` starts when space is
# short and which sizes every cached image the same way. Free space is
# checked above (require_free_gb).
export TART_NO_AUTO_PRUNE=1

if [[ $QUICK -eq 1 && -d "${TART_HOME:-$HOME/.tart}/vms/$VM" ]]; then
    # A run that just ended may still be shutting it down.
    for _ in $(seq 24); do vm_running || break; sleep 5; done
    vm_running && die "$VM is running: another quick build is using it"
    log "Starting $VM, kept from earlier quick builds ($CPUS CPUs, $MEM MB)"
else
    log "Cloning $TART_IMAGE as $VM ($CPUS CPUs, $MEM MB)"
    tart clone "$TART_IMAGE" "$VM"
fi
trap cleanup EXIT
tart set "$VM" --cpu "$CPUS" --memory "$MEM"
tart run "$VM" --no-graphics --dir="wmb:$SHARE" ${CCACHE_IMG:+--disk="$CCACHE_IMG"} > "$SHARE/logs/$RUN.tart.log" 2>&1 &
tart ip "$VM" --wait 300 >/dev/null || die "VM didn't come up"
# The guest agent starts a moment after networking.
for _ in $(seq 60); do tart exec "$VM" true 2>/dev/null && break; sleep 2; done

GUEST_SHARE="/Volumes/My Shared Files/wmb"
args="$(printf ' %q' "$@")"
log "Running in $VM: wmb$args (log: $LOG)"
# Copy the checkout into the VM over the exec channel. Not via the share:
# virtiofs in the guest can keep serving a file's old contents after the
# host replaces it.
(cd "$SHARE/repo" && COPYFILE_DISABLE=1 tar -cf - .) |
    tart exec -i "$VM" /bin/bash -c 'rm -rf "$HOME/wmb" && mkdir "$HOME/wmb" && tar -xf - -C "$HOME/wmb"'
# Run detached inside the VM, writing the log and exit code to the share.
# A long `tart exec` can drop ("Transport became inactive") during a step
# that prints nothing for a while, which would kill the build; the host
# follows the log file instead.
EXIT_FILE="$SHARE/logs/$RUN.exit"
JOB="$SHARE/logs/$RUN.job.sh"
rm -f "$EXIT_FILE"; : > "$LOG"
{
    echo '#!/bin/bash'
    echo 'set -uo pipefail'
    printf 'exec > %q 2>&1 < /dev/null\n' "$GUEST_SHARE/logs/$RUN.log"
    echo '('
    echo '    set -euo pipefail'
    echo '    cd "$HOME/wmb"'
    printf '    export WMB_CACHE_DIR=%q WMB_OUT_DIR=%q WMB_WORK_DIR="$HOME/work"\n' "$GUEST_SHARE/cache" "$GUEST_SHARE/out"
    printf '    export WMB_LANE=tart GITHUB_ACTIONS=%q WMB_BUILD_NUMBER=%q\n' "${GITHUB_ACTIONS:-}" "${WMB_BUILD_NUMBER:-0}"
    # wineboot looks up the Mac's own name (dnsapi's get_hostinfo). The
    # image's name ends in .local, so the lookup goes to mDNS, and from
    # wine.app (arm64) that raises macOS's Local Network prompt, which
    # nobody answers in a VM: every new Wine session then waits on it for
    # a minute or more. Listing the .local name in /etc/hosts doesn't stop
    # it; a name outside .local that /etc/hosts answers does.
    # WMB_VM_KEEP_HOSTNAME=1 keeps the .local name, to test that lookup.
    [[ -n ${WMB_VM_KEEP_HOSTNAME:-} ]] || echo '    { sudo -n scutil --set HostName wmb-vm && printf "127.0.0.1 wmb-vm\n::1 wmb-vm\n" | sudo -n tee -a /etc/hosts > /dev/null; } || echo "Could not rename the VM wmb-vm: Wine may wait on the Local Network prompt"'
    if [[ $ARM64 -eq 1 ]]; then
        printf '    export WMB_ARCH=arm64 WMB_UNLISTED_PLATFORM=%q WMB_VM_SIGN_DIR=%q\n' "${WMB_UNLISTED_PLATFORM:-}" "$GUEST_SHARE/sign/$RUN"
    fi
    if [[ $QUICK -eq 1 ]]; then
        printf '    export WMB_QUICK=%q WMB_TESTS=%q\n' "$WMB_QUICK" "${WMB_TESTS:-}"
    fi
    if [[ -n "$CCACHE_IMG" ]]; then
        # macOS mounts the attached disk's volume by itself; its root
        # belongs to root.
        printf '    v=/Volumes/%q\n' "$CCACHE_VOLUME"
        echo '    for _ in $(seq 30); do [[ -d "$v" ]] && break; sleep 2; done'
        echo '    if [[ -d "$v" ]] && sudo -n chown "$(id -un)" "$v"; then export WMB_CCACHE_DIR="$v/ccache"'
        echo '    else echo "The ccache disk did not mount; building without it"; fi'
    fi
    if [[ "$1" != toolchain ]]; then printf '    ./wmb toolchain %q\n' "$tc_id"; fi
    echo "    ./wmb$args"
    echo ')'
    printf 'echo $? > %q\n' "$GUEST_SHARE/logs/$RUN.exit"
} > "$JOB"
tart exec "$VM" /bin/bash -c "nohup /bin/bash '$GUEST_SHARE/logs/$RUN.job.sh' > /dev/null 2>&1 < /dev/null &"

tail -n +1 -F "$LOG" &
TAIL_PID=$!
until [[ -s "$EXIT_FILE" ]]; do
    vm_running || { kill $TAIL_PID; die "VM $VM stopped unexpectedly"; }
    if [[ $ARM64 -eq 1 ]]; then serve_sign_requests; sleep 2; else sleep 10; fi
done
sleep 2; kill $TAIL_PID 2>/dev/null || true
status="$(cat "$EXIT_FILE")"
[[ "$status" == 0 ]] || die "wmb$args failed in $VM (exit $status); log: $LOG"
log "Done: wmb$args"

# The VM has no accelerated OpenGL, so the OpenGL tests run here, on the
# host, once the VM is down (build/hostgl.sh). WMB_VM_HOST_GL=0 skips them.
if [[ ( $1 == build || $1 == quick ) && ${WMB_VM_HOST_GL:-1} == 1 ]]; then
    trap - EXIT
    cleanup
    WMB_CACHE_DIR="$SHARE/cache" "$WMB_ROOT/build/hostgl.sh" "$SHARE/out/$BUILD_ID.tar.xz"
fi
