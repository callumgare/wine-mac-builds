#!/bin/bash
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# notarize.sh <flavour> <version>   notarize the packaged build (wmb build
#                                   runs this alongside archive and tests;
#                                   an ad hoc build is left as it is)
# notarize.sh <build .tar.xz>       notarize an already signed build again,
#                                   when Apple's service failed or timed out
#
# Sends every Mach-O file of a Developer ID signed build (sign.sh, or a
# standalone component's: build/standalone.sh, which has no lib/) to Apple's
# notary service and waits for its verdict. Apple then answers Gatekeeper's
# online check for each file. Nothing is stapled: a ticket can only be
# stapled to an app, a disk image or an installer package, not to loose
# programs and libraries in a tarball, so a Mac checks online the first time
# it opens one.
#
# Writes <build ID>.notary.json beside the archive (WMB_OUT_DIR, or the
# tarball's folder): the submission ID, Apple's status and its log, which
# lists any file it objected to. Fails unless the status is Accepted.
# The credentials are a notarytool keychain profile in the login keychain
# (notary_auth in lib.sh), so like signing this needs the user's GUI
# session.

source "$(dirname "$0")/lib.sh"

auth=()
while IFS= read -r a; do auth+=("$a"); done < <(notary_auth)
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
if [[ $# -eq 1 && $1 == *.tar.xz && -f $1 ]]; then
    BUILD_ID="$(basename "$1" .tar.xz)"
    out_dir="$(cd "$(dirname "$1")" && pwd)"
    mkdir "$tmp/tree"
    tar -xJf "$1" -C "$tmp/tree"
    T="$tmp/tree/$BUILD_ID"
    [[ -d $T ]] || die "$1 doesn't hold $BUILD_ID/"
elif [[ $# -eq 2 ]]; then
    load_build_inputs "$1" "$2"
    if [[ "$(sign_identity)" == - ]]; then
        log "signed ad hoc: not notarized"
        exit 0
    fi
    T="$WMB_WORK_DIR/$BUILD_ID/pkg/$BUILD_ID"
    out_dir="$WMB_OUT_DIR"
    [[ -d $T ]] || die "no packaged build at $T"
else
    die "usage: notarize.sh <flavour> <version> | <build .tar.xz>"
fi
json="$out_dir/$BUILD_ID.notary.json"
rm -f "$json"

group_start "Notarize"
# Only the code: the Mach-O files outside GStreamer.framework and arm64's
# wine.app, and those two whole (their seals cover their files). The rest (Windows DLLs,
# Gecko, Mono) is half a gigabyte Apple doesn't look at.
S="$tmp/stage/$BUILD_ID"
mkdir -p "$S/lib"
n=0
while read -r -d '' f; do
    case "$(head -c4 "$f" | xxd -p)" in
        cffaedfe|cafebabe)
            rel="${f#"$T/"}"
            mkdir -p "$S/$(dirname "$rel")"
            cp -c "$f" "$S/$rel"
            n=$((n + 1)) ;;
    esac
done < <(dirs=(); for d in "$T/bin" "$T/lib"; do [[ -d $d ]] && dirs+=("$d"); done
         find "${dirs[@]}" -path "$T/lib/GStreamer.framework" -prune -o -path "$T/lib/wine/*-unix/wine.app" -prune -o -type f -print0)
[[ ! -d $T/lib/GStreamer.framework ]] || cp -cR "$T/lib/GStreamer.framework" "$S/lib/"
for app in "$T"/lib/wine/*-unix/wine.app; do
    [[ -d $app ]] || continue
    mkdir -p "$S/$(dirname "${app#"$T/"}")"
    cp -cR "$app" "$S/${app#"$T/"}"
done
ditto -c -k --keepParent "$S" "$tmp/$BUILD_ID.zip"
log "$n files$([[ -d $T/lib/GStreamer.framework ]] && echo " and GStreamer.framework"), $(( $(stat -f %z "$tmp/$BUILD_ID.zip") / 1000000 )) MB zipped"

# --wait gives up after --timeout, but the submission carries on at Apple's
# end: the ID is kept, and notarize.sh <tarball> sends the build again.
# (Apple usually answers within minutes.) An upload that fails outright is
# retried.
for try in 1 2 3; do
    if xcrun notarytool submit "$tmp/$BUILD_ID.zip" "${auth[@]}" \
            --wait --timeout "${WMB_NOTARY_TIMEOUT:-90m}" --output-format json > "$tmp/submit.json" 2> "$tmp/submit.err"; then
        break
    fi
    id="$(/usr/bin/python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1])).get("id", ""))' "$tmp/submit.json" 2>/dev/null || true)"
    [[ -z $id ]] || break     # submitted: an answer other than Accepted, or the wait timed out
    cat "$tmp/submit.err" >&2
    [[ $try -lt 3 ]] || die "couldn't submit $BUILD_ID to the notary service"
    sleep $((try * 30))
done
id="$(/usr/bin/python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["id"])' "$tmp/submit.json")"
xcrun notarytool log "$id" "${auth[@]}" "$tmp/log.json" > /dev/null 2>&1 || echo '{}' > "$tmp/log.json"
/usr/bin/python3 -I - "$tmp/submit.json" "$tmp/log.json" "$json" "$BUILD_ID" <<'PY'
import json, sys
submit, log, out, build = sys.argv[1:]
s = json.load(open(submit))
try:
    l = json.load(open(log))
except ValueError:
    l = {}
json.dump({"build": build, "submission_id": s.get("id"), "status": s.get("status"),
           "message": s.get("message"), "log": l}, open(out, "w"), indent=2)
open(out, "a").write("\n")
PY
status="$(/usr/bin/python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["status"])' "$json")"
group_end
if [[ $status != Accepted ]]; then
    /usr/bin/python3 -I -c 'import json, sys; [print(i.get("path"), i.get("message")) for i in (json.load(open(sys.argv[1]))["log"].get("issues") or [])[:20]]' "$json" >&2 || true
    die "notarization of $BUILD_ID: ${status:-no answer} (submission $id; $json)"
fi
log "notarized: $BUILD_ID (submission $id)"
