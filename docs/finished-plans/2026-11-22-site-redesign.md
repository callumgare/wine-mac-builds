# Site redesign: from the mockup to the real site

Status: draft, 2026-11-22; revised 2026-11-25 after an independent review.
Nothing here is deployed. The new site goes live before the first public
builds (see stage 3).

This plan depends on `2026-11-22-patch-sets.md`, which changes how patches
are organised and described, and what BUILD-INFO records. The site reads
patch sets, names, origins and the new BUILD-INFO fields, so the site's
patch views follow that plan's stage 2 and its BUILD-INFO contract. The
build page's tests and `wine --version` facts follow its stage 4; until
then those sections appear only when a build has the data. The page frame
and other pages can start earlier.

## Where things stand

- **Mockup.** The design is settled in the mockup: the "Calm" layout,
  Riso colours on Citrus's background, five pages plus build pages. The
  latest version is `.local/site-redesign/mockup-v36.html` (artifact
  version 36). It is the reference for layout, look and interactions. Its
  data is sample data, and some of its structure and copy predates later
  decisions (see "Where the mockup is out of date").
- **Live site.** It runs the old plain generator, `tools/site.py`
  (stdlib Python 3.11). It deploys on every push to `main` that touches
  `tools/site.py`, `metadata/**` or `.github/workflows/site.yml`, and
  after every release event (published, edited, deleted).
- **Releases.** Every release is still a draft, so the live site lists no
  builds. At launch the pre-launch releases are deleted and numbering
  restarts at build1. So BUILD-INFO and the patch layout can change now
  without the site handling older builds.
- **Terms.** They are in `docs/glossary.md`; the site's copy uses them.

## Where the mockup is out of date

The implementation follows the plan where the two differ:

- **Flavours diagram data.** v36's `SETS` groups patches by area
  (`winehq-source`, `build`, `bundle` …). The diagram's rows become the
  patch plan's layers: a fixed source row (WineHQ or CrossOver source, and
  the `wine-staging` set drawn with the source, since it is applied
  first), then one row per layer (0xxx build and packaging, 1xxx, 2xxx,
  3xxx). The `bundle` box goes: it isn't a patch set, and the Packaging
  page covers it.
- **Patch rows.** The mockup's single `origin`, `from`, `source` and `port`
  fields become the `origins` list from BUILD-INFO.
- **URLs in the copy.** The Builds page's "Exact and latest URLs" table and
  the build page's latest-build URL show the old flat URLs
  (`/wine-11.21-build1/`, `/wine-11.21/macos-x86_64.tar.xz`). They change
  to the nested scheme below.
- **Patch file links.** The mockup links `blob/main/<path>`. Links always
  use the commit that built the patch (see "Patch data").
- **macfixes copy.** Its description predates 0059–0076 and is rewritten
  against the current patch sets.

## Stage 1: the site's data

This is the data layer of stage 2 and happens on the same branch, since
it changes `tools/site.py`, which deploys from `main`.

- **`/v1/index.json` becomes `/v1/builds.json` (decided).** This leaves
  room for `/v1/patches.json` beside it; that file is only reserved here,
  not produced. builds.json keeps `schema_version: 1`. After launch it
  only gains fields; before launch its shape can still change freely.
  `/v1/<buildless name>.json` stays at `/v1/`, unchanged in form.
- **Drafts: previews only (user, 2026-11-25).** The live site lists
  published builds only, and shows an empty state when there are none.
  Drafts appear in local previews (`--include-drafts`). The live site
  couldn't list them usefully: only a `contents: write` token sees them,
  their files have no public download URL, and GitHub starts no workflow
  when one is created.
- **Fetching.** Published releases' BUILD-INFO and SHA256SUMS are fetched
  by `browser_download_url`, which isn't counted against the API's rate
  limit; only the release list uses the API. Published assets never
  change, so the workflow caches them across runs (`actions/cache`, keyed
  by asset id).
- **Per-build data comes from the build.** Patch lists, sets (with their
  summaries), origins, counts and versions come from each build's
  BUILD-INFO, as the patch plan's "What BUILD-INFO records" defines, not
  from the checkout, so the site never shows something no
  published build has. Patch file links use
  `blob/<recipe commit>/<path>`; on the cross-build Patches page, the
  commit of the newest published build that applied that copy. Identical
  copies are found by `diff_sha256`. Test results come from wherever the
  build's `<build ID>.tests.json` release file (patch plan, stage 4).
