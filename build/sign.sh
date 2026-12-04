#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# sign.sh <tree> <Wine version>: sign every Mach-O file in a packaged build.
#
# With a Developer ID (WMB_SIGN_IDENTITY; sign_identity in lib.sh), each
# file gets that signature, the hardened runtime and a secure timestamp, as
# notarization requires; the programs (ENTITLED below) get
# build/entitlements.plist. Otherwise every file is signed ad hoc, as the
# linker would. Quick and VM builds are always ad hoc.
#
# Inside out, never --deep: GStreamer.framework's libraries, plugins and
# helper first, then the framework itself, whose signature seals them as
# resources. (--deep signs only code in a bundle's standard places, and
# GStreamer keeps its in lib/ and libexec/: they stayed unsigned.)
#
# Each file's identifier is fixed, so macOS's privacy answers (keyed by
# identifier and team) carry from one build to the next: ID_PREFIX plus the
# file's path in the build with / as ., or for GStreamer's files, .gstreamer.
# plus the path inside Versions/<version>. ID_PREFIX is
# au.gare.callum.wine from Wine 11.23 on, and
# io.github.callumgare.wine-mac-builds before, so rebuilds of older versions
# keep their identifiers. It leaves the Wine version out on purpose: a new
# identifier asks every privacy question again.
#
# arm64 builds' loader, lib/wine/aarch64-unix/wine.app, is a bundle, signed
# as one last (its Info.plist and provisioning profile sealed), with
# identifier au.gare.callum.wine and build/entitlements-loader.plist. Its
# cross-architecture-support entitlement is restricted: macOS kills an
# ad hoc signed loader at launch (exit 137). So where everything else is
# ad hoc, wine.app alone is signed with WMB_LOADER_IDENTITY when that's set
# (a Developer ID whose certificate the profile names; no hardened runtime,
# no timestamp, as Wine's own build does), and left ad hoc, unable to run,
# when it isn't.
#
# The signature is the only part of a file this changes. tools/same-code
# compares builds with it left out.

source "$(dirname "$0")/lib.sh"

