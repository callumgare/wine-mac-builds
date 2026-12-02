# Notarized builds

> **Finished 2026-12-02.** Moved here from the uncommitted plans folder.
> Every build in the set is signed with a Developer ID, notarized and
> published: 54 releases, wine 10.0 to 11.22 and macfixes 10.0 and 11.18
> to 11.22. wine 10.4 is the exception: parked by a wineboot hang seen
> only in the GUI-session job (see the log). macfixes 11.22 build2 was
> cancelled and its changes moved to 11.23. What was left open moved to
> the after-launch plan. Names of the machines and sessions used were
> replaced with descriptions ("the build Mac", "the test laptop", "the
> game-testing session"); the text is otherwise as it was.

Started 2026-11-30. Draft. Replaces the launch drafts made by
2026-11-28-first-public-builds.md (all unsigned, ad hoc) with Developer ID
signed, notarized drafts, starting again at build1. Publishing stays a
separate, later decision.

## Decisions (user, 2026-11-30)

- Releases are Developer ID signed and notarized.
- Every existing release is deleted (46, all drafts, no tags), and each
  version starts again at build1, as drafts.
- Nothing is deleted or dispatched until the user has OK'd this plan.
- Only the main tarball's Mach-O files are signed and notarized. Not the
  -debug (dSYMs), -tests (PE), -sources, JSON assets, the ghcr toolchain or
  dev tools: macOS never checks them, or they're never quarantined.
- the build Mac's reboot recovery: FileVault stays on. After a reboot the user
  unlocks it over SSH and logs in once by Screen Sharing; everything else
  starts by itself. Screen tests are skipped while the screen is locked
  (accepted). pmset autorestart and automatic macOS updates left as they
  are (user's choice).

## Setup (done by the user, 2026-11-30)

- the build Mac's login keychain: `Developer ID Application: Callum Gare
  (8VJ5DZRB7T)` (SHA-1 492DD13E…114E).
- Notary credentials stored as keychain profile `wmb-notary` (App Store
  Connect API key). Works from a GUI-session job; over SSH the login
  keychain is locked (separate security session).
- `security set-key-partition-list` run by the user: codesign uses the key
  without a prompt (checked).
- The work was done on the build Mac itself, in the user's session.

## Steps

(Revised 2026-11-30 after a review by a subagent; its findings are in the
Log.)

1. **Trial on existing builds, no release.** Copies of wine 11.22 build1 and
   macfixes 11.22 build2 on the build Mac.
   - Sign inside out, no `--deep`: every nested Mach-O in
     GStreamer.framework (520 of its 521 are unsigned now: `--deep` only
     seals them as resources), then the framework, then the rest. Developer
     ID, hardened runtime, secure timestamp, explicit `--identifier`s
     (recorded here).
   - Entitlements only on the executables (`bin/wine`,
     `lib/wine/x86_64-unix/wine`, `bin/wineserver`, `gst-plugin-scanner`),
     starting minimal: cs.allow-unsigned-executable-memory,
     cs.disable-library-validation, cs.allow-dyld-environment-variables
     (smoke.sh uses DYLD_PRINT_LIBRARIES), device.audio-input. Add
     allow-jit, disable-executable-page-protection or camera only if a test
     needs it, and record which.
   - The real risk is `lib/wine/x86_64-unix/wine` (non-PIE, __TEXT at
     0x200000000, WINE_RESERVE zero-fill over 0x1000-0x200000000), not a
     preloader (11.22 has none; check 10.0 separately).
   - Notarize a zip of the Mach-O files plus the whole framework, not the
     full tree.
   - Smoke test + full regression suite on the signed trees in the GUI
     session, watching the task-port and RWX tests (cross-process code and
     data writes, smc-rwx, map-exec-file-view, suspend-context, debug
     registers, exception ports, exe-base-taken).
   - Reproducibility (user, 2026-11-30): compare builds by hashing each
     Mach-O with its code signature left out (per slice: bytes up to
     LC_CODE_SIGNATURE's dataoff, with that command's datasize and
     __LINKEDIT's filesize/vmsize zeroed), every other file byte for byte.
     Check in the trial that the ad hoc tree and the signed tree come out
     identical this way.
   - Drop the GStreamer `bin/` tools Wine never runs (gst-launch,
     pkg-config, xmllint, gst-validate*...) if nothing needs them.
2. **Pipeline.**
   - Signing in package.sh (replacing ad hoc, same order as the trial),
     before manifest (manifest.py records sha256s of bundled libs), check,
     smoke, regress and archive. Identity from `WMB_SIGN_IDENTITY`; unset =
     ad hoc. Never for quick or VM builds. Runs inside the GUI-session job.
   - Fail fast: at the start of the job, sign and timestamp a test file
     with the identity, before compiling.
   - Timestamp retries (about 577 requests a build).
   - Notarize alongside archive and the tests: `notarytool submit --wait
     --timeout …`. The submission ID, status and log go in a companion
     `<build>.notary.json` (like tests.json), not BUILD-INFO.json, which is
     already archived by then. BUILD-INFO.json records the signing team.
     build.yml refuses to create a release unless notary.json says
     Accepted.
   - `wmb notarize <build>`: notarize an already-signed build again, so a
     notary outage or timeout doesn't cost a rebuild.
   - No stapling (not possible for loose Mach-O files); Gatekeeper checks
     online.
   - check.sh: every Mach-O signed by team 8VJ5DZRB7T, hardened runtime,
     timestamped; no exemption for GStreamer (its comment is stale).
   - host.sh cancel: its EXIT trap deletes repo-<mode>-<pid> while the
     gui_job LaunchAgent keeps running the build from it. Boot the job out
     (and wait for it to end) before removing the copy, so a cancelled CI
     run doesn't leave a build or a notary submission running.
   - A tool that compares two trees or tarballs that way (signatures
     skipped) and lists what differs; the VM-vs-host and rebuild checks use
     it. tools/compare is a fingerprint of other setups' builds, not this.
     The claim becomes "identical apart from code signatures" (README,
     AGENTS.md, wmb); the tarballs' own sha256s differ between builds.
   - Docs: README (signed and notarized; what Gatekeeper does; the
     reproducibility wording), AGENTS.md (signing setup; release builds
     can't be attached to by lldb/sample/vmmap: debug quick or VM builds,
     or re-sign a copy ad hoc; with Developer ID, TCC keys answers by
     identifier and team, gui-helper still covers ad hoc builds), glossary
     if new terms.
3. **Test dispatch.** macfixes 11.22 through CI → draft. Check on the test laptop as a
   user whose Terminal isn't under Developer Tools (another user account):
   download in a browser (quarantined), unpack with Archive Utility and
   with tar, `spctl -a -t install -vv` (not `-t exec`, which rejects loose
   binaries even when notarized) on bin/wine, the unix wine and a dylib,
   then run it. Negative control: a quarantined ad hoc tree must be
   blocked. Time the first run (an online ticket check per Mach-O); try
   it offline. Ask the game-testing session for one game check.
4. **Keep a baseline, then delete.** Copy the main tarballs of wine and
   macfixes 11.22 (and a few others) to the SSD as an unsigned baseline.
   Then delete all releases (incl. the test draft), after telling the
   peers. ghcr source copies stay.
5. **Build** the set: wine 10.0 to latest, macfixes 10.0 and 11.18 to
   latest, one at a time, host lane, drafts. 11 of these (wine 10.0-10.10,
   macfixes 10.0) were never built: build them early, since they're the
   likeliest to fail.

## Log

- 2026-11-30: plan drafted. Nothing running (last run 02:39Z; launch queue
  stopped).
- 2026-11-30: signing and the wmb-notary profile work from a GUI-session
  job on the build Mac (test file signed, timestamped; notarytool history answered).
- 2026-11-30: runner moved to ~/wmb-runner (internal disk) and runs as a
  LaunchAgent (starts at login, restarted by launchd). Free-space floor
  added (96e6028, e615a38); 17 GB of old host outputs deleted. VM lane and
  toolchain workflow need Full Disk Access for the runner (not given).
- 2026-11-30: plan reviewed by a subagent (read-only; inspected
  macfixes 11.22 build1's tarball). Findings folded into Steps: GStreamer's
  nested code unsigned (`--deep` doesn't reach lib/, bin/); `spctl -t exec`
  is the wrong check for loose binaries (`-t install`); the notary ID can't
  go in BUILD-INFO.json (archived before notarization ends); timestamps
  break byte-identical builds (unchecked whether stripping restores it);
  entitlements belong on executables only, start minimal; hardened runtime
  stops lldb/sample/vmmap on releases; Developer Tools exemption would mask
  a Gatekeeper test; notary outage needs a re-notarize path; 11 of the 55
  were never built; keep an unsigned baseline before deleting.
- 2026-11-30 (user: "Begin, don't stop until the plan is complete"): step 1
  trial in ~/Library/Caches/wmb-signtrial (baseline/ has the two release
  tarballs, sha256s checked).
  - build/sign.sh signs inside out (GStreamer's files, then the framework,
    then the rest; 8 in parallel). 552 Mach-O files a build, about 67 s
    with timestamps. Identifiers: io.github.callumgare.wine-mac-builds.<path
    with / as .>, GStreamer's files ….gstreamer.<path inside Versions/1.0>,
    the framework org.freedesktop.gstreamer (its Info.plist's). Bug found:
    signing the framework's own binary (Versions/1.0/GStreamer) in the
    parallel pass made codesign seal the bundle while files were being
    rewritten ("No such file or directory"); it's now left to the framework
    signing.
  - GStreamer bin/ (25 tools) and the Commands links dropped; nothing uses
    them (git grep).
  - Entitlements: the minimal four (build/entitlements.plist) were enough;
    no allow-jit, disable-executable-page-protection or camera needed. Not
    tested which of the four could be dropped.
  - Notarized: wine 11.22 build1 (582777f7-…) and macfixes 11.22 build2 both
    Accepted, no issues, within about 5 minutes. spctl -a -t install:
    "Notarized Developer ID" for bin/wine, wineserver, the unix wine, a .so,
    a dylib, the framework and a plugin; an ad hoc bin/wine "rejected".
  - Smoke test passed on both signed trees (hardened runtime: windows,
    Vulkan, Media Foundation, audio). Regression suite on signed macfixes:
    65 passed, 2 skipped (screen tests, NO_SCREEN), 0 failed; build2's own
    run had 64/3/0, nothing that passed then fails now (desktop-wait now
    runs). cross-process-code/data-write, debug-registers, exception-ports,
    exe-base-taken all pass. The non-PIE unix wine loads fine.
  - tools/same-code: ad hoc (sign.sh) vs Developer ID trees of each build:
    0 differences in 5794/5797 entries; a 1-byte change is caught.
  - vmmap and sample work on a signed (hardened) wineserver; lldb attach
    failed for both signed and ad hoc from this session (inconclusive).
  - host.sh cancel fix tested with a stand-in job: SIGTERM boots the
    LaunchAgent out (its process ends) and removes the repo copy, 3 of 3.
- 2026-11-30: committed b71443c (pipeline). Step 3 Gatekeeper check done on
  the build Mac in another user account (no Developer Tools exemption), macOS 26.7,
  with the trial's notarized macfixes tarball and the unsigned build2 as
  the control, both given a Safari quarantine xattr
  (a shared folder). tar and Archive Utility both carry the
  quarantine onto every file. Ad hoc bin/wine: blocked ("wine" Not
  Opened: Apple could not verify…; the process hung until killed).
  Notarized: `wine --version` at once, from tar and from Archive Utility;
  first wineboot 44 s (AU copy) / 30 s (tar copy), cmd ran; spctl -t
  install "accepted, Notarized Developer ID". Offline first run not
  tested (no way to cut that account's network without affecting the build Mac).
- 2026-11-30: baseline of unsigned builds on the SSD:
  /Volumes/1TB SSD/wmb/baseline-unsigned (wine 10.20, 11.0, 11.22 build1;
  macfixes 11.18 build1, 11.22 build1+2; tarball, SHA256SUMS, build-info,
  tests.json; sha256 checked).
- 2026-11-30: first CI test build (run 46369886550, macfixes 11.22
  build3): check_signing passed under the launchd runner; 553 signed,
  checks passed, notarized (04787408-…, ~3 min), smoke passed; failed
  only on the two fullscreen tests ("screencapture failed": gui-helper
  has no Screen Recording permission, screen was unlocked). regress.sh
  now probes screencapture and skips those tests (commit after b71443c).
  Re-dispatched: run 46382629488.
- 2026-11-30 19:33: second test run 46382629488 failed in check_signing:
  "No Keychain password item found for profile: wmb-notary" (screen
  locked; codesign still worked). The profile isn't in any file-based
  keychain (security find-generic-password finds nothing): notarytool put
  it in the data-protection keychain, closed while the screen is locked.
  0a15cc9: notary_auth passes --keychain login.keychain-db. BLOCKED on the
  user re-saving the profile there (needs the .p8 key, key ID, issuer ID).
  Then: redispatch macfixes 11.22, check the draft, step 4.
  Queue ready (paused): a queue script (launch-queue.sh) + queue.txt (55).
- 2026-11-30 21:49: user saved wmb-notary into login.keychain-db; check_signing passes with the screen locked (after Screen Sharing disconnect). User granted Screen Recording to gui-helper (not yet verified: screen locked). Test run 3: 46403556161.
- 2026-11-30 22:2x: notary profile renamed to `notary` (user made a new
  Developer-role key and saved it with --keychain login; 2f01d5e). Works
  from a GUI job. gui-helper's Screen Recording grant works (screencapture
  from a gui_job, screen unlocked).
- 2026-11-30: test run 46403556161 passed (macfixes 11.22 build3 draft):
  notary.json Accepted (554 ticket entries), BUILD-INFO signature.team
  8VJ5DZRB7T, spctl Notarized Developer ID, README text right, GStreamer
  bin/ gone. same-code vs the trial's re-signed build2: only BUILD-INFO.json
  and README.md differ. Step 3 done.
- 2026-11-30: step 4 done: all 47 draft releases deleted (46 + the test
  draft; list in ~/Library/Caches/wmb-signtrial/releases-before.txt); no
  tags existed. the game-testing session told before and after.
- 2026-11-30: step 5 started: a queue script (launch-queue.sh) (55
  builds; log queue.done; pause with queue.pause).
- 2026-11-30 23:4x: user asked to prioritise building and publishing
  wine-macfixes-11.22-build1. Moved it to second in the queue; run
  46414943198 passed (66/1/0, screen tests ran). Draft checked (sha256,
  notary Accepted, team, spctl, same-code = test build3). Published with
  tools/publish at 1b02c70 (publish fixed in 1b02c70 to skip tests/notary
  json and require Accepted). README status updated (ae831e1); site
  deployed (run 46420145215). Queue: the original launch-queue.sh survived
  the session's task kill, so two ran briefly; the duplicate's wine 10.0
  run was cancelled before it started. One queue now (resume.sh ->
  launch-queue.sh, PID 1645).
- 2026-12-01 (user): 11.23 (wine and macfixes) isn't part of this plan; it
  waits on issue #2 (ntdll-vulkan-bundled-driver port) as separate work.
  Step 5's "latest" means 11.22.
- 2026-12-01 (user): step 3's Gatekeeper check stands as done on macOS 26.7
  (the build Mac, another user account) only. Not repeated on the test laptop (macOS 15); the
  offline first run stays untested. The game check is covered by
  the game-testing session moving every Second Chance bundle onto the published
  macfixes 11.22 build1 (2026-12-01).
- 2026-12-01: the redesigned site is live (site plan finished, 87ec51b);
  build pages show the code signature and link .notary.json.
- 2026-12-01 02:29: wine 10.4 build1 (run 46443981083) failed the smoke
  test: wineboot -u ended after ~5 min with "wine: could not load
  kernel32.dll, status c0000135" from its last process (prefix half made).
  Not reproduced on the same packaged tree: 3 sandboxed runs as smoke.sh
  does them passed (56 s, 10 s, 10 s), one traced run too. Load at the
  time ~13-17. Treated as flaky; attempt 2 of the same run, queue
  restarted behind it with resume.sh. The rerun replaced the failed
  work folder before its log was copied. If it recurs, copy smoke/ first, then look at which process
  fails (i386 or x86_64) and at wineserver startup under load.
- 2026-12-01 02:52: wine 10.4 attempt 2 failed the same way (wineboot
  303 s). Not flaky. Reproduced with the smoke step run as a gui_job
  (a reproducer script, gj-test.sh): exit 53 after 301 s, "run_wineboot boot
  event wait timed out", then "could not load kernel32.dll, status
  c0000135". The same step from a shell in the same GUI session (VS
  Code) passes in 10-56 s. wine 10.3 passes as a gui_job (127 s).
  +server trace: explorer's thread spins on get_thread_input(tid=0),
  always answered with the same locator {id 2, offset 0x178}: the client
  retries a shared-memory input read that never validates
  (get_shared_input via NtUserGetForegroundWindow; explorer and
  wineserver ~43% CPU each). rundll32 (wine.inf install) waits behind it.
  Not the cause: LANG, open-files limit (256 vs 1M), a pending mic
  prompt (none; screen locked). No upstream fix found yet in 10.4..10.5
  commit titles. wine 10.4 parked (queue/parked.txt); queue restarted
  at wine 10.5 (03:3x). Open: why only under gui_job (launchd agent with
  gui-helper as responsible process), and whether 10.5+ share it.
- 2026-12-01 03:53: wine 10.5 build1 (run 46460775268) passed, smoke
  included: the wineboot hang is 10.4 only (10.3 and 10.5 pass).
- 2026-12-01 10:28 (user): wine 10.4 stays parked until the queue is done;
  macfixes 11.22 build2 (host event time fix, 22bfd01) goes at the end of
  the queue. Builds 10.7-10.10 took 60-90 min each (cold ccache for the
  old versions, load ~22); 42 left.
- 2026-12-02: macfixes 11.22 build2 cancelled (user) and taken out of the
  queue; its changes go to 11.23 (`.local/11.23/`). The queue now ends with
  wine 10.11. Step 5 is done when that finishes.
- 2026-12-02 16:42: step 5 done. The last queued build, wine 10.11 build1
  (run 46814825122), passed and was published. The user asked for every
  build to be published as it finished (2026-12-01/02). Result: 54
  releases, all public, no drafts, and the site's v1/builds.json lists all
  54. One publish (wine 10.15, 14:24) failed with HTTP 500 from GitHub and
  was retried by hand. Not built: wine 10.4 (parked, the gui_job wineboot
  hang above), moved to the after-launch plan with the other open items.
  Plan finished.