- **Patch data.** Patches are grouped across builds by name, and across
  bases by name too. The Patches page shows sets, origins (filterable by
  project, searchable by CW hack and staging patchset), and which versions
  share an identical copy.
- **Where each part of the mockup comes from:**
  - Home stats, build lists and build pages come from builds.json and
    BUILD-INFO.
  - Known issues and changes come from `metadata/<name>.toml`.
  - The Flavours page's sets and counts come from the latest published
    build of each flavour.
  - Planned flavours (no builds yet) come from `content.toml`.
  - A build's CI run link comes from the release notes ("by run <url>"),
    which `build.yml` writes; BUILD-INFO leaves the run out so a rebuild
    matches byte for byte.

## Stage 2: the site

### Where the work happens

In a separate git worktree, on the `site-redesign` branch (decided).
Pushing the branch is fine. Merging it into `main` deploys it, so that
waits for stage 3.

### Shape

- **Static pages.** Static HTML, one file per page. Every page is complete
  without JavaScript. One small script adds the filters, hover links, copy
  buttons, the Flavours version switcher and set popovers. Nothing loads
  from other sites, and fonts are self-hosted.
- **Pages:**
  - `/` home
  - `/flavours/`
  - `/builds/`
  - `/packaging/`
  - `/patches/`
  - `/builds/<buildless name>/`, for example `/builds/wine-macfixes-11.21/`
  - `/builds/<buildless name>/build<N>/`, for example
    `/builds/wine-macfixes-11.21/build3/`. An experimental build has its
    own page, at `/builds/<buildless name>/build<N>-experimental/`.
  - `/404.html`
- **One page per build name, all platforms on it.** Releases are per build
  ID (build name plus platform). A build page lists every platform's files;
  the generator must merge them, not let one platform's page overwrite
  another's (today's `site.py` does).
- **URLs nest (decided, 2026-11-22).** A build's page sits under its
  buildless page, which sits under Builds. Cutting a URL back gives its
  parent page, and the Builds nav item shows as current on all of them.
  These URLs are fixed once the first public builds are out.
- **JSON terms (user, 2026-11-25).** builds.json uses the glossary's
  words: channel `stable`, `development` or `release-candidate` (not
  `devel` and `rc`). The site says "latest build", not the mockup's
  "current".
- **Pasted build names: stub pages (user, 2026-11-25).**
  `/builds/<build name>/` (for example
  `/builds/wine-macfixes-11.21-build3/`) is a generated stub page with a
  canonical link, a meta refresh and a visible link to the build's page.
  It costs none of Cloudflare's 2,000 redirect lines, which the download
  redirects need.
- **Buildless downloads.** They move under the buildless page:
  `/builds/<buildless name>/<platform><suffix>`, for example
  `/builds/wine-macfixes-11.21/macos-x86_64.tar.xz`. A build's own files
  link straight to its GitHub release. These redirects must stay for
  good. Each buildless name adds 4 lines per platform, which reaches
  Cloudflare's limit within a few years at today's pace. Before
  `site.py`'s guard (1,900 lines) is near, they move into Worker code
  (`run_worker_first` on `/builds/*/macos-*`, reading a generated map).
- **Latest-build page (decided).** `/builds/<buildless name>/` is the
  latest build's page, with a line saying it follows the latest build, and
  the version's other builds listed. Its canonical link is the build's own
  page. The latest build is the highest-numbered non-experimental,
  non-withdrawn build; a platform missing from it is shown from its own
  latest build, with a note.
- **Check-a-file box: dropped (decided).** Each file's sha256 sits beside
  the `shasum -a 256 <file>` command, with a copy button.
- **Planned flavours (decided).** Staging and cx are shown, marked
  Planned.
- **404.** `wrangler.jsonc` gains `"not_found_handling": "404-page"`;
  without it Cloudflare returns an empty 404 and never serves `404.html`.
- **`_headers`.** A `Content-Security-Policy` with `default-src 'self'`,
  so the browser enforces "nothing loads from other sites". Cache headers
  depend on the hashing decision (see "Code layout").

### Code layout

