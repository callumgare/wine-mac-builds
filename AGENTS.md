# Working on this repo

Notes for agents and people developing and testing wine-mac-builds. What the
project is and how to use a build: [README.md](README.md).

If `.local/AGENTS.md` exists, read it and follow it as well. It holds what's
specific to one person's setup (machines, accounts, who else is testing).
`.local/` is git-ignored, and it's where uncommitted notes go.

Keep both files current. When something here turns out wrong or out of
date, fix it. When a debugging technique, test method or process is adopted,
add it to the right file in the same piece of work. This file takes what
anyone working on the repo can use. `.local/AGENTS.md` takes what belongs to
one setup: machine names, accounts, other sessions, and concepts from other
projects.

## Plans

- Draft and in-progress plans go in `.local/plans/<ISO date>-<short
  name>.md`, for example `.local/plans/2026-11-17-quick-builds.md`.
- When a plan is finished, move it to `docs/finished-plans/` and commit it.
- Draft and in-progress plans may be updated as the plan progresses, but a
  finished plan is a record of the work as it was done, and of the
  project as it was then. Don't keep it up to date. If it has to change,
  leave the text as it was and add a dated note to it that says what
  changed and why the plan needed updating.

## Layout

- `wmb` is the one entry point, locally and in CI: `./wmb build <flavour>
  <version>`, `./wmb vm build …` (the same in a fresh Tart VM),
  `./wmb host build …` (the same on the Mac in the user's GUI session, which
  is how CI makes releases, signed and notarized; identical to a VM build
  apart from `BUILD-INFO.json` and the code signatures), `./wmb vm quick …`
  (a test build; see below), `./wmb regress --tree <dir>`. Each builds
  `macos-x86_64` unless `WMB_ARCH=arm64` says `macos-arm64`, which needs
  macOS 27 and the arm64 toolchain (see Signing for `WMB_LOADER_IDENTITY`;
  in a VM, the Mac running it needs macOS 27 too). build.yml builds each
  platform the flavour lists, one after the other, under one build number,
  and `tools/publish <build name>` publishes them together.
