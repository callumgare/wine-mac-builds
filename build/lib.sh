# shellcheck shell=bash
# SPDX-License-Identifier: LGPL-2.1-or-later
# Shared helpers for the build scripts. Sourced, never run directly.

set -euo pipefail

WMB_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Where toolchains live. MacPorts installs aren't relocatable, so this path is
# part of a toolchain's identity; only change it for throwaway experiments.
WMB_TOOLCHAINS_DIR="${WMB_TOOLCHAINS_DIR:-/opt/wmb/toolchains}"
# Downloads, keyed by sha256, shared between builds.
WMB_CACHE_DIR="${WMB_CACHE_DIR:-$WMB_ROOT/.cache}"
# Scratch space for source trees and staging.
WMB_WORK_DIR="${WMB_WORK_DIR:-$WMB_ROOT/work}"
# Finished artifacts.
WMB_OUT_DIR="${WMB_OUT_DIR:-$WMB_ROOT/out}"

log()  { printf '\033[1m==> %s\033[0m \033[2m(%s)\033[0m\n' "$*" "$(date +%H:%M:%S)" >&2; }
warn() { printf '\033[33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# Fold the CI log into sections; plain output locally.
group_start() { if [[ -n "${GITHUB_ACTIONS:-}" ]]; then echo "::group::$*"; else log "$*"; fi; }
group_end()   { if [[ -n "${GITHUB_ACTIONS:-}" ]]; then echo "::endgroup::"; fi; }

# A PATH with nothing from Homebrew, MacPorts or the user: only the OS, Xcode
# and (when given) a toolchain.
clean_path() {
    local p="/usr/bin:/bin:/usr/sbin:/sbin"
    if [[ $# -gt 0 ]]; then p="$1/bin:$1/sbin:$p"; fi
    echo "$p"
}

sha256_of() { shasum -a 256 "$1" | cut -d' ' -f1; }

# The identity a build's Mach-O files are signed with (build/sign.sh):
# WMB_SIGN_IDENTITY, a Developer ID Application identity in the keychain
# ("Developer ID Application: Name (TEAMID)"), or - for ad hoc. Quick builds
# and builds in a VM are always ad hoc: they're never released, and a VM has
# no keychain with the identity.
sign_identity() {
    if [[ -n ${WMB_SIGN_IDENTITY:-} && -z ${WMB_QUICK:-} && ${WMB_LANE:-} != tart ]]; then
        echo "$WMB_SIGN_IDENTITY"
    else
        echo -
    fi
}
# The identity's team ID, or nothing for ad hoc.
sign_team() { sed -nE 's/.*\(([A-Z0-9]{10})\)$/\1/p' <<<"$(sign_identity)"; }

# notary_auth: notarytool's arguments for the credentials, a profile
# (WMB_NOTARY_PROFILE, default notary, shared with other projects) saved with `notarytool
# store-credentials <profile> ... --keychain <login keychain>`. Without
# --keychain, notarytool keeps it in the data-protection keychain, which
# macOS closes while the screen is locked ("No Keychain password item
# found"); the login keychain stays open.
notary_auth() {
    printf '%s\n' --keychain-profile "${WMB_NOTARY_PROFILE:-notary}" \
        --keychain "${WMB_NOTARY_KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"
}

# check_loader_signing: an arm64 build that isn't Developer ID signed
# (quick, VM, local) signs only its loader, wine.app, with
# WMB_LOADER_IDENTITY (sign.sh), since macOS won't launch it ad hoc. Check
# now that codesign can use that identity; without one, warn that the build
# won't run. A VM has no keychain: the host signs its wine.app (vm.sh,
# sign.sh's host_sign_loader), and checks the identity before it starts.
# check_cert_expiry <identity>: fail if the identity's certificate has
# expired, warn in its last 60 days. (A renewed certificate also needs a new
# build/wine-arm64.provisionprofile: the profile names the certificate.)
check_cert_expiry() {
    local pem end
    pem="$(security find-certificate -c "$1" -p 2>/dev/null)" || return 0   # codesign says why
    end="$(/usr/bin/openssl x509 -enddate -noout <<<"$pem" | sed 's/^notAfter=//')"
    /usr/bin/openssl x509 -checkend 0 -noout <<<"$pem" >/dev/null ||
        die "the certificate of $1 expired $end"
    /usr/bin/openssl x509 -checkend $((60 * 86400)) -noout <<<"$pem" >/dev/null ||
        warn "the certificate of $1 expires $end; renew it, and make a new build/wine-arm64.provisionprofile for it"
}

check_loader_signing() {
    local t
    [[ ${WMB_ARCH:-x86_64} == arm64 && "$(sign_identity)" == - ]] || return 0
    if [[ ${WMB_LANE:-} == tart || -z ${WMB_LOADER_IDENTITY:-} ]]; then
        [[ ${WMB_LANE:-} == tart ]] ||
            warn "WMB_LOADER_IDENTITY isn't set: this arm64 build's wine.app will be ad hoc, and macOS won't launch it"
        return 0
    fi
    check_cert_expiry "$WMB_LOADER_IDENTITY"
    t="$(mktemp -d)"
    cp /usr/bin/true "$t/probe"
    codesign --force --sign "$WMB_LOADER_IDENTITY" "$t/probe" > "$t/out" 2>&1 ||
        { cat "$t/out" >&2; rm -rf "$t"; die "can't sign with WMB_LOADER_IDENTITY ($WMB_LOADER_IDENTITY); is the login keychain unlocked? from SSH it isn't"; }
    rm -rf "$t"
}

# check_signing: with a Developer ID, fail now rather than after the
# compile when the identity, the timestamp server or the notary credentials
# can't be used: from SSH, for one, the login keychain is locked.
check_signing() {
    local id t
    id="$(sign_identity)"
    [[ $id != - ]] || return 0
    [[ -n "$(sign_team)" ]] || die "WMB_SIGN_IDENTITY ($id) names no team ID"
    check_cert_expiry "$id"
    t="$(mktemp -d)"
    cp /usr/bin/true "$t/probe"
    codesign --force --sign "$id" --options runtime --timestamp "$t/probe" > "$t/out" 2>&1 ||
        { cat "$t/out" >&2; rm -rf "$t"; die "can't sign with $id (is the login keychain unlocked? from SSH it isn't)"; }
    rm -rf "$t"
    local auth=()
    while IFS= read -r a; do auth+=("$a"); done < <(notary_auth)
    xcrun notarytool history "${auth[@]}" > /dev/null 2> "$HOME/.wmb-notary-check.err" ||
        { head -3 "$HOME/.wmb-notary-check.err" >&2; die "notarytool can't use its credentials (${auth[*]})"; }
    rm -f "$HOME/.wmb-notary-check.err"
    log "signing as $id; notarytool's credentials work (${auth[*]})"
}

# free_gb <dir>: the space available on the volume holding <dir>, in GB
# (10^9 bytes), as Finder shows it: the volume's capacity for "important
# usage", which counts purgeable space (update snapshots, caches) that macOS
# frees when it's needed. df's figure, without it, if that can't be read.
free_gb() {
    local b
    b="$(osascript -l JavaScript - "$1" 2>/dev/null <<'EOF'
ObjC.import("Foundation");
function run(argv) {
    var v = Ref();
    $.NSURL.fileURLWithPath(argv[0]).getResourceValueForKeyError(
        v, $.NSURLVolumeAvailableCapacityForImportantUsageKey, null);
    return v[0] ? String(v[0].js) : "";
}
EOF
)" || b=""
    if [[ $b =~ ^[0-9]+$ ]]; then echo $(( b / 1000000000 ))
    else df -k "$1" | awk 'NR == 2 { print int($4 * 1024 / 1e9) }'; fi
}

# require_free_gb <dir> <GB> <what>: stop before starting <what> unless the
# volume holding <dir> (or its nearest existing parent) has <GB> GB free
# (free_gb), so a full disk fails a build at the start rather than an hour
# in. WMB_MIN_FREE_GB overrides <GB>; 0 skips the check.
require_free_gb() {
    local dir="$1" need="${WMB_MIN_FREE_GB:-$2}" what="$3" free
    [[ $need -gt 0 ]] || return 0
    while [[ ! -d $dir ]]; do dir="$(dirname "$dir")"; done
    free="$(free_gb "$dir")"
    [[ $free -ge $need ]] ||
        die "only $free GB free on the volume holding $dir; $what needs $need GB (WMB_MIN_FREE_GB overrides)"
    log "$free GB free on the volume holding $dir ($what needs $need)"
}

# fetch <url> <sha256> -> prints the path of the verified file in the cache.
# Every download in a build goes through here, so nothing unpinned gets in.
fetch() {
    local url="$1" sha="$2"
    download_verified "$sha" "$(basename "${url%%\?*}")" "$url" "$url"
}

# fetch_ghcr_blob <owner/repository> <sha256> <file name> -> as fetch, for a
# file pushed to GitHub's container registry as an OCI artifact layer. A
# layer's digest is the sha256 of the file itself, so the pinned sha256 is
# also its address. Public packages need only an anonymous token.
fetch_ghcr_blob() {
    local repo="$1" sha="$2" name="$3" token
    [[ ${#sha} -eq 64 ]] || die "fetch_ghcr_blob: no valid sha256 pinned for ghcr.io/$repo ($name)"
    if [[ ! -f "$WMB_CACHE_DIR/$sha/$name" ]]; then
        token="$(curl --fail --silent --show-error --retry 3 \
            "https://ghcr.io/token?scope=repository:$repo:pull" |
            sed -n 's/.*"token":"\([^"]*\)".*/\1/p')"
        [[ -n "$token" ]] || die "ghcr.io gave no pull token for $repo (is the package public?)"
    fi
    # curl drops the Authorization header on the redirect to the blob
    # storage host, which takes a signed URL instead.
    download_verified "$sha" "$name" "ghcr.io/$repo@sha256:$sha ($name)" \
        --header "Authorization: Bearer ${token:-}" "https://ghcr.io/v2/$repo/blobs/sha256:$sha"
}

# download_verified <sha256> <file name> <label> <curl args...>: the shared
# part of fetch and fetch_ghcr_blob.
download_verified() {
    local sha="$1" name="$2" label="$3" dest tmp got; shift 3
    [[ ${#sha} -eq 64 ]] || die "fetch: no valid sha256 pinned for $label"
    dest="$WMB_CACHE_DIR/$sha/$name"
    if [[ -f "$dest" ]]; then
        echo "$dest"
        return
    fi
    mkdir -p "$(dirname "$dest")"
    tmp="$dest.part"
    log "Downloading $label"
    # Large files from slow servers can break off mid-stream (curl 92, an
    # HTTP/2 stream reset: gstreamer.freedesktop.org, 2026-12-04), which
    # curl's --retry alone doesn't retry. Retry any error, resuming the
    # partial file; the sha256 check below catches a bad join.
    local try=1
    rm -f "$tmp"
    until curl --fail --location --silent --show-error --retry 3 --retry-all-errors \
            --continue-at - --output "$tmp" "$@"; do
        [[ $try -lt 5 ]] || { rm -f "$tmp"; die "couldn't download $label"; }
        warn "download of $label broke off; resuming (attempt $((try + 1)) of 5)"
        try=$((try + 1)); sleep 5
    done
    got="$(sha256_of "$tmp")"
    if [[ "$got" != "$sha" ]]; then
        rm -f "$tmp"
        die "sha256 mismatch for $label: expected $sha, got $got"
    fi
    mv "$tmp" "$dest"
    echo "$dest"
}

# git_checkout <repo url> <commit sha> <dest> [<submodule path>...]: a
# commit id is a content hash, so pinning by commit is as strong as pinning
# a tarball by sha256. The submodules named are checked out at the commits
# that commit records, which pins them as strongly.
git_checkout() {
    local url="$1" commit="$2" dest="$3"; shift 3
    [[ ${#commit} -eq 40 ]] || die "git_checkout: pin a full 40-character commit for $url"
    if [[ -d "$dest/.git" ]] && [[ "$(git -C "$dest" rev-parse HEAD)" == "$commit" ]] &&
        { [[ $# -eq 0 ]] || ! git -C "$dest" submodule status -- "$@" | grep -q '^[-+U]'; }; then
        return
    fi
    rm -rf "$dest"
    mkdir -p "$dest"
    git -C "$dest" init --quiet
    git -C "$dest" fetch --quiet --depth 1 "$url" "$commit"
    git -C "$dest" -c advice.detachedHead=false checkout --quiet FETCH_HEAD
    [[ "$(git -C "$dest" rev-parse HEAD)" == "$commit" ]] || die "checkout of $url isn't $commit"
    if [[ $# -gt 0 ]]; then
        git -C "$dest" submodule --quiet update --init --depth 1 -- "$@" ||
            die "couldn't check out $url's submodules $*"
        ! git -C "$dest" submodule status -- "$@" | grep -q '^[-+U]' ||
            die "$url's submodules aren't at the commits $commit records"
    fi
}

# Load a flavour and the pinned inputs for one version of it. The sources
# are pinned per base (inputs/<base>/<version>.sh); the patches are the
# flavour's patch sets' copies for this version, in order (build/patches.py),
# as PATCHES, repo-relative.
load_build_inputs() {
    local flavour="$1" version="$2" v found=0 list p
    local f="$WMB_ROOT/flavours/$flavour.sh"
    [[ -f "$f" ]] || die "unknown flavour '$flavour' (no $f)"
    # shellcheck source=/dev/null
    source "$f"
    : "${PATCH_BASE:?flavour must set PATCH_BASE}"
    for v in "${VERSIONS[@]}"; do [[ "$v" == "$version" ]] && found=1; done
    [[ $found -eq 1 ]] || die "$flavour isn't built for $version (VERSIONS in $f: ${VERSIONS[*]})"
    local i="$WMB_ROOT/inputs/$PATCH_BASE/$version.sh"
    [[ -f "$i" ]] || die "no pinned inputs for $version (no $i); run tools/pin $flavour $version"
    # shellcheck source=/dev/null
    source "$i"
    list="$(/usr/bin/python3 -I "$WMB_ROOT/build/patches.py" files "$PATCH_BASE" "$version" "${PATCH_SETS[@]}")" ||
        die "couldn't list the patches for $flavour $version"
    PATCHES=()
    while IFS= read -r p; do [[ -n "$p" ]] && PATCHES+=("$p"); done <<< "$list"
    : "${TOOLCHAIN:?inputs file must set TOOLCHAIN}"
    # The platform: macos-$WMB_ARCH. x86_64 unless WMB_ARCH says arm64.
    # WINE_ARCH is the name Wine's own folders use (lib/wine/aarch64-unix).
    WMB_ARCH="${WMB_ARCH:-x86_64}"
    case "$WMB_ARCH" in
        x86_64) WINE_ARCH=x86_64 ;;
        arm64) WINE_ARCH=aarch64 ;;
        *) die "WMB_ARCH='$WMB_ARCH' isn't x86_64 or arm64" ;;
    esac
    local platforms
    platforms="$(flavour_platforms "$version")"
    if [[ " $platforms " != *" $WMB_ARCH "* ]]; then
        # WMB_UNLISTED_PLATFORM=1 builds it anyway, to test a platform before
        # the flavour lists it; never in CI, whose builds are released.
        [[ ${WMB_UNLISTED_PLATFORM:-} == 1 && -z ${GITHUB_ACTIONS:-} ]] ||
            die "$flavour $version isn't built for $WMB_ARCH (PLATFORMS_${version//[.-]/_} in $f: $platforms)"
        warn "$flavour $version isn't built for $WMB_ARCH ($platforms); building it anyway (WMB_UNLISTED_PLATFORM)"
    fi
    # The components the flavour bundles on this platform at this version
    # (components/README.md): BUNDLE_<arch>_<version>=(name:version ...).
    local bvar="BUNDLE_${WMB_ARCH}_${version//[.-]/_}"
    BUNDLE=()
    eval "if [[ -n \${$bvar+x} ]]; then BUNDLE=(\"\${$bvar[@]}\"); fi"
    export WMB_ARCH
    # arm64 builds use the inputs file's arm64 toolchain.
    if [[ "$WMB_ARCH" == arm64 ]]; then
        : "${TOOLCHAIN_ARM64:?inputs/$PATCH_BASE/$version.sh has no TOOLCHAIN_ARM64 for arm64 builds}"
        TOOLCHAIN="$TOOLCHAIN_ARM64"
    fi
    # The build number isn't an input: CI assigns the next unused one for
    # this flavour and version (build.yml) and passes it in. Local builds
    # are build0, a number never published.
    BUILD_NUMBER="${WMB_BUILD_NUMBER:-0}"
    [[ "$BUILD_NUMBER" =~ ^(0|[1-9][0-9]*)$ ]] || die "WMB_BUILD_NUMBER='$BUILD_NUMBER' isn't a number"
    BUILD_NAME="$(build_name "$flavour" "$version" "$BUILD_NUMBER")"
    BUILD_ID="$BUILD_NAME-macos-$WMB_ARCH"
    # The source is compiled at a path without the build number
    # (wine-macfixes-11.22), so every build of a version runs the compiler
    # with the same arguments: ccache can hit across build numbers, and a
    # hit is the object a fresh compile makes. arm64 adds its arch
    # (wine-macfixes-11.23-arm64); x86_64 keeps the name in its debug info.
    SRC_NAME="${BUILD_NAME%-build"$BUILD_NUMBER"}"
    [[ "$WMB_ARCH" == x86_64 ]] || SRC_NAME+="-$WMB_ARCH"
    BUILD_SRC="$WMB_WORK_DIR/src/$SRC_NAME"
    # A quick build (`wmb quick`) is named for when it was made
    # (wine-macfixes-11.22-quick20261117T0530), never with a build number.
    if [[ -n "${WMB_QUICK:-}" ]]; then
        [[ "$WMB_QUICK" =~ ^[0-9A-Za-z]+$ ]] || die "WMB_QUICK='$WMB_QUICK' isn't a plain label"
        BUILD_NAME="${BUILD_NAME%-build"$BUILD_NUMBER"}-quick$WMB_QUICK"
        BUILD_ID="$BUILD_NAME-macos-$WMB_ARCH"
    fi
}

# flavour_platforms <version>: the arches (x86_64, arm64) the flavour file
# already sourced builds at this version, space-separated:
# PLATFORMS_<version, . and - as _>=(...), x86_64 alone if it doesn't say.
# (eval: bash 3.2 has no namerefs.)
flavour_platforms() {
    local pvar="PLATFORMS_${1//[.-]/_}" platforms=""
    eval "if [[ -n \${$pvar+x} ]]; then platforms=\"\${$pvar[*]}\"; fi"
    echo "${platforms:-x86_64}"
}

# build_platforms <flavour> <version>: the same, from the flavour's name.
build_platforms() {
    (
        # shellcheck source=/dev/null
        source "$WMB_ROOT/flavours/$1.sh" || exit 1
        flavour_platforms "$2"
    )
}

# wine-11.21-build1, wine-staging-11.21-build1: flavour (none for plain
# Wine), Wine version, and a build number counted per flavour and version.
build_name() {
    local flavour="$1" version="$2" number="$3"
    if [[ "$flavour" == "wine" ]]; then
        echo "wine-$version-build$number"
    else
        echo "wine-$flavour-$version-build$number"
    fi
}

# A macOS version as a comparable number: 10.15 -> 1015, 27.0 -> 2700.
ver_num() { awk -F. '{ printf "%d%02d\n", $1, $2 }' <<<"$1"; }

load_toolchain() {
    local id="$1"
    local t="$WMB_ROOT/toolchains/$id.sh"
    [[ -f "$t" ]] || die "unknown toolchain '$id' (no $t)"
    # shellcheck source=/dev/null
    source "$t"
    TC="$WMB_TOOLCHAINS_DIR/$id"
}

# check_metal: Xcode's Metal compiler works (xcrun finds a stub without it).
check_metal() {
    xcrun metal --version >/dev/null 2>&1 ||
        die "dxmt: Xcode's Metal Toolchain isn't installed (xcodebuild -downloadComponent MetalToolchain)"
}

# check_oahd [limit]: stop before a step that runs under Rosetta when oahd,
# Rosetta's daemon, holds more than limit ports (default WMB_OAHD_MAX_PORTS,
# or 160000; 0 skips). A full build's compile adds about 100,000 itself, so
# compile.sh asks for room first (WMB_OAHD_COMPILE_MAX_PORTS, 30000); the
# later steps add little, and meeka has held 159,000 without a panic.
# On macOS 27.2.1 it keeps a Mach voucher for every translated process
# launched, and XNU panics when the system's voucher table would grow past
# 524,288 entries (AGENTS.md, "Debugging techniques"). That table is the
# whole system's, so the limit is well under 524,288: meeka panicked with
# oahd holding at most about 215,000 if it gained them no faster than
# a host build does now. Restarting oahd or
# rebooting clears them. top reads the count without sudo.
check_oahd() {
    local max="${1:-${WMB_OAHD_MAX_PORTS:-160000}}" ports
    [[ $max -gt 0 ]] || return 0
    # awk reads all of top's output: exiting at the match can leave top to
    # die of SIGPIPE, which pipefail makes the step's exit status (141).
    ports="$(top -l1 -stats command,ports 2>/dev/null | awk '$1 == "oahd" && !n { print $2 + 0; n = 1 }')"
    [[ -n $ports ]] || return 0
    [[ $ports -le $max ]] ||
        die "oahd holds $ports ports, over $max: restart it (tools/oahd-reset) or reboot before more x86_64 work, or the kernel may panic (WMB_OAHD_MAX_PORTS and WMB_OAHD_COMPILE_MAX_PORTS override)"
    log "oahd holds $ports ports (limit $max)"
}

# Re-run this script under Rosetta on Apple silicon, so Wine's configure
# sees an x86_64 host (it takes the host from uname -m). Note that Xcode's
# clang still targets arm64 by default under Rosetta, so compilers must be
# given -arch x86_64 explicitly anyway.
require_x86_64() {
    if [[ "$(uname -m)" != "x86_64" ]]; then
        check_oahd
        exec arch -x86_64 /bin/bash "$0" "$@"
    fi
}

# deterministic_tar <dir containing top> <top folder name> <output .tar.xz> <epoch>
# Same input tree -> same bytes: sorted entries, fixed owner, fixed times.
# "paxr" (restricted pax), not "pax": bsdtar's full pax writes every entry's
# atime and ctime, so two builds of identical files gave different archives.
# paxr adds an extended header only when needed (long paths), with the
# fixed mtime. A fixed xz thread count, since single- and multi-threaded xz
# write different streams. WMB_XZ_LEVEL (default 9) is lowered only for
# quick builds, which are tested and thrown away.
deterministic_tar() {
    stamp_tree "$1" "$2" "$4"
    tar_stamped_tree "$1" "$2" "$3"
}

# stamp_tree <dir containing top> <top folder name> <epoch>: every entry's
# mtime set to <epoch>, as deterministic_tar does first.
stamp_tree() {
    local stamp
    stamp="$(date -u -r "$3" +%Y%m%d%H%M.%S)"
    # touch -t reads the stamp as local time; the stamp is UTC.
    TZ=UTC0 find "$1/$2" -exec touch -h -t "$stamp" {} +
}

# tar_stamped_tree <dir containing top> <top folder name> <output .tar.xz>:
# the rest of deterministic_tar, for a tree stamp_tree has done. It only
# reads the tree.
tar_stamped_tree() {
    local parent="$1" top="$2" out="$3"
    mkdir -p "$(dirname "$out")"
    (
        cd "$parent"
        LC_ALL=C find "$top" -print | LC_ALL=C sort > "$out.list"
        COPYFILE_DISABLE=1 tar --no-recursion --numeric-owner --uid 0 --gid 0 \
            --no-xattrs --no-acls --no-fflags --format paxr \
            --options "xz:compression-level=${WMB_XZ_LEVEL:-9},xz:threads=4" \
            -cJf "$out" -T "$out.list"
    )
    rm -f "$out.list"
}

# gui_job <dir> <name> <limit-seconds> < script: run the bash script on
# stdin as a one-off LaunchAgent in this user's GUI session, show its output
# as it runs, and return its exit status. Programs started from SSH or the
# CI runner's detached shell can't reach the window server; this way they
# can. A LaunchAgent can't read a removable volume (macOS privacy rules), so
# <dir> and everything the script uses must be on the internal disk. The
# job is stopped if this shell exits first or <limit-seconds> pass.
# The job runs under gui-helper (build/gui-helper.c), built once into
# WMB_GUI_HELPER_DIR (default ~/Library/Caches/wmb-gui-helper) and kept:
# macOS's privacy prompts (Wine asks for the microphone) then name the
# helper, and one answer covers every build. Rebuilding it (a changed
# source, a deleted folder) makes it new to macOS, which asks once more.
gui_job() {
    local dir="$1" name="$2" limit="$3" uid label job out status plist tail_pid rc helper
    uid="$(id -u)"
    launchctl print "gui/$uid" > /dev/null 2>&1 ||
        die "$(id -un) has no GUI session on this Mac; log in at the console (or via Screen Sharing)"
    helper="${WMB_GUI_HELPER_DIR:-$HOME/Library/Caches/wmb-gui-helper}/gui-helper"
    if [[ ! -x $helper ]]; then
        mkdir -p "$(dirname "$helper")"
        /usr/bin/clang -O2 -o "$helper.new" "$WMB_ROOT/build/gui-helper.c" && mv "$helper.new" "$helper" ||
            die "couldn't build $helper from build/gui-helper.c"
    fi
    label="wmb.$name.$$"
    job="$dir/$label.sh" out="$dir/$label.log" status="$dir/$label.exit" plist="$dir/$label.plist"
    mkdir -p "$dir"; rm -f "$status"; : > "$out"
    { echo '#!/bin/bash'; cat; } > "$job"
    /usr/bin/python3 -I - "$plist" "$label" "$helper" "$job" "$out" "$status" <<'PY'
import plistlib, sys
path, label, helper, job, out, status = sys.argv[1:]
cmd = '/bin/bash "$0" > "$1" 2>&1 < /dev/null; echo $? > "$2"'
with open(path, "wb") as f:
    plistlib.dump({"Label": label, "RunAtLoad": True,
                   "ProgramArguments": [helper, "/bin/bash", "-c", cmd, job, out, status]}, f)
PY
    # shellcheck disable=SC2064
    trap "launchctl bootout 'gui/$uid/$label' > /dev/null 2>&1 || true; rm -f '$plist'" EXIT
    launchctl bootstrap "gui/$uid" "$plist" || die "launchd wouldn't start $label"
    tail -n +1 -F "$out" &
    tail_pid=$!
    for _ in $(seq "$limit"); do [[ -s $status ]] && break; sleep 1; done
    sleep 1; kill "$tail_pid" 2>/dev/null || true; wait "$tail_pid" 2>/dev/null || true
    launchctl bootout "gui/$uid/$label" > /dev/null 2>&1 || true; rm -f "$plist"
    trap - EXIT
    [[ -s $status ]] || { warn "$label didn't finish within $limit seconds (log: $out)"; return 124; }
    rc="$(cat "$status")"
    # The log was streamed to this shell's output already. Keep it only for
    # a failed job: left behind, a full build's added about 14 MB each time.
    rm -f "$job" "$status"
    if [[ $rc == 0 ]]; then rm -f "$out"; else warn "$label failed (exit $rc; log: $out)"; fi
    return "$rc"
}