- **`tools/site.py`** stays the entry point and keeps its command line.
- **`tools/sitegen/`** holds the page code: one module per page, plus
  shared pieces (page frame, build row, patch list), written as plain
  Python functions that escape every value.
- **Inline markup in copy.** `content.toml` and `metadata/*.toml` text
  needs code, links and emphasis. They use a tiny syntax rendered after
  escaping: backticks for code, `[text](url)` for links, `**bold**`.
  Nothing else. It is documented in `metadata/README.md`.
- **`tools/sitegen/static/`** holds:
  - `site.css` and `site.js`, from the mockup without its mockup-only
    parts
  - `fonts/`: Bricolage Grotesque (keeping its `opsz` axis), Instrument
    Sans and JetBrains Mono, as Latin woff2 subsets with their OFL
    licences. They are made once (or taken prebuilt from Fontsource) and
    committed, with each file's source URL and sha256 in `fonts/README`.
    The generator only copies them, so it stays stdlib-only.
  - CSS and JS names carry a content hash, and `_headers` makes
    `/static/*` cacheable for a year (`immutable`) (user, 2026-11-25).
- **Copy (user, 2026-11-25).** A flavour's one-line description stays
  `FLAVOUR_DESCRIPTION` in `flavours/<f>.sh`; BUILD-INFO records it, and
  the site takes it from the latest build, as it does set summaries. Both
  flavours' lines are out of date and are rewritten.
  `tools/sitegen/content.toml` then holds only longer site copy:

  ```toml
  [flavours.macfixes]      # one table per flavour, planned ones too
  status = "available"     # or "planned"
  uses = ["…", "…"]        # who it's for
  body = """…"""           # longer description (inline markup)

  [packaging]
  body = """…"""

  [[comparison]]           # one per row of the comparison table
  label = "…"
  wine = "…"
  macfixes = "…"
  ```

### Page order

1. The page frame: header, navigation, footer, colours, dark mode, 404,
   favicon.
2. The build page.
3. Builds.
4. Home.
5. Patches: from published builds only, grouped by patch name. A
   patch's versions are shown as ranges in text ("macfixes 10.0,
   11.21–11.24"), the patch plan's range notation, not the mockup's grid
   (user, 2026-11-25).
6. Flavours: patch sets spanning the flavours that share them, with a
   version switcher. A set's details (description and patch list) don't
   open in a box under the diagram, as in the mockup (user, 2026-11-22):
   - Each box is a button that opens a non-modal popover (Popover API,
     `aria-expanded`), not a `role=tooltip`: it holds a scrolling,
     focusable list. On devices with a fine pointer that can hover
     (`(hover: hover) and (pointer: fine)`), it also opens on hover and
     stays open while the pointer moves into it. Escape closes it.
   - Elsewhere, a tap opens a sheet that slides up from the bottom. It
     closes with a close button, a tap outside, or Escape, and focus
     returns to the box.
   - The popover's patch list scrolls within a set height.
   - Without JavaScript, every set's description and patch list for the
     newest version are sections below the diagram, and each box links to
     its section.
7. Packaging.
8. The latest-build page.

The build page and Patches page group patches by set, in layer order,
with `Category` as a filter, and the facts line gives per-set counts
(user, 2026-11-25; the mockup grouped by `Category`).
Origin chips come from the `origins` list: one per project, with a patch
counted under every project it lists.

Check each page at phone width, in dark mode (WCAG AA contrast in both
themes), without JavaScript, by keyboard, and with reduced motion.

### Checks

- **`tests/site/releases.json`:** made-up releases covering wine and
  macfixes, stable and devel, superseded, withdrawn and experimental
  builds, and two platforms of one build. Built from the patch plan's
  BUILD-INFO contract, then checked against one real draft build.
- **`tests/site/check.py`:** generates the site and checks it:
  - the HTML is well formed: balanced tags, unique ids, one `h1` per page,
    and every `href="#…"`, `for` and `aria-controls` target exists
  - links and assets resolve
  - every loaded resource (`src`, stylesheets, preloads, icons, CSS
    `url()`, fetches in `site.js`) is on the site itself; links to other
    sites are fine
  - builds.json's key paths and types match `tests/site/builds.keys.json`,
    except for additions. The file is updated when fields are added, and
    frozen at launch.
  - every file named in a build's SHA256SUMS is listed on its build's page
  - every build has its pasted-name page and buildless download
    redirects, and `_redirects` stays under Cloudflare's limits