- `flavours/` defines each flavour: its base, its patch sets
  (`PATCH_SETS`), the Wine versions it's built for (`VERSIONS`) and, per
  version, its platforms (`PLATFORMS_<version>`, default x86_64 only).
  `inputs/<base>/<version>.sh` pins a version's sources. `tools/pin
  <flavour> <version>` adds a version. New WineHQ releases are found
  daily by `.github/workflows/detect.yml` (`tools/new-releases`): it pins
  them for `wine` on `main` and starts their builds, and pins them for
  `macfixes` on a `pin/macfixes-<version>` branch with an issue to
  review it, or an issue listing the patches to port.
- `patches/<base>/<set>/<NNNN>-<name>/<name>@<versions>.patch`: each patch,
  one file per copy, in patch sets. The layout, the header format and the
  rules are in [patches/README.md](patches/README.md).
  `build/patch_header.py` checks them, and builds fail without valid ones.
  `build/patches.py` lists the copies a build applies. Refer to patches by
  name (`ntdll-rosetta-mxcsr`), not by number.
- `components/`: software a flavour bundles and builds from source with
  Wine (FEX and DXMT on arm64), listed per platform and version in the flavour file
  (`BUNDLE_<arch>_<version>`), with our patches to it; built by
  `build/components.sh` after the compile, checked by
  `build/components.py check`. See [components/README.md](components/README.md).
  `WMB_UNLISTED_PLATFORM=1` builds a platform the flavour doesn't list yet
  (local builds only), to test it before the flavour lists it.
- Standalone components (cabextract) are built on their own with
  `./wmb standalone <name> <version>` and pushed to GitHub's container
  registry by `.github/workflows/standalone.yml`, not released; see
  components/README.md.
- `mirrors/`: other projects' files we host unchanged because the original
  is gone (an otvdm CI build), pushed to the same registry by
  `.github/workflows/mirror.yml`. See [mirrors/README.md](mirrors/README.md).
- `tests/regress/`: one small program per bug a fix guards against. See
  [tests/regress/README.md](tests/regress/README.md).
- `build/`: the build steps (compile, package, smoke, regress, manifest,
  check, archive) and the VM runner.
- `tools/site.py` generates the website; its pages, stylesheet, script and
  fonts are in `tools/sitegen/`.

## Signing and notarization

- `build/sign.sh` signs every Mach-O file as the last step of packaging.
  With `WMB_SIGN_IDENTITY` (CI's host builds) it's that Developer ID, with
  the hardened runtime and a secure timestamp; the four programs get
  `build/entitlements.plist`. Otherwise it's ad hoc: always for quick
  builds and in VMs. GStreamer.framework is signed inside out (its files,
  then the framework), never with `--deep`, which leaves the code in its
  `lib/` and `libexec/` unsigned.
- `build/notarize.sh` sends the Mach-O files to Apple while the archives
  are written and the tests run, and writes `<build ID>.notary.json`.
  build.yml releases nothing without `"status": "Accepted"` there. When
  Apple's service fails or times out, `./wmb notarize <build .tar.xz>`
  (in the GUI session) tries again without a rebuild.
- Both need the login keychain, which is unlocked only in the user's GUI
  session: run them in a `gui_job` (lib.sh), as host builds do. From SSH
  codesign and notarytool fail ("User interaction is not allowed",
  keychainLocked). `check_signing` (lib.sh) tries both before the compile.
  The notary profile must be saved into the login keychain
  (`xcrun notarytool store-credentials notary --key <AuthKey.p8>
  --key-id <id> --issuer <issuer> --keychain
  ~/Library/Keychains/login.keychain-db`). Saved without `--keychain` it
  goes to the data-protection keychain, which macOS closes while the
  screen is locked: notarytool then says "No Keychain password item found
  for profile" (meeka, 2026-11-30), though codesign still works.
- Builds are compared with `tools/same-code A B`, which leaves the code
  signatures out. A signed tree and an ad hoc one of the same build match
  (wine and macfixes 11.22, 2026-11-30). Byte comparisons of the main
  archive no longer work: each signature carries a timestamp.
- Gatekeeper's view of a file: `spctl -a -t install -vv <file>` ("source=
  Notarized Developer ID"). `-t exec` rejects any loose program, notarized
  or not. A shell whose terminal is listed under Developer Tools (System
  Settings, Privacy & Security) is exempt from Gatekeeper, so run the
  check that matters, a downloaded and quarantined archive, as a user
  without that. Right after notarization a file can still read
  "Unnotarized Developer ID" for a few minutes, though the notary log's
  `ticketContents` lists its cdhash: Apple's ticket hadn't reached
  Gatekeeper's online lookup yet (cabextract 1.12 arm64, 2026-12-11,
  under 5 minutes). `codesign -vvv --check-notarization -R=notarized
  <file>` asks the same lookup.
- `build/wine-arm64.provisionprofile` is for arm64 builds (`macos-arm64`,
  `WMB_ARCH=arm64`). From 11.23, WineHQ wraps the ARM64 loader in
  `wine.app` and signs it with
  `com.apple.developer.cross-architecture-support`, a restricted
  entitlement that needs a provisioning profile (`PROVISIONING_PROFILE` in
  configure, which compile.sh passes). This profile is a Developer ID
  profile for App ID `au.gare.callum.wine`, and grants that entitlement.
  It isn't secret: every ARM64 build ships a copy as
  `wine.app/Contents/embedded.provisionprofile`. `wine.app` must be signed
  with identifier `au.gare.callum.wine` and the certificate the profile
  names, which expires 2027-12-30; a renewed certificate needs a new
  profile. Read it with `security cms -D -i <file>`. Without the profile,
  macOS kills a program that has the entitlement as it launches (exit
  137; meeka, macOS 26.7.2, 2026-12-02). An ad hoc `wine.app` is killed
  the same way, so in builds that are otherwise ad hoc (quick, local, VM)
  sign.sh signs `wine.app` alone with `WMB_LOADER_IDENTITY` (that Developer
  ID; no hardened runtime), which needs the GUI session's keychain like
  any Developer ID signing. Without it the build's `wine.app` stays ad hoc
  and can't run. A VM has no keychain: there sign.sh leaves `wine.app` as
  a tar file in the shared folder (`sign/<run>/`), vm.sh signs it on the
  host with `WMB_LOADER_IDENTITY` and answers with a new file (a new name,
  as virtiofs can serve a replaced file's old contents), and the build
  carries on. package.sh sets `wine.app`'s `CFBundleIdentifier`;
  sign.sh signs it as a bundle, last, with
  `build/entitlements-loader.plist`.
- WineHQ's ARM64 loader needs macOS 27 (its README; the loader is linked
  `-x86_64_layout_emulation`). On macOS 26.6 `wine.app` starts and dyld
  fails to map the shared cache ("syscall to map cache into shared region
  failed"; Tart guest, 2026-12-03); in a macOS 27.0 Tart guest it runs.
  arm64 toolchains and builds therefore target 27.0 and are built on
  macOS 27: dyld refuses to run configure's test programs on an older
  macOS.

## Fixing a bug

1. Reproduce it with a released build before changing anything. Unpack the
   tarball into a temporary folder and use a throwaway `WINEPREFIX` there.
   For a quiet run, set `WINEDLLOVERRIDES="winedbg.exe=d;mscoree=;mshtml="`.
   Then check WineHQ's master for a fix before writing one: if it's there,
   backport that commit. [patches/README.md](patches/README.md), "Writing a
   patch", lists what a patch needs to be worth keeping: what to check
   before writing it, the set it belongs in, and what its header and test
   must show.
2. Write the patch for the version where the bug was seen, and only that one.
   A new patch: `tools/patch new <set> <name> <version>` makes its folder,
   with the next free number in the set's range, and a header to fill in.
   Pick the set by why a flavour would take the patch (each set's README
   says what qualifies). A change to an existing patch that covers several
   versions: `tools/patch split <name> <version>` first gives that version
   its own copy.
   Port it to any newer versions the flavour lists once it's confirmed (the
   regression suite plus the run that showed the bug). Don't backport new
   patches to older versions unless the user asks for it or there's a
   specific reason (say what it is in the commit message); later Wine
   versions get the patch from `tools/pin`. A port that applies can still fail to
   compile: Wine's own APIs change between versions (10.0's
   `NtSetLdtEntries` takes two `LDT_ENTRY` values, 11.x's six `ULONG`s). So
   compile the changed files before queueing the build. For PE files,
   `<arch>-w64-mingw32-clang -fsyntax-only -D__WINESRC__ -I<module dir>
   -Iinclude -Iinclude/msvcrt` in the patched source catches that without
   configuring. It fails for modules that include headers generated from
   `.idl` files (`wtypes.h`, or a module's own, such as msi's
   `msiserver.h`): an unbuilt tree doesn't have them, and another
   version's generated headers clash. For those, check that what the
   patch calls already exists in that version, and leave compiling it to
   the build. Unix-side files (`dlls/ntdll/unix`) can be checked with
   `clang -arch x86_64 -fsyntax-only` and the flags `make -n` shows in a
   configured tree, borrowing that tree's `config.h`. When they include
   `.idl`-generated headers (winemac.drv does), generate them in the
   unbuilt tree's `include/` with the configured tree's `tools/widl/widl
   -I. -h -o X.h X.idl`, repeating until none is missing; copying that
   tree's generated headers instead clashes (`IActivationFilter`, 10.15's
   against 11.22). winemac.drv's files check with `-D__WINESRC__
   -DWINE_UNIX_LIB -D_DARWIN_C_SOURCE -I. -I../../include`. Then build the ports
   together. Each
   full build takes over an hour, and a fix whose premise turns out wrong
   costs one build instead of several.
3. Test it with a quick build before queueing a full build:
   `./wmb vm quick <flavour> <version>`. It runs in a VM kept for quick
   builds, patches the source from the current inputs, copies in only the
   files whose contents changed, and compiles only what they affect. It
   skips the debug symbols, and takes only the test programs of the modules
   that changed, plus any named in `WMB_TESTS="user32 winemac.drv"`
   (`wine x86_64-windows/user32_test.exe win` runs one). The first quick
   build of a version compiles everything. Quick builds aren't for release.
   `./wmb host quick <flavour> <version>` does the same quick build on the
   Mac itself, run in the user's GUI session as a LaunchAgent (the smoke
   test opens windows), with its work on the internal disk
   (`~/Library/Caches/wmb-host`, about 7 GB per version). It needs the
   toolchain installed in `/opt/wmb` and a user logged in. A change to
   one DLL took about 6 minutes there, OpenGL tests included. Neither
   kind of quick build runs the regression suite: run a new test yourself
   with `WMB_REGRESS_ONLY=<name> ./wmb regress --tree <unpacked build>` (in
   a GUI session, for tests that open windows). From SSH,
   `WMB_REGRESS_ONLY=<name> build/hostgl.sh <build .tar.xz>` runs it in
   the GUI session of the user you log in as.
   For one changed `.so` or `.dll`, you can also rebuild it in a configured
   tree and swap it into a copy of the last release (`cp -c` makes an APFS
   clone). Then refresh the directories you touch from the release's
   `-sources` asset first. A stale tree gives results that belong to
   neither build. A `.so` built in the tree lacks the
   `@loader_path/../../` rpath packaging adds to every
   `lib/wine/x86_64-unix/*.so`, through which Wine finds the bundled
   libraries by leaf name: add it with `install_name_tool -add_rpath
   @loader_path/../../ <file>`, or a swapped win32u.so can't find FreeType.
   Run that make with `MACOSX_DEPLOYMENT_TARGET` set as the build sets it
   (the toolchain's `DEPLOYMENT_TARGET`, 10.15). Without it the objects
   target the running macOS (`minos 26.0`), and if the tree is a quick
   build's (`work-quick`), they stay there: the next quick build links
   them in and fails its static checks ("minimum macOS 26.0, newer than
   10.15"). `otool -l <file.o> | grep minos` finds them; delete those
   objects so make rebuilds them.
4. Write a regression test that fails without the fix. Run it with
   `WMB_REGRESS_ALL=1` on the plain build of the same version. Check it
   compiles with llvm-mingw as well as Homebrew's mingw, since their headers
   default to different Windows versions. A test that passes either way
   guards nothing.
5. Update the patch header's `Status:` after each confirmation or
   measurement: a game run, a test that fails without the patch, n of m.
   Say plainly what was and wasn't shown. A build that carried the patch
   and passed its smoke test and regression suite needs no line: the site
   lists each build with its patches and test results. Keep it to one
   dated line per version and event; the investigation's story goes in
   the commit message.

## Testing

- `./wmb regress --tree <unpacked release>` runs the suite on any build.
  It compiles the tests with the MinGW compilers on PATH; without them every
  test reports "didn't compile". The toolchain's are in
  `/opt/wmb/toolchains/<id>/libexec/llvm-mingw/bin`. Tests that open
  windows need the user's GUI session: from a shell without one, run them
  through `build/hostgl.sh` with `WMB_REGRESS_ONLY=<name>`.
  Tests with `Screenshot:` take over the screen for a few seconds each.
  `WMB_REGRESS_NO_SCREEN=1` skips them on a Mac someone is using.
- Build VMs have no accelerated OpenGL, so GL tests skip there: the
  guest's virtual GPU (`AppleParavirtGPU`) names no OpenGL bundle
  (`IOGLBundleName`), so macOS offers only its software renderer, which
  Wine's Mac driver doesn't take. Metal tests skip there too
  (`needs-real-gpu`): a frame `dxmt-d3d11` drew on the paravirtual GPU
  ended up in a page the guest had given to another file's cache, and the
  tests after it failed (macOS 27.2 guest, 2026-12-04). `./wmb vm build`
  and `./wmb vm quick` therefore run both on the host afterwards
  (`build/hostgl.sh`; `WMB_VM_HOST_GL=0` skips it). The host needs a GUI session for the
  user running the build, and screen-taking tests only run with
  `WMB_HOSTGL_SCREEN=1`.
- Some Rosetta behaviour differs between macOS versions (see the suite's
  README). Note which macOS a result came from.
- Rare or timing bugs need counts, not single runs. Compare builds on the
  same games, in the same session and on the same Mac. Report "n of m"
  launches, not "works".
- The website: `python3 tests/site/check.py` generates it from made-up
  releases (`tests/site/make-releases.py`, no network) and checks the HTML,
  links, assets, `_headers` and `_redirects`; `--keep <dir>` leaves the
  site there, and `--site <dir>` checks one generated already. Their patch
  entries are real: `tests/site/sample-patches.json`, which
  `tests/site/sample-from-recipe.py <checkout>` rewrites from the recipe's
  patches. After a change that adds builds.json keys, add them with
  `check.py --write-keys`. Preview with `python3
  tests/site/make-releases.py` (it writes `tests/site/releases.json`), then
  `python3 tools/site.py --out site --releases tests/site/releases.json
  --metadata tests/site/metadata --include-drafts` (or the real drafts:
  `GH_TOKEN=… python3 tools/site.py --out site --include-drafts`) and
  `npx wrangler dev`, which applies `_headers`,
  `_redirects`, the trailing-slash handling and the 404 page as Cloudflare
  does (`python3 -m http.server` does none of these). Headless Chrome's
  window can't be narrower than about 500 px, so for phone-width
  screenshots set the width over the DevTools protocol
  (`Emulation.setDeviceMetricsOverride`, with `Emulation.setEmulatedMedia`
  for `prefers-color-scheme`) rather than with `--window-size`.

## Debugging techniques that have worked

- To check whether a compiler or flag change (ccache, debug-info flags)
  changes the output, rebuild a few PE modules in the quick VM's configured
  tree instead of running two full builds. Override the compiler and flags
  on the make command line (`x86_64_CC=…`, `i386_CFLAGS=…`; the Makefile
  sets them), clear the files in each module's `<arch>-windows/` folder
  (not the folder: only configure makes it), build the module's `.dll`
  targets, and `cmp` the DLLs and PDBs. Seconds instead of two hours.
  Include modules that compile the same sources in different folders
  (vcomp, vcomp90 … vcomp140), and check that the old flags fail.
  Arguments makedep wrote into the Makefile (winegcc's `--cc-cmd`) don't
  change this way.
- When two builds differ in a component (`tools/same-code`), `cmp -l` the
  file and map the offsets to sections (`otool -l` for Mach-O,
  `llvm-objdump -h` for PE) before guessing. Found this way (macfixes
  11.23 arm64, 2026-12-04): PE files linked in MinGW mode carry the build
  time in their header and debug directory (`-Wl,-Xlink=-Brepro`); Apple's
  `metal` records a shader's absolute path in its `.air` whatever the
  prefix maps say (compile from stdin); and ld gives `objc_msgSend` two GOT
  slots when code both calls it directly and uses selector stubs, and the
  stubs don't always pick the same one (`dyld_info -fixups` shows both;
  `-fno-objc-msgsend-selector-stubs`).

- Before symbolicating an address in one of Wine's own `.so` files from
  someone else's run, get that process's load address (`vmmap <pid>` while
  it's still running). Libraries injected into it (`DYLD_INSERT_LIBRARIES`,
  plugins) move everything after them, so a base taken from your own test
  process gives a plausible but wrong function. An address that falls in
  the middle of an instruction is the sign.
- Symbolicate a crash address in a system library by asking any process of
  the same architecture: `arch -x86_64 /bin/sleep 20 &` and then
  `atos -p <pid> <addr>`. The shared cache sits at the same address in every
  process until the next reboot.
- Instrumenting `winemac.so` (or another Unix-side module) with
  `fprintf(stderr, …)` reaches the log even through `wine start /wait`.
  Wine debug channels are subject to `WINEDEBUG`.
- An environment variable that must reach every Wine process before any
  framework loads (e.g. `NSZombieEnabled`) can be set at the top of `main()`
  in `tools/wine/wine.c`, the installed `bin/wine` launcher. Note that
  `loader/main.c` is the build-tree loader, not the one that ships.
- A thread ntdll starts itself with `pthread_create` (a watcher, not a Wine
  thread) has no TEB. On 10.0, `MESSAGE`/`TRACE` from it
  (`wine_dbg_printf`) hang; 11.x copes. Use `write(2, ...)` there. Found
  with `sample <pid>` on a process that should have exited: the thread
  sat in `wine_dbg_printf` (`ntdll-exit-with-server`'s 10.0 copy).
- A kernel panic "Cannot grow ipc space beyond IVAC_ENTRIES_MAX. Some
  process is leaking vouchers" in `oahd` (Rosetta's daemon) comes from
  launching many x86_64 processes, not from Wine itself. On macOS 27.2.1
  oahd keeps a send right to a new Mach voucher for every translated
  process launched (`sudo lsmp -p <oahd pid>`, type VOUCHER: 100 launches
  added 100); native launches add none. They stay until oahd exits, and
  it doesn't exit while idle. The limit isn't oahd's: XNU keeps one table
  of voucher attribute values for the whole system, capped at 524,288
  entries (`IVAC_ENTRIES_MAX`, osfmk/ipc/ipc_voucher.h), and panics when a
  table would grow past it; the panic names whichever process asked for
  the next entry. `top -l1 -stats pid,command,ports` shows the count
  without sudo (almost all of oahd's ports are these). An x86_64 build
  runs its toolchain's clang and ccache translated, so back-to-back host
  builds push it towards the limit. meeka panicked this way 12 minutes
  into CI's host build of macfixes 11.9 (2026-12-05 07:41, after a night
  of host builds). A reboot clears it, and so does `sudo killall oahd` with nothing
  translated running: launchd starts a new oahd at the next translated
  launch, holding a few dozen ports, and Rosetta carries on (meeka,
  2026-12-05 21:50: 135,000 ports to 31). `launchctl kickstart -k
  system/com.apple.oahd` is refused under SIP ("Operation not permitted
  while System Integrity Protection is engaged"). `tools/oahd-reset`
  does the killall when oahd holds more than 30,000 ports (`--min`), and
  only when no translated process is running; otherwise it lists them.
  `check_oahd` (lib.sh) stops each step that would run under Rosetta
  while oahd holds more than `WMB_OAHD_MAX_PORTS` ports (default
  160,000), and a full x86_64 compile from starting unless it holds fewer
  than `WMB_OAHD_COMPILE_MAX_PORTS` (default 30,000). The count isn't always kept: 1.5 hours after a
  reboot, with no translated work running, it fell from 12,220 to 9,900
  in 7 minutes (meeka, 2026-12-05 20:50). A host build's compile adds
  them fast, though: from about 9,900 at 20:50 to 159,000 at 21:36, over
  CI's host build of macfixes 11.9 (22 minutes) and the first 15 minutes
  of 11.8's, about 2,500 a minute while compiling, and after it stopped
  they went slowly (159,000 to 135,600 in 11 minutes). At that rate oahd, 86 minutes old at
  the panic, held at most about 215,000 (unless that build launched
  processes faster), well short of 524,288: the
  table is the whole system's, so other processes' vouchers count too,
  and oahd's count understates how full it is: 215,000 is a ceiling for
  where the panic came, not a floor. The one level known to be survivable
  is 159,000 (meeka, 2026-12-05). A compile from a fresh oahd, with nothing
  cached, took it from 28 to 102,779 (macfixes 11.8), so a single limit
  of 100,000 stopped such builds after their compile. Hence the two
  limits: room for the compile before it starts, and up to 160,000 for
  the steps after it, which add little. Kill oahd before each x86_64
  host build.
- Rosetta's behaviour can often be measured without Wine: a native
  x86_64 program (`clang -arch x86_64`) that forks a child, gets its task
  port (set a receive port as the bootstrap special port before `fork`;
  the child sends `mach_task_self()` to it), and acts on it as wineserver
  does. Seconds per case, against minutes in Wine. Found this way (macOS
  26.7.2): after a `mach_vm_write` into a page the child has run, Rosetta
  keeps the old translation until the child itself changes the page's
  protection; an `mprotect` to the protection it already has does nothing.
  To turn off a Rosetta workaround keyed on `is_apple_silicon()` in a
  build, interpose `sysctlbyname("sysctl.proc_translated")` to fail in
  Wine processes but not in wineserver (`DYLD_INSERT_LIBRARIES`).
- If the smoke test's audio step times out and `afplay` fails too
  ("AudioQueueStart failed (-66681)" after about 15 s), look for an
  unanswered microphone prompt ("wine" would like to access the
  Microphone) on the logged-in user's screen. A Wine run that opens the
  default input (on meeka, Steam's streaming microphone) raises it, and
  while it's pending, output won't start for any process. Restarting
  coreaudiod doesn't clear it; answering the prompt (Don't Allow) does
  (meeka, 2026-11-26).
  A pending prompt doesn't always stop `afplay`, but it always stops the
  Wine process that raised it: the smoke test's audio probe then prints
  nothing at all (only dyld lines) until its 120 s timeout. Wine's audio
  setup raises the prompt in every new prefix. In an ad hoc signed build
  (quick, VM), macOS keys the answer by the binary's path and its
  cdhash (the `csreq` of its row in the user's TCC.db): every build whose
  `bin/wine` differs asks again, even from the same folder. (A Developer
  ID build's answer is keyed by its identifier and team, which stay the
  same from build to build.) So `gui_job`
  (lib.sh) starts each GUI-session job under `build/gui-helper.c`, built
  once into `~/Library/Caches/wmb-gui-helper` and kept: it spawns the job,
  so it stays the job's responsible process, and macOS asks about
  "gui-helper" instead of Wine. One Don't Allow then covers every build,
  smoke and regression runs alike; sound still plays. Shown on meeka,
  2026-11-30: with the helper denied, a `bin/wine` re-signed to a new
  cdhash played sound in a fresh prefix without asking. Wine run any
  other way (an unpacked release from a terminal) can still ask. Look for a pending
  prompt without the screen: a window owned by `UserNotificationCenter` at
  layer 8 in `CGWindowListCopyWindowInfo` (a few lines of Swift). Clicking
  it from a script needs Accessibility permission (osascript gets "not
  allowed assistive access"). See `.local/AGENTS.md` for a way that needs
  none.
- Which output device a Wine program's sound goes to, and whether it
  follows a change of the Mac's default output (earbuds connected, an
  output picked in Control Centre), can be checked in a Screen Slots slot:
  `sound_outputs_switch` changes the Mac's default (the whole Mac's, so
  the person is asked once per claim; Steam Streaming Speakers is a silent
  output on meeka), `wait_for` with `{"sound": {"device": "<output>"}}`
  says whether the program's sound reached it, and `sound` with `detail:
  levels` whether it still plays there. `tools/audio-tone` plays a tone
  through IAudioClient on the default endpoint, another endpoint, or with
  pauses. `winecoreaudio-follow-default-device` was checked this way
  (2026-12-05): switches while playing, while stopped, to the HDMI
  display, and a program on another endpoint staying put.
- Release builds have the hardened runtime and no `get-task-allow`, which
  by Apple's rules keeps debuggers (`lldb`) from attaching. `vmmap` and
  `sample` still read them (shown on meeka, 2026-11-30, signed 11.22
  wineserver). To debug, use a quick or VM build (ad hoc, no hardened
  runtime), or re-sign a copy of the release ad hoc:
  `WMB_SIGN_IDENTITY= build/sign.sh <copy> <Wine version>`. For an arm64
  build set `WMB_LOADER_IDENTITY` too, or its ad hoc `wine.app` won't
  launch.
- `lldb` attaches to Rosetta-translated Wine processes and shows x86
  registers. `sample` shows only native frames.
- "Exception c0000005 in system thread at <addr>" is a crash in a macOS
  thread Wine didn't create (the main thread's run loop, say), which
  winedbg can't backtrace. Print its native stack from ntdll instead: in
  `send_debug_event` (dlls/ntdll/unix/thread.c), where that message is
  logged, walk the context's frame pointers and the words above its stack
  pointer and name each with `dladdr`. For a block being released, read
  callee-saved registers as block pointers (with `mach_vm_read_overwrite`)
  and name the block's invoke function: that names the code that made it.
  This is how `winemac-gl-context-dealloc-off-main-thread`'s crash was found.
  From `ntdll-system-thread-fault-exit` on, that message is followed by the
  thread's native stack as addresses (name the system ones with `atos -p`
  as above, before the next reboot) and the process ends; before it, the
  process stayed, half dead, and hung later.
- A GUI program started straight from an SSH session can't reach the
  window server (Wine logs "no driver could be loaded"). Start it as a
  one-off LaunchAgent in the user's GUI session instead: a plist with
  `RunAtLoad` loaded with `launchctl bootstrap gui/$(id -u) <plist>`.
  Without `RunAtLoad` the job loads and never runs.
  Such a job can't read a removable volume ("Operation not permitted"), so
  stage what it runs on the internal disk.
- To find out how macOS treats a kind of window (activation policy,
  collection behaviour, level), first reproduce it with a small native app
  (a few dozen lines of Swift, built with `swiftc`) that shows one window
  with the settings to compare, and list what's on screen front to back
  with `CGWindowListCopyWindowInfo`. This separates macOS's behaviour from
  Wine's in minutes, before patching winemac.drv. Fullscreen and "active
  app" tests need a GUI session where an app can be active (a locked
  console session doesn't do).
  Found this way (macOS 26.7): an accessory-policy app's windows show over
  another app's fullscreen Space even while it's inactive, which a
  regular app's don't. Only `NSWindowCollectionBehaviorFullScreenNone`
  keeps them out (`winemac-activation-policy`).
- For a crash someone else hits rarely, have them set AeDebug in the prefix
  (`HKLM\Software\Microsoft\Windows NT\CurrentVersion\AeDebug`:
  `Debugger` = `winedbg --minidump C:\users\Public\x.mdmp %ld %ld`,
  `Auto` = `1`). It writes a minidump without opening winedbg's console
  window. The module list, exception record, thread contexts and stack
  memory in it can be read with a short Python script (stream types 3, 4,
  5 and 6). A few code bytes around the faulting rip are often in the
  memory list, enough to recognise the loop. `ntdll-suspend-context-syscall-return` was found this way: the
  faulting loop was Chromium's stack copier, copying from a suspended
  thread's reported rsp.
- Host mode (`winemac-host-windows`, docs/app-embedded-protocol.md) can be tested without a
  real host and without the screen: `tools/wmh-testhost` checks in a Mach
  service, logs the driver's messages, saves each window's picture as a
  PNG, and asks the windows to close after a while. Run it as a one-off
  LaunchAgent that declares the service under `MachServices`, as the
  job's own process (a child of the job's script can't check the service
  in); it starts the Wine side itself. Set HostWindows=y in the prefix
  first. If the host doesn't answer, Wine falls back to the plain driver
  and its windows do appear. A finished job stays loaded and keeps its
  `MachServices` name, so a second job declaring the same service fails to
  check in ("check-in of … failed"): `launchctl bootout` the old one first. `WMH_TESTHOST_STATES=1` makes it ask the
  program's window to minimize, restore and maximize; `WMH_TESTHOST_DROP=
  <file>` drags that file onto it (Notepad opens it, and its title shows
  it). `WMH_TESTHOST_RESIZE=1` starts a live resize, asks about a 100x80
  frame dragged by the bottom right corner and logs the
  resize_size_reply: the frame the program's WM_SIZING chose. A query the
  driver answers on the program's thread can deadlock against the program's
  own threads: `winemac-resize-size-unlocked` was found with a test window
  (`tools/wmh-testhost/sizing-gl.c`)
  whose WM_SIZING takes a critical section that an OpenGL thread holds
  across two `SwapBuffers` (every present takes the driver's `win_data`
  lock). It hung 4 of 4 runs without the fix, and "blocked by" in an
  `err+all` log names the other thread. One `SwapBuffers` under the lock
  didn't hang. `WMH_TESTHOST_DISPLAYS="0,0,1512,945,0,0,1512,920"` answers
  displays_get with that display (frame, then optionally work area; `;`
  separates displays), and `WMH_TESTHOST_DISPLAYS2` switches to another
  answer 3 s after the first question and sends DISPLAYS_CHANGED; without
  them it answers unsupported. `tools/displays-popup` prints what Wine
  made of it (monitors, work areas, current mode, SM_CX/CYSCREEN) and
  opens a popup over the primary monitor, as a fullscreen game does; in
  plain mode or through a real host, compare that with where the window
  is on screen. The driver's receive thread isn't a Wine thread: anything it does
  that calls win32u has to go to the main thread or a window's event
  queue, or the thread hangs. `WMH_TESTHOST_IME=1` types "a" and Return
  and answers the driver's ime_key calls like an input method; Wine only
  asks when an input method is the current input source, so run it in a
  Screen Slots slot (another user) with one selected, not in a session
  someone types in. Select one with TISSelectInputSource: enable and select
  the input method itself (com.apple.inputmethod.Kotoeri.RomajiTyping)
  before its mode (…RomajiTyping.Japanese), or selecting the mode fails
  with -50. A real host's input context only works when the host was
  started by LaunchServices as an app bundle: exec'd from a shell (even
  inside a .app) the input method logs "error messaging the mach port for
  IMKCFRunLoopWakeUpReliable" and swallows every key. Wine's composition
  window is an ordinary popup (window_order/frame_ready like any other);
  without a CJK font in the prefix it's only a few points wide.
  Metal view layers (view_layer): `tools/wmh-testhost/vk-clear.exe` clears
  a Vulkan swap chain (MoltenVK) to one colour, and
  `tools/wmh-testhost/d3d11-clear.c` a D3D11 one (DXMT in an arm64 build,
  with `WINEDLLPATH_DXMT=<tree>/lib/dxmt`); the test host logs the
  context id, and `show-layer <context>` shows it in a window with a
  CALayerHost, in the same login session (a Screen Slots slot); check
  the picture with a screenshot.
  OpenGL resizes: `tools/wmh-testhost/resize-gl.c` clears at three sizes
  with no present in between, which aborted in Metal ("failed assertion",
  "bytesPerRow") while one texture was moved from surface to surface. It
  prints "done" either way, so look for the assertion in the log, and turn
  EmulateModeset off: with it on, the bug doesn't show.
- Before blaming Wine for an input method problem, type the same keys into
  a minimal native view that implements `NSTextInputClient` and logs every
  call (a few dozen lines of Swift, launched as an app bundle in a slot),
  and into TextEdit. In a Screen Slots slot on macOS 26.7, Kotoeri (Romaji)
  shows its prediction list while you type: Space highlights the list's
  first entry (the kana, not a conversion), the first Return only closes
  the list and leaves the text marked, and the second Return commits it.
  Native views, TextEdit and Wine's Mac driver all behave this way, so a
  trace that stops after one Return looks like a failed commit. To read
  what was committed when the prefix has no CJK font, select it in the
  program, copy, and `pbpaste` in the slot.
- To click inside a Wine program without macOS Accessibility permissions,
  run a small Windows program in the same prefix that calls `SendInput`.
- A variable set to an empty string is still set: `getenv()` returns `""`,
  not NULL. Unset it when a test program checks whether it exists.
- When a game works on 10.0 and breaks on 11.x, check whether a DLL the
  game ships (d3dx9_*, d3dcompiler_*, xinput and the like) is still
  loaded from its folder. 11.x builds about 120 DLLs without
  `--prefer-native` (`EXTRADLLFLAGS` in `dlls/<dll>/Makefile.in`;
  `IMAGE_DLLCHARACTERISTICS_PREFER_NATIVE`, 0x10, in the built DLL's
  DllCharacteristics), so Wine's builtin replaces the game's copy. Run
  once with `WINEDLLOVERRIDES=<dll>=n,b` to tell. White Wolf's save-load
  hang was Wine's d3dx9_30 `DrawText` word wrap, run in place of the
  game's own d3dx9_30.dll. A `+font` trace that measures thousands of
  strings where 10.0 measured hundreds was the sign.
- When a program another process debugs (Armadillo's child) looks stuck,
  `tools/thread-peek <pid> [count] [ms]` (build it 32- or 64-bit to match)
  prints each thread's registers, the protection of the page EIP is on and
  the code around it, without debugging it. Run it in the same prefix with
  the same wine. With `sample`, compare the stuck thread with a plain
  `jmp $`: that sits at one Rosetta JIT address in every sample. A thread
  at a new JIT address in every sample is having its code retranslated
  all the time. Found this way (2026-12-18, macfixes 11.23 build4):
  Big Fish trials that failed activation weren't on 2043's stale
  `jmp $`; their children were decrypting their code in place, layer by
  layer, on the page they ran from. Every write to the page a loop runs
  from costs Rosetta about 0.1 ms (xor loop, 1500 bytes: 87-132 µs a byte
  in a native x86_64 program, 77-120 under Wine, 79-86 under FEX on the
  arm64 build; about 0 with the data on another page; macOS 27.2.1, M1
  Max, load 50-99). Wine adds nothing, so whether such a program finishes
  in time depends on how busy the Mac is. The limit is Armadillo's own:
  the parent decrypts itself (~45 s at ~97%), then gives the child about
  35-40 s before both exit, 84-94 s after Play; the Game Manager then
  logs `HandleError <SKU> 802`.
- A program that freezes in CreateProcess on a busy Mac, with a spindump
  showing the calling thread "running" at `__fork+11` and threads of the
  same process at priority 4 runnable but not run for minutes, is Rosetta's
  fork waiting for every other thread to stop (Big Fish's Game Manager,
  2026-12-23). From `ntdll-rosetta-posix-spawn` on, Wine on macOS starts
  processes with `posix_spawn`, which doesn't wait; a `fork()` left
  anywhere else in Wine can still freeze this way. Reproducing it needs
  more than busy cores: a native x86_64 program with background-QoS threads
  that write and run code stalled in fork for minutes on meeka while the
  integration runs used it, and not at all later the same day with 40
  busy loops. Windows thread priorities don't make such threads (IDLE is
  Mach priority 0, which never runs; LOWEST is 17, which runs).
- The same wait can hold `dlclose` and a first `dlopen` (Steam and Big
  Fish's Game Manager, 2026-12-24): the thread spins in "Rosetta Runtime
  Routines" under dyld's `removeLoaders`, and others wait on
  `virtual_mutex` and `loader_section`. Rosetta stops every other thread
  before it unmaps or reprotects a macOS library's code, one at a time, and
  spins on one that is inside Rosetta's own work until it leaves. To find
  out whether an operation does this without provoking the freeze, time it
  in a native x86_64 program with 0, 100 and 300 idle threads: `dlclose`,
  `mprotect` of library code, `fork` and `dlopen` take longer with each
  thread; `munmap` of other code and `posix_spawn` hardly do.
  `ntdll-rosetta-keep-unixlibs` stops Wine unloading its Unix libraries. A
  library kept that way must reset any static data it frees when its DLL is
  freed: `wineps.so` didn't, and corrupted the heap on its second load. `nm
  -nm <lib>.so` lists a library's writable data (`__data`, `__bss`,
  `__common`) to check; the `guard-malloc` test helper shows where freed
  memory is touched.
- `tools/scan16 <game folder>` reads every Windows file's headers and lists
  the 16-bit ones (NE), DOS ones, and 32-bit ones that import 16-bit
  thunks (LoadLibrary16, QT_Thunk and the like, often by ordinal). No 16-bit
  code runs under Rosetta 2, so these say where a failure may come from. A
  DLL found this way is often loaded by another file at run time (a
  Director Xtra loading its helper DLL), which no import table shows.

## Tart build VMs

- Never SIGSTOP a VM's process: the guest crashes. `tart suspend` also ends
  a running build.
- `tart stop` cuts the power. Run `sync` in the guest first, or the disk
  loses recent writes.
- The shared folder (virtiofs) can keep serving a file's old contents after
  the host changes it. Copy files into a VM over `tart exec` (as `vm.sh`
  does), not through the share.
- Don't run `tart list` or `tart get`. For a VM or image whose disk is
  in Apple's ASIF format (the macOS 27 images, `macos-golden-gate-*`;
  the file starts `shdw`), Tart 2.41 runs `diskutil image info --plist`
  on it to report its size. On meeka (2026-12-11), one such call on the
  93 GB golden-gate-xcode image never returned. The disk image service
  (diskimagesiod) attached the image and never finished with its
  disks, and from then on every `hdiutil attach` on the Mac, from any
  account, waited 120 s and failed. A time limit on `tart list` doesn't
  help: it ends Tart and leaves the `diskutil` running. Killing the
  `diskutil` processes didn't clear it. `sudo kill -9` of the
  diskimagesiod that served the image did. To see whether a VM is
  running, use `pgrep -f "tart run <vm>( |$)"`, as vm.sh does. To see
  whether it exists, use `ls "$TART_HOME/vms"`.
  The same `diskutil image info` ran cleanly on that image on 2026-12-07,
  so it doesn't wedge every time, and the trigger isn't fully known. So
  treat any `diskutil image info|attach` as able to wedge the Mac. Attach
  images only with `hdiutil`, under a long time limit: a short one kills
  the caller part-way and leaves the attach orphaned. Always detach what
  you attached. Never kill a `diskimages-helper` whose image is still
  mounted: the drive then can't be removed, and every attach on the Mac
  waits 5 s. Before ejecting the disk Tart's images are on, check that
  `hdiutil info` lists nothing from it.
- The compiler cache (`WMB_VM_CCACHE=1`, on in CI) lives on a disk image
  attached to the VM, not on the share, for the same reason. A build with
  it must come out byte-identical to one without; when changing compiler
  flags or the cache setup, check that first on a few modules (see
  "Debugging techniques"), then with two full builds.
- A guest has a GUI session nobody watches, so a prompt there waits
  forever. To see it: `tart exec <vm> launchctl asuser 501 screencapture
  -x /tmp/s.png`, then copy the file out with `tart exec <vm> cat
  /tmp/s.png`. Found this way (macOS 27.2 guest, 2026-12-04): the guest's
  name ends in `.local`, and wineboot's lookup of the Mac's own name
  (dnsapi) from `wine.app` raised the Local Network prompt; every new
  Wine session waited on it for a minute or more. Listing the `.local`
  name in `/etc/hosts` didn't stop it. vm.sh renames the guest `wmb-vm`
  and lists that instead; `WMB_VM_KEEP_HOSTNAME=1` keeps the `.local`
  name, to test `dnsapi-local-hostname-no-mdns` (the smoke test's
  wineboot then shows whether Wine still waits).

## Conventions

- Site and README copy informs technical readers. Don't sell, instruct or
  be cute.
- Use the terms in [docs/glossary.md](docs/glossary.md) (build, build ID,
  release, flavour, patch set and so on) with the meanings given there, in
  code, docs, JSON and the site. Add new terms to it.
- Patch origins follow `patches/README.md`: our own rewrites of someone
  else's patch say "(ported here)". `Category` and `Kind` are required.
- Never commit build outputs, prefixes or anything from `.local/`.
