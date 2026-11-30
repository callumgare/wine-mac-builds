# First public builds

> **Finished 2026-12-01.** Moved here from the uncommitted plans folder.
> Its builds were superseded by the notarized builds plan (2026-11-30),
> which deleted every draft this plan made and builds the set again,
> signed and notarized. The rest is done: every version pinned, automatic
> detection of new releases, the licence and source checks, immutable
> releases, and the redesigned site (live 2026-12-01). What it left open
> (publishing the drafts, the macfixes backfill, trimming patch `Status`,
> the watchdog and dead man's switch) moved to a new plan. Names of the
> machines and sessions used were replaced with descriptions ("the test
> Mac", "the game-testing session"); the text is otherwise as it was.

> **2026-11-30: superseded** by `2026-11-30-notarized-builds.md`. The launch queue stopped after 23+ of 55 builds; the user then chose Developer ID signed, notarized builds, so every draft this plan made is deleted and the set is built again from build1. The text below is left as it was.

Started 2026-11-28. Informal plan: get from "everything is a draft" to
public builds of every Wine version from 10.0 to the latest, listed on the
redesigned site, with new WineHQ releases picked up automatically.

## Decisions (user, 2026-11-28)

- Every version from 10.0 to the latest, 11.23 included (and whatever comes
  out while this is under way).
- `wine`: every version, release candidates included. `macfixes`: 10.0 and
  11.18 to the latest at launch (changed 2026-11-28 from 10.0, 11.0 and
  11.15+: below 11.18 the winemac patches need rewriting); the rest,
  11.0 and 11.1-11.17 and 10.1-10.20, backfilled after launch (each starts at
  its own build1).
- Naming and the tarball layout are signed off.
- The runner and Tart stay on the SSD. Wine caches on the internal disk are
  cleared out (done 2026-11-28, see Log).
- Automatic detection of new WineHQ releases is built as part of this.
- The pre-launch drafts are deleted so every version starts at build1.

## Steps

0. **CI back.** Start the runner from the SSD
   (detached; launchd can't read the SSD). One test dispatch
   (macfixes 11.22) end to end: build, attestation, sources on ghcr, draft.
   CI last ran 2026-11-19.
   - The host lane (CI's default) has to work on the internal disk: it
     runs as a LaunchAgent, which can't read the SSD. Its full-build work
     (~7 GB) is deleted after each success, and its ccache is capped at
     10 GB, so ~17 GB at peak with 93 GB free. The VM lane keeps
     everything on the SSD but takes about twice as long. Using the host
     lane unless the user says otherwise.
1. **Pre-launch checks.** On the test build: licences, the `-sources`
   asset, SOURCES.json. Decide what "full reproducibility" must mean at
   launch (main plan section 10). Then, right before the first real
   dispatch: delete all drafts (incl. the test one) after checking the game
   testers doesn't download any, and turn on immutable releases and tag
   protection (before the first publish).
2. **Automatic detection.** A scheduled workflow (ubuntu, daily):
   - lists WineHQ's tags (`git ls-remote`) and finds versions newer than
     the newest in `inputs/winehq/`;
   - for each: `tools/pin wine <v>` (gpg, curl, shasum; all on ubuntu),
     commits the inputs file and the VERSIONS change to `main`, and
     dispatches `build.yml` for `wine` (GITHUB_TOKEN may dispatch);
   - `tools/pin macfixes <v>` too; if every copy carried over, a pull
     request with the result (review before building); if some need
     porting, an issue listing them;
   - builds stay drafts until a person publishes (automatic publishing
     waits for the real-programs suite, main plan section 11);
   - open: release candidates. The main plan promises plain builds of
     every release, RCs included, and the site has a release-candidate
     channel. 11.0-rc1..rc5 fall inside 10.0..latest. Recommend: `wine`
     gets RCs, `macfixes` doesn't.
   Also wanted with it (main plan section 7): the watchdog issue and the
   dead man's switch. Can follow launch.
3. **`wine`, every version.** `tools/pin wine <v>` for 10.1–10.19,
   11.0–11.20, 11.23. One probe build of a middle version first (10.10 or
   11.10): older sources with today's toolchain and build patches.
4. **`macfixes` 11.15–11.20, 11.23 and 11.0.** Pin backwards from 11.21
   one version at a time (pin carries every copy that applies without
   fuzz), port what doesn't, compile-check (AGENTS.md "Fixing a bug" 2),
   then 11.0. A patch not worth porting to a version is left out with a
   note in its header.
5. **Build.** Newest first, one at a time, in batches agreed with the game
   testers (they share the test Mac). ~20–35 min per build job with a warm cache.
   Every build's smoke, regress and GL tests pass. All drafts.
6. **Review.** `tools/site.py --include-drafts`, `wrangler dev`, a private
   artifact for the user. Check latest-build logic across channels,
   Patches page ranges, `_redirects` count, and how `site.yml` copes with
   a burst of release events.
7. **Launch.** Merge main into `site-redesign`, merge it into main (site
   deploys, no builds listed), publish the drafts, tell the game tests.
   Then trim build lines from patch `Status:` (site plan).
Also before the macfixes launch builds (the game tests, 2026-11-28): a
resize query in host mode (`winemac-host-windows`). Event
WMH_EV_QUERY_RESIZE_SIZE (window, serial, proposed content frame, WMSZ_*
edge) -> driver sends WM_SIZING -> reply with the serial and the adjusted
frame; host waits ~100 ms, then uses the proposed frame. cnc-ddraw only
enforces its minimum size in WM_SIZING (Old Clock can be dragged below
640x480). Header first, so the game tests can write the host side.

8. **After launch.** Backfill `macfixes` 11.1–11.14 and 10.1–10.20.

## Log

- 2026-11-28: plan written. The test Mac's internal disk cleared from 64 to 93 GB
  free: the quick tree (`wmb-host/work-quick`, 22 GB), `wmb-hostgl`,
  `wmb-c1` and `d3d8loop` deleted; the last host-build outputs (build0 of
  10.0, 11.21, 11.22 and six quick builds) and their logs moved to
  `an archive folder on the SSD`. Kept: `wmb-smoke` (fixed
  path for the mic prompt), `wmb-host/ccache`, `/opt/wmb`, everything in
  `the shared folder` (the game tests' test material). Asked the game tests
  whether it depends on any draft, and for quiet windows on the test Mac.
- 2026-11-28: the game tests: nothing downloads a draft; delete freely. Keep
  the host16 tarball (`a shared folder on the test Mac`,
  their `wine@11.22-macfixes.23`) until the app-embedded driver is in a
  published build. No quiet windows needed.
- 2026-11-28: runner started (log on the SSD).
  Console user is a Screen Slots user; the user's GUI session is in the background.
  Test dispatch macfixes 11.22 host lane: run 46016945407 (build16).
- 2026-11-28: detection done (dc4ad98): tools/new-releases + .github/workflows/detect.yml,
  daily 05:17 UTC. Tested in a scratch clone (11.22 dropped from both
  flavours: wine pinned, committed, pushed, build dispatched; macfixes branch
  + review issue) and once on GitHub (run 46017707111: "No new WineHQ
  releases"). Not exercised: the not-carried path. RCs: wine yes, macfixes no
  (WINE_FLAGS in the workflow), pending the user's answer.
- tools/pin reuses sha256s already pinned for the same Gecko/Mono URL (no
  re-download). Step 4 needs `tools/patch extend --from <version>`: extend
  carries only from the nearest EARLIER version, so pinning macfixes 11.20
  would carry from 10.0, not 11.21.
- Pre-existing patch_header.py warnings on d3dx9-wordbreak-progress
  (2078): "b/dlls/d3dx9_36/font.c has no 'diff --git' line before it" and
  "Status runs to 18 lines". Fix before launch.
- 2026-11-28: pinning wine 10.1-10.19, 11.0-11.20 (oldest first), RCs held.
- 2026-11-28: step 0 done: test build macfixes 11.22 build16 (run 46016945407)
  passed; all assets, provenance + SBOM attestations, regress 64/3/0.
- 2026-11-28: wine pinned for all 44 versions 10.0-11.22 (fe95285).
  vulkan-portability-enumeration hand-ported for 10.15 and 10.19;
  tools/patch extend now carries from both neighbours (replaces the
  planned --from). Probe build wine 10.15: run 46022777492.
- 2026-11-28: licences (step 1): build16's only gap was GStreamer.framework.
  f3c2382: its source copy (cerbero-1.28.1 bundle + cerbero 0fb3d609 +
  gstreamer de557ba3 archives + frei0r/libdvdnav/libdvdread/svt-jpeg-xs,
  which the bundle leaves out though they ship) and seven missing licence
  texts (LICENSES/GStreamer.framework-additions/). First exercised by wine
  11.22, run 46024697220 (its publish job pushes the ~0.8 GB copy).
- 2026-11-28 (user): release candidates: yes for wine (11.0-rc1..rc5 pinned
  and built with the rest; detect.yml already picks up new RCs for wine).
  macfixes skips them.
- 2026-11-28: wine 10.15 probe FAILED only in the smoke audio probe (timeout
  after "sound plays" started); window/Vulkan/media fine. Likely the 10.x
  CoreAudio hang on macOS 26 (main plan, 2026-11-19), intermittent then.
  Rerun (attempt 2) to count. A UserNotificationCenter prompt has been
  pending in the user's background session since 2026-11-27 16:47 (before
  build16 and wine 11.22, which both passed audio); Screen Slots shows no
  picture of that session while a Screen Slots user has the console, so not dismissed.
- 2026-11-28: wine 11.22 build2 (run 46024697220) passed: pushed
  source/gstreamer.framework:1.28.1 (public, anonymous pull works);
  LICENSES/GStreamer.framework-additions/ present.
- Lesson: CI runs don't notify; start a background watcher on each dispatch.
- tools/patch extend: tries copies nearest version first; flags patches
  only one neighbour applies (both directions). macfixes 11.20 first try:
  45 carried, 12 ended (Needed until), 9 to port (ntdll-msync,
  ntdll-simulate-writecopy, ntdll-d3dmetal-code-regions,
  setupapi-diablo4-gpu-luid, winemac-fwd-compat-gl-context,
  kernelbase-cef-append-flags, kernelbase-commandline-append,
  ntdll-map-exec-then-mprotect, ntdll-export-wine-unix-call); only-11.21:
  winemac-raw-client-surface-backing, ntdll-wow64-teb-top-down,
  winemac-centre-fullscreen-gdi, ntdll-rosetta-refuse-ldt-entries;
  only-10.0: kernelbase-nvngx-d3dmetal. Undone while the RCs were pinned;
  redo after.
- 2026-11-28: wine 10.15 probe failed 2 of 2 in the audio probe, printing
  nothing but dyld lines: the AGENTS.md sign of a pending mic prompt
  blocking the Wine process that raised it. A UserNotificationCenter
  prompt has been pending in the user's background session since
  11-27 16:47; Screen Slots has no picture of it (a Screen Slots user has the console).
  Asked the user to answer it. 11.x passes (its audio setup evidently
  doesn't open the input); every 10.x build will hit this until answered.
- macfixes pinned: 11.20 (d56ec01), 11.19 (f5935db), 11.18 (e2813f8). Each
  has the same 51 patches as 11.21. Ports: msync (protocol version per
  version), simulate-writecopy, cef-append-flags, commandline-append,
  winemetal-stub, export-macdrv-functions (context only). checks failed
  on d56ec01/f5935db (cef hunk macOS patch takes, GNU doesn't): fixed in
  e2813f8 with refresh --force. Building GNU patch locally was denied by
  the permission classifier: CI is the GNU check.
- 11.22 has 11 patches 11.21 lacks (host mode etc., written for 11.22
  only); older macfixes versions follow 11.21. Tell the user.
- Another session on this repo took the WMH_EV_QUERY_RESIZE_SIZE
  change (the game tests asked it); shared working tree, stage by name.
- 2026-11-28: macfixes 11.17 is where porting turns into rewriting. 11.18
  changed winemac's C interface from opaque macdrv_view to typed
  WineContentView *, and its GL code to client surfaces. Below 11.18:
  winemac-export-macdrv-functions (DXMT option, no known programs) needs a
  rewrite, and winemac-raw-client-surface-backing has no client surface to
  fix (does the bug exist in 11.17? needs analysis and a White Wolf run).
  9 of 51 didn't carry at 11.17; msync, simulate-writecopy (startup code
  changed: startup_info_size = server_init_process()), cpu-count-cap, bc7
  ported. WIP in `git stash` ("macfixes 11.17 WIP ").
  Asked the user: launch macfixes 10.0 + 11.18-11.23 and backfill 11.0 and
  11.15-11.17, or keep porting.
- CI builds held: another session on this repo runs a host quick build of macfixes
  11.22 (~75 min from ~12:30 AEDT); host.sh shares ~/Library/Caches/wmb-host
  (rsync --delete of repo/), so a CI build mid-run would break it. Later:
  give each host.sh run its own repo copy.
- 2026-11-28 (user): macfixes launch set = 10.0 + 11.18-11.23. 11.0 and
  11.15-11.17 go to backfill. 11.17 WIP saved as
  .local/wip/2026-11-28-macfixes-11.17-wip.patch (and in git stash).
- 2026-11-28 12:20: the user confirmed the pending dialog was '"wine" would
  like to access the Microphone'; dismissed it (Don't Allow) through Screen
  Slots after wait_for_slot. Re-run the wine 10.15 probe once
  another session on this repo's quick build is done, to confirm it was the cause.
- 2026-11-28 12:40 (b35241e): host.sh stages a repo copy per run
  (repo-<mode>-<pid>, removed at exit), so quick builds and CI host builds
  no longer share repo/. Their work dirs were already separate (work-quick,
  work-build). Still holding CI until the other session's quick build ends (~13:25), to
  avoid the two competing for CPU and the GUI session. The the other session build itself
  runs from the other session's worktree with the old host.sh, using the old shared repo/;
  delete ~/Library/Caches/wmb-host/repo once it's done. The 10.15 re-probe
  must be a new dispatch (a rerun keeps the old SHA, and the old host.sh).
- 2026-11-28 (user OK'd): immutable releases enabled, and tag ruleset
  28273377 "Release tags can't move or be deleted" (refs/tags/wine-*:
  deletion, update, non_fast_forward; creation allowed, no bypass). Draft
  creation (build.yml) and tools/publish (creates the tag on publish) are
  unaffected. A broken published build gets fixed by a new build number.
- 2026-11-28 12:42: the game-testing session wants the test Mac's console for ~30 min (a
  fullscreen Old Clock check). Told them: start after ~13:20 (end of the
  10.15 build's smoke and regression run). I hold the next dispatch until
  they say they're done. For later screen checks, they message me and I
  hold the queue between builds.
- 2026-11-28 13:03: wine 10.15 build1 (run 46094216765) passed, audio probe
  included (12 s): the earlier failures were the mic prompt. The per-run repo
  copy (b35241e) worked and was removed. Regress 0/0/0 is normal for wine
  (tests belong to macfixes patches).
- 2026-11-28 13:10: deleted all 41 drafts (the 40 pre-launch ones plus wine
  10.15 build1). No releases or tags remain; every build starts at build1.
  Launch queue: scratchpad launch-queue.sh (one dispatch at a time, newest
  first, interleaving macfixes and wine; pauses while queue.pause exists;
  log in queue.done; stops at the first failure). Started paused for
  the game-testing session's console check.
- 2026-11-28 13:12: the game-testing session done (console was locked; they'll ask again for a gap). Queue unpaused; macfixes 11.22 build1 is run 46096937274.
- 2026-11-28 13:35: macfixes 11.22 build1 (run 46096937274) failed: fullscreen-gdi/gl-centred 'screencapture failed', console the user's but locked. Fixed (904c604: host.sh skips screen tests on a locked screen, via IOConsoleUsers CGSSessionScreenIsLocked). No draft made; queue restarted.
- 2026-11-28 14:47: queue: macfixes 11.22, wine 11.22 and macfixes 11.21 build1 passed (~20-26 min each); wine 11.21 running. the other session added winemac-resize-size-unlocked (9abc23a, 11.22 only); the other session will ask for macfixes 11.22 build2 once the game-testing session confirms it with Old Clock.
- 2026-11-28 15:05: queue paused for the game-testing session's ~25-min no-load gap (Iji in a slot), after wine 11.21. the other session confirmed winemac-resize-size-unlocked (103d82c): dispatch macfixes 11.22 build2 by hand after the gap, keep the queue paused until it's done, then unpause.
- 2026-11-28 15:27: wine 11.21 build1 passed (42 min, shared load). Gap for the game-testing session started 15:27; queue paused.
- 2026-11-28 15:5x: the game-testing session done (Iji quit checks pass when quiet; CI load was the cause of their failures). macfixes 11.22 build2 dispatched from 103d82c (run 46108020600); watcher unpauses the queue if it passes.
- 2026-11-28 16:01: macfixes 11.22 build2 passed (64/3/0); queue unpaused.
- 2026-11-28 16:05: the other session is porting winemac-resize-size-unlocked to macfixes 10.0 and 11.18-11.21. macfixes 11.21 and 11.20 build1 are built without it; queue build2 for those once the other session pushes. 11.19/11.18/10.0 pick it up if the port lands before their dispatch.
- 2026-11-28 16:2x: the other session pushed the winemac-resize-size-unlocked ports (acc62fe). Dispatching macfixes 11.21 and 11.20 build2 once acc62fe's checks pass (outside the queue script; watch them separately). 11.19/11.18/10.0 build1 will come from acc62fe or later.
- 2026-11-28 17:31: macfixes 11.21 build2 (17:08) and 11.20 build2 (17:31) passed, from acc62fe (with the port). macfixes 11.20 build1 passed 16:45. Queue on wine 11.20. Drafts so far: wine 11.22/11.21 build1, macfixes 11.22/11.21/11.20 build1+build2 (build1s of macfixes are superseded; delete them before publishing? or publish both).
- 2026-11-28 19:33: macfixes 11.18 build1 (run 46125706940) failed to compile: winemac-export-macdrv-functions@11.18 used 11.19's MTLDevice_id (11.18: id_MTLDevice) and d3dmetal_objc.m included macdrv.h, which 11.18 can't include from ObjC. Fixed in 3976261 (syntax-checked). Queue: wine 11.20, macfixes 11.19, wine 11.19 passed before it. Restart the queue after 3976261's checks pass.
- 2026-11-28 20:05: macfixes 11.18 build1 (run 46126808397) compiled but
  failed gl-core-context (51/3/1): 11.18's winemac still refuses 3.2-4.1
  core without the forward-compatible flag; 11.19 dropped the check. The
  patch said "Wine 11" doesn't need it. e3e8cd7: winemac-fwd-compat-gl-context
  @10.0,11.18 (same hunk, fuzz 0, syntax-checked), header and test say
  "11.18 and earlier". BACKFILL: 11.0-11.17 need it too (check it carries).
  Queue restarts after e3e8cd7's checks pass.
- 2026-11-28 20:11-23:47: macfixes 11.18 build1 passed (with e3e8cd7), then
  wine 11.18, 11.17, 11.16, 11.15, 11.14, 11.13 build1.
- 2026-11-28 23:49: wine 11.12 build1 (run 46146369192) stopped in configure:
  libpcsclite not found with --with-pcsclite. Only 11.12's configure.ac has
  the broken check (WINE_PACKAGE_FLAGS, macOS fallback unreachable); fixed
  upstream in 11.13 by e5c902a4. d094c4d: build-set patch
  configure-pcsc-framework@11.12 (verbatim backport). Queue restarts after
  its checks.
- 2026-11-29 02:41: wine 11.12 (with d094c4d), 11.11, 11.10, 11.9, 11.8 build1 passed. Queue paused for the game-testing session's ~45-min console window (Old Clock R1, Iji, ScummVM), from 02:41; unpause (rm queue.pause) when they say done.
- 2026-11-29 12:18: queue sat paused 02:41-12:18 (the game-testing session's window lapsed at ~03:10 with no 'done'). Granted a new ~20-min console window to the game-testing session  for the user's real-mouse Old Clock test. Next time: if a window overruns by 30 min with no word, ask the session, then resume.
- 2026-11-29 12:2x: the game-testing session done (windows 02:57-03:10, 12:17-12:18; test moved to the dev Mac). Queue unpaused. They restarted a wedged diskimagesiod (~02:45); only the VM lane uses hdiutil, host lane unaffected.
- 2026-11-29 14:03: wine 11.7 (run 46210634454) cancelled by GitHub: runner
  "Failed to create broker session: Internal Server Error" 14:01-14:30
  (GitHub-side outage). The build was slow (still compiling at 14:09, ~1h50m;
  the test Mac loaded). host.sh's EXIT trap deleted repo-build-<pid> while the
  LaunchAgent kept going, which then failed at package.sh. Loose end: on
  cancel, host.sh should boot out the job before removing the repo copy.
  The queue job died with the previous Claude session. No draft for 11.7.
- 2026-11-29 14:48: the game-testing session runs pointer checks in a Screen Slots user
  ~14:50-15:50. Queue held until they say done (or I ask at ~16:20). Then
  restart launch-queue.sh (it skips successes; wine 11.7 is next).
- 2026-11-29 16:21: the game-testing session done; queue restarted: 16:21 started wine 11.7 run 46228784210
- 2026-11-29 19:03: wine 11.7, 11.6, 11.5 build1 passed; wine 11.4 (run
  46237926708) failed the smoke audio probe (120 s, only dyld lines). A
  UserNotificationCenter layer-8 window is pending (the mic prompt, by the
  usual signs), but the user's console is LOCKED: the Screen Slots view
  shows only the lock screen, so it can't be dismissed without the user.
  TCC log shows kTCCServiceMicrophone requests at 19:04-19:05 (client names
  private). Unclear why smoke's fixed folder asked again (TCC reset? another
  session's Wine run?). Queue stopped; 23 of 55 done (plus macfixes 11.22, 11.21, 11.20 build2 by hand), 32 left (wine 11.4 next).
  Waiting on the user to unlock the test Mac (or OK the VM lane for the rest).
- 2026-11-30 02:14: the UserNotificationCenter window was gone (answered or timed out; console still locked). Queue restarted: 02:15 started wine 11.4 run 46277324470
- 2026-11-30 05:10: wine 11.4, 11.3, 11.2, 11.1, 11.0 build1 passed; wine
  11.0-rc5 (run 46291227624) failed the audio probe: mic prompt again
  (console unlocked this time; dismissed via Screen Slots, Don't Allow, 05:11).
  CAUSE: the TCC entry for ~/Library/Caches/wmb-smoke/wine/bin/wine has a
  csreq of `cdhash H"85badf2e..."`: bin/wine is ad-hoc signed by the linker,
  so each build whose launcher bytes differ is a new client and asks again.
  Fixed smoke folder only helps while bin/wine stays byte-identical.
  Fix idea: make a fixed, built-once, non-platform helper the LaunchAgent's
  process, which spawns (not execs) the smoke's wine, so TCC attributes the
  request to the helper (bash is a platform binary and is skipped). Test it.
  Queue restarted 05:1x at wine 11.0-rc5.
- 2026-11-30 05:25: 2df01a2: gui_job runs every LaunchAgent job under
  build/gui-helper.c (built once into ~/Library/Caches/wmb-gui-helper; keep
  it). Tested via gui_job: one prompt for "gui-helper" (denied 05:18); then
  wine re-signed to a new cdhash, fresh prefix: no prompt, sound played.
  The running rc5 build uses the old code, but its wine cdhash was denied at
  05:11. Every build dispatched from now on uses the helper.