- **Where.** A `site` job in `.github/workflows/checks.yml`, run on changes
  to `tools/site.py`, `tools/sitegen/**`, `tests/site/**`, `metadata/**`,
  `build/manifest.py` and `build/patch_header.py`.
- Add `tools/sitegen/**` and `wrangler.jsonc` to `site.yml`'s paths.

### Previewing

Generate locally from the drafts:

```sh
GH_TOKEN="$(gh auth token --user callumgare)" python3 tools/site.py --out site --include-drafts
```

(`site/` is the folder `wrangler.jsonc` serves; add `/site/` to
`.gitignore`.) Then serve it with `npx wrangler dev`, which applies `_redirects`,
`_headers`, the trailing-slash handling and the 404 page, as Cloudflare
will (`python3 -m http.server` does none of these). Check the pasted-name
and download URLs with and without a trailing slash there. For review,
publish the generated pages as a private artifact.

## Stage 3: launch

1. The patch plan's stages 2–4 are done, including the deep review.
2. The pre-launch reset: delete the draft releases, and restart numbering
   at build1.
3. Merge `site-redesign` into `main`, which deploys the new site with no
   builds listed.
4. The first public builds. Each one's `release: published` event
   regenerates the new site.

Publishing before the merge would deploy the old generator's pages and
URLs for the new builds, then remove them at the merge.

## Not in this plan (could follow)

- An Atom feed of new builds.
- A light/dark toggle (the site follows the system setting).
- Search across build pages.
- `/v1/patches.json`.

## Progress 2026-11-26

- `site-redesign` now has `header-format` merged in (bf6fb62): the
  2026-11-26 header format, fuzz-0 patching and the round-2 fixes.
  checks.yml keeps both the `site` and `patch-apply` jobs.
- 7f2b65d: patch details on the build and Patches pages show the new header
  fields (Risk, Known issues, Seen on, Fine on, Enable as "Switched on by",
  Feature, Messages, Needed until, References, Docs) from one shared
  function; a "risk" badge flags patches with a Risk (patches/README.md
  says the build page does); the build page lists BUILD-INFO's `features`
  with features.md's status for its version; Origins gain winehq-bugzilla,
  proton, Attachment, CW-Bug-Id and Covers. builds.json gains
  `features` and `patches[].feature`; an Origin's `commit` is now a list.
- Checked against the real drafts (37 builds, all pre-patch-set):
  87 pages, check.py passes.
- Stage 2's pages (1–8) and checks are all on the branch. Left before
  stage 3: a review of the generated pages (publish a preview), decision
  13 from the patch plan ("built in / tested in" from build records), and
  the patch plan's own finish.

## From the patch plan (finished 2026-11-26)

- Decision 13's site half is on site-redesign (ce73e1b): patches page
  "Built in" and "Tests" rows, from BUILD-INFO and .tests.json "guards"
  (main b7bb28b, schema 2).
- Left for after the first public builds (user, 2026-11-26): trim the
  build lines from patch headers' `Status`, now that the site shows them
  from build records. Keep confirmations and measurements.

## Progress 2026-12-01

- Out of order: macfixes 11.22 build1 was published (2026-11-30, notarized
  builds plan) before this merge, so the old generator deployed it at the
  old flat URLs for about 13 hours. The user chose not to keep those URLs
  (no legacy redirects).
- main merged into site-redesign (46d2a62); 6421861: signed and notarized
  builds (build page "Code signature" fact linking .notary.json, builds.json
  `signature` and the `notarization` file kind, Packaging copy).
- check.py passes on the fixtures and on the real releases (drafts included:
  4 builds; published only: 1). wrangler dev: pages, stubs, buildless
  download redirect, 404s as expected; old flat URLs 404.
- Next: the user reviews the preview, then merge into main (deploys).
- 2026-12-01: merged into main (3b650e7, user OK'd after reviewing the
  published-only preview). Site run 46441423175 deployed it. Live checks:
  pages, /v1/builds.json and the buildless download redirect work; the old
  flat URLs and /v1/index.json are 404, as the user chose.

## Finished 2026-12-01

The site is live. Left over, as follow-ups rather than part of this plan:
trim the build lines from patch headers' `Status` (above), and the items
under "Not in this plan".