[[ $# -eq 2 && -d $1 ]] || die "usage: sign.sh <tree> <Wine version>"
T="$(cd "$1" && pwd)"
major="${2%%.*}"; minor="${2#*.}"; minor="${minor%%[!0-9]*}"   # 11.0-rc1: 11, 0
[[ $major =~ ^[0-9]+$ && $minor =~ ^[0-9]+$ ]] || die "sign.sh: bad Wine version: $2"
if (( major > 11 || (major == 11 && minor >= 23) )); then
    ID_PREFIX="au.gare.callum.wine"
else
    ID_PREFIX="io.github.callumgare.wine-mac-builds"
fi
ENTITLED=(bin/wine bin/wineserver lib/wine/x86_64-unix/wine
          lib/GStreamer.framework/Versions/1.0/libexec/gstreamer-1.0/gst-plugin-scanner)
identity="$(sign_identity)"
export T ID_PREFIX identity ENTITLEMENTS="$WMB_ROOT/build/entitlements.plist"
export LOADER_ENTITLEMENTS="$WMB_ROOT/build/entitlements-loader.plist"
export ENTITLED_LIST="${ENTITLED[*]}"

# sign_one <file>: sign one file; with a Developer ID, retry when the
# timestamp server doesn't answer (a build asks it about 580 times).
sign_one() {
    local f="$1" rel id args try out
    rel="${f#"$T/"}"
    case "$rel" in
        lib/wine/*-unix/wine.app) id=au.gare.callum.wine ;;        # the profile's App ID
        lib/GStreamer.framework) id=org.freedesktop.gstreamer ;;   # its Info.plist's
        lib/GStreamer.framework/Versions/*/*)
            id="$ID_PREFIX.gstreamer.$(cut -d/ -f5- <<<"$rel" | tr / .)" ;;
        *)  id="$ID_PREFIX.$(tr / . <<<"$rel")" ;;
    esac
    args=(--force --sign "$identity" --identifier "$id")
    if [[ $rel == lib/wine/*-unix/wine.app ]]; then
        if [[ $identity != - ]]; then
            args+=(--options runtime --timestamp)
        elif [[ -n ${WMB_LOADER_IDENTITY:-} ]]; then
            args=(--force --sign "$WMB_LOADER_IDENTITY" --identifier "$id")
        fi
        args+=(--entitlements "$LOADER_ENTITLEMENTS")
    elif [[ $identity != - ]]; then
        args+=(--options runtime --timestamp)
        [[ " $ENTITLED_LIST " != *" $rel "* ]] || args+=(--entitlements "$ENTITLEMENTS")
    fi
    for try in 1 2 3 4 5; do
        if out="$(codesign "${args[@]}" "$f" 2>&1)"; then return 0; fi
        [[ $identity != - && $out == *timestamp* ]] || break
        sleep $((try * 5))
    done
    echo "sign.sh: $rel: $out" >&2
    return 1
}
export -f sign_one

machos() {
    while read -r -d '' f; do
        case "$(head -c4 "$f" | xxd -p)" in cffaedfe|cafebabe) printf '%s\0' "$f" ;; esac
    done < <(find "$@" -type f -print0)
}

# host_sign_loader <wine.app>: in a VM, which has no keychain with the
# identity, have the host sign wine.app. vm.sh sets WMB_VM_SIGN_DIR, a
# folder in the share, and signs each request it finds there with
# WMB_LOADER_IDENTITY. The answer gets a new name rather than replacing the
# request: virtiofs can keep serving a replaced file's old contents.
host_sign_loader() {
    local app="$1" req
    req="$WMB_VM_SIGN_DIR/$(date +%s)-$$"
    (cd "$(dirname "$app")" && COPYFILE_DISABLE=1 tar -cf "$req.part" wine.app) && mv "$req.part" "$req.req.tar" ||
        die "couldn't hand ${app#"$T/"} to the host"
    log "Waiting for the host to sign ${app#"$T/"}"
    for _ in $(seq 600); do [[ -f $req.signed.tar || -f $req.failed ]] && break; sleep 1; done
    [[ -f $req.signed.tar ]] ||
        die "the host didn't sign ${app#"$T/"}: $(cat "$req.failed" 2>/dev/null || echo "no answer in 10 minutes")"
    rm -rf "$app"
    tar -xf "$req.signed.tar" -C "$(dirname "$app")" || die "couldn't unpack the host's ${app#"$T/"}"
    codesign --verify --strict "$app" || die "the host's ${app#"$T/"} doesn't verify"
    log "${app#"$T/"} signed by the host"
}

G="$T/lib/GStreamer.framework"
[[ $identity == - ]] && group_start "Signing ad hoc" || group_start "Signing as $identity"
n=0
if [[ -d $G ]]; then
    # Not the framework's own binary (Versions/<version>/GStreamer): codesign
    # takes that for the framework and seals it, while the other files are
    # being signed. Signing the framework signs it.
    machos "$G/Versions" | grep -zvE "^$G/Versions/[^/]+/GStreamer\$" |
        xargs -0 -n 1 -P 8 bash -c 'sign_one "$0"' ||
        die "couldn't sign GStreamer.framework's files"
    sign_one "$G" || die "couldn't sign GStreamer.framework"
    n=$((n + 1))
fi
APP="$(find "$T/lib/wine" -maxdepth 2 -type d -name wine.app -path '*-unix/wine.app')"
machos "$T/bin" "$T/lib" | grep -zv "^$G/" | { if [[ -n $APP ]]; then grep -zv "^$APP/"; else cat; fi; } |
    xargs -0 -n 1 -P 8 bash -c 'sign_one "$0"' ||
    die "couldn't sign the build's files"
n=$((n + $(machos "$T/bin" "$T/lib" | tr -cd '\0' | wc -c)))
if [[ -n $APP ]]; then
    [[ -f $APP/Contents/embedded.provisionprofile ]] || die "${APP#"$T/"} has no embedded.provisionprofile"
    [[ "$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist")" == au.gare.callum.wine ]] ||
        die "${APP#"$T/"}: Info.plist's CFBundleIdentifier isn't au.gare.callum.wine (package.sh sets it)"
    sign_one "$APP" || die "couldn't sign ${APP#"$T/"}"
    if [[ $identity == - && ${WMB_LANE:-} == tart && -n ${WMB_VM_SIGN_DIR:-} ]]; then
        host_sign_loader "$APP"
    elif [[ $identity == - && -z ${WMB_LOADER_IDENTITY:-} ]]; then
        warn "${APP#"$T/"} is signed ad hoc and won't launch; set WMB_LOADER_IDENTITY to run this build"
    fi
fi
log "$n signed"
group_end
