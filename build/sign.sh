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
# au.gare.callum.wine-mac-builds from Wine 11.23 on, and
# io.github.callumgare.wine-mac-builds before, so rebuilds of older versions
# keep their identifiers. It leaves the Wine version out on purpose: a new
# identifier asks every privacy question again.
#
# The signature is the only part of a file this changes. tools/same-code
# compares builds with it left out.

source "$(dirname "$0")/lib.sh"

[[ $# -eq 2 && -d $1 ]] || die "usage: sign.sh <tree> <Wine version>"
T="$(cd "$1" && pwd)"
major="${2%%.*}"; minor="${2#*.}"; minor="${minor%%[!0-9]*}"   # 11.0-rc1: 11, 0
[[ $major =~ ^[0-9]+$ && $minor =~ ^[0-9]+$ ]] || die "sign.sh: bad Wine version: $2"
if (( major > 11 || (major == 11 && minor >= 23) )); then
    ID_PREFIX="au.gare.callum.wine-mac-builds"
else
    ID_PREFIX="io.github.callumgare.wine-mac-builds"
fi
ENTITLED=(bin/wine bin/wineserver lib/wine/x86_64-unix/wine
          lib/GStreamer.framework/Versions/1.0/libexec/gstreamer-1.0/gst-plugin-scanner)
identity="$(sign_identity)"
export T ID_PREFIX identity ENTITLEMENTS="$WMB_ROOT/build/entitlements.plist"
export ENTITLED_LIST="${ENTITLED[*]}"

# sign_one <file>: sign one file; with a Developer ID, retry when the
# timestamp server doesn't answer (a build asks it about 580 times).
sign_one() {
    local f="$1" rel id args try out
    rel="${f#"$T/"}"
    case "$rel" in
        lib/GStreamer.framework) id=org.freedesktop.gstreamer ;;   # its Info.plist's
        lib/GStreamer.framework/Versions/*/*)
            id="$ID_PREFIX.gstreamer.$(cut -d/ -f5- <<<"$rel" | tr / .)" ;;
        *)  id="$ID_PREFIX.$(tr / . <<<"$rel")" ;;
    esac
    args=(--force --sign "$identity" --identifier "$id")
    if [[ $identity != - ]]; then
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
machos "$T/bin" "$T/lib" | grep -zv "^$G/" | xargs -0 -n 1 -P 8 bash -c 'sign_one "$0"' ||
    die "couldn't sign the build's files"
n=$((n + $(machos "$T/bin" "$T/lib" | tr -cd '\0' | wc -c)))
log "$n signed"
group_end
