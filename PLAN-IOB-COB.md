# Plan: IOB/COB from the loop, not from a formula

**For the implementing agent.** This is the one document to work from. It
replaces `HANDOVER.md` (deleted). Read `AGENTS.md`, then this, then the SPEC
and `NIGHTSCOUT-DATA.md` sections it points at. Do the steps in order; every
step ends with both test suites green. Delete this file in the final commit.

Written 2026-08-25 against working tree on top of `9786e77` (branch `dev`).

---

## 0. Why, and what "done" means

The daily view has a fourth chart, *Insulin & carbs on board*, that today
draws `Insulin::OnBoard` / `Carbs::OnBoard` — a **local reconstruction** with
constants copied out of a design mock (`DIA = 240 min`, `(1 − t/DIA)^1.3`,
carbs linear over 180 min, boluses + SMBs only). Measured against the owner's
real Nightscout (`NIGHTSCOUT-DATA.md` §4):

- the loop's net IOB is **negative 27% of the time**; the reconstruction
  cannot be negative at all — so it is structurally wrong for a quarter of
  every day, not "27% different";
- it ignores the temp-basal component (17% of IOB magnitude);
- the loop's own numbers are sitting in `/api/v1/devicestatus.json`,
  100% coverage, and Diaberry simply does not fetch them.

**The swap:** sync `devicestatus`, store one narrow row per sample, draw the
lane from those rows, and **delete the local model entirely**. No hybrid, no
fallback formula. A day with no samples draws no lane (Decision D1). The lane
looks and behaves exactly as it does now on a day that has samples — same
title, legend, colours, scrub, tooltip, phone bar, carbs toggle — plus two
things the old one could not show: a value below zero, and a gap where the
loop was silent.

**Done means:**

1. `Insulin::OnBoard`, `Carbs::OnBoard`, their tests and directories are gone;
   `grep -rn "Insulin::OnBoard\|Carbs::OnBoard\|DIA_MIN\|ABSORPTION_MIN" app lib test` is empty.
2. `bin/rails test`, `bin/rails test:system`, `PERF=1 bin/rails test test/performance`,
   rubocop, brakeman, bundler-audit, importmap audit — all green.
3. SPEC, README, `NIGHTSCOUT-DATA.md`, `AGENTS.md` describe what is built,
   with no sentence left claiming the numbers are a reconstruction.
4. `git status` shows nothing stray; this file is deleted.

---

## 1. Decisions already taken (change them only with the owner)

| # | Decision | Default chosen | Alternative not chosen |
|---|---|---|---|
| **D1** | A day with no `on_board_samples` | **Lane, its legend and the IOB/COB slots in the phone bar are not rendered** — the same rule §4.7 uses for the "Time in automated" tile: never show an MDI user (or a pre-install day) an empty loop chart. | Draw the empty plot with a "No loop data for this day" note. |
| **D2** | Downsampling on write | **Store every document** (≈551/day for Trio), unique on `_id`. Idempotent upsert, no read-before-write, no "which sample wins the bucket" question on a re-sync. The lane resamples to its 5-min grid at render time from one day's rows. | 5-min bucketing at import (halves rows; makes the overlap re-sync non-deterministic). |
| **D3** | Naming the loop in the UI | **Nothing new on screen.** `device` is stored (cheap, one string) but not shown. | A small "as Trio saw it" caption in the chart head. |
| **D4** | The uncommitted tree | **Commit it first**, in three commits (see §2), so the swap is one reviewable diff against a 736/108-green baseline. | Swap first so the reconstruction never lands in history. |
| **D5** | `Treatment#carbs?`, `scope :carb_entries` | Delete whichever has no caller in `app/` after the swap (`carbs?` will have none; `carb_entries` is used only by a test — replace the test's call with `where(kind: "carbs")` and drop the scope). | Keep as API surface. |
| **D6** | `users.count_carbs` and the COB series | **Unchanged.** `counts_carbs?` still derives from `day_stats.carbs_g`; it still decides whether the COB series and its legend dot are drawn. For the owner's account it derives *off* (10 g in 5 days), so COB stays invisible there — by design, as before. | Derive from stored COB samples. |
| **D7** | Days older than what the server retains | Accepted. `devicestatus` is kept ~28 days on the probed instance. Diaberry syncs every 12 h and **keeps everything it has ever fetched**, so from install day onward the lane has full history; only the first backfill is limited to what the server still holds. Say so in SPEC §4.8 and README. | — |

Resolved from the old handover's open list: the carbs feature (A) stays as
built; the Nocturne changes (C) stay — small, tested, additive; the install
banner (B) is untouched by this work; the bulk-path four-day hazard
(`NIGHTSCOUT-DATA.md` §9) is **out of scope** here — do not widen the bulk path,
and `devicestatus` must never go through it (§5.3 below explains why).

---

## 2. Step 0 — baseline and commits

Current state (verified 2026-08-25): `bin/rails test` 736 runs / 0 failures,
`bin/rails test:system` 108 / 0, `PERF=1` within budget, all linters clean.

Confirm that yourself first (`mise exec -- bin/rails test` if `bin/rails`
picks up the system Ruby), then commit the working tree as three separable
commits. `git status --short` is the full list; the grouping:

1. **Install-on-phone prompt (SPEC §7.5)** — `Gemfile`/`Gemfile.lock` (`rqrcode`),
   `app/models/install/`, `app/views/shared/_install_*`, `app/views/profile/_install.html.erb`,
   `app/controllers/install_banner_controller.rb`, `app/helpers/install_helper.rb`,
   `app/controllers/application_controller.rb`, `app/views/layouts/application.html.erb`,
   `config/routes.rb`, the install parts of `app.css`, `test/models/install/`,
   `test/integration/install_prompt_test.rb`, `test/system/install_on_phone_test.rb`,
   `test/application_system_test_case.rb` (`enrol_a_second_device`, `add_a_passkey`),
   the one-line `enrol_a_second_device` additions in six system tests, the §7.5/§8.8c/§11.6
   SPEC text and the README paragraph about the card.
2. **Nocturne compatibility (SPEC §5.2b)** — `app/models/nightscout/client.rb`,
   `app/models/nightscout/mapper.rb`, `test/models/nightscout/nocturne_instance_test.rb`,
   `NIGHTSCOUT-DATA.md`, the `AGENTS.md` line about it, SPEC §5.2b.
3. **Carbohydrates and the on-board lane (SPEC §4.8, §8.3.4, §8.6)** — everything else:
   migration `20260825120000_add_count_carbs_to_users.rb`, `db/schema.rb`, `user.rb`,
   `treatment.rb`, `rail.rb`, `_rail.html.erb`, `profile/_carbs.html.erb`, `profile_controller.rb`,
   `days_controller.rb`, `diary_controller.rb`, `patterns_controller.rb`, `insulin/`, `carbs/`,
   `charts/on_board_lane.rb`, the four `days/` partials + `show.html.erb`,
   `chart_scrub_controller.js`, tokens (`--carb-orange`, run `bin/rails tokens:bundle` if
   `tokens.css` and `tokens/` drift), the rest of `app.css`, their tests, SPEC §4.8/§8.3/§8.6/§12,
   README paragraph.

If splitting the shared files (`app.css`, `SPEC.md`, `README.md`) three ways is
more trouble than it is worth, two commits (1 + 2 together, then 3) is fine.
What matters is that the swap below starts from a committed, green tree.

---

## 3. The design, in one page

### 3.1 New table `on_board_samples` (SPEC §3.6b — do not renumber §3.7+)

```
sampled_at   datetime, not null — UTC; devicestatus `created_at`
day          date,     not null — sampled_at in the user's tz (same rule as glucose_readings)
iob          float,    not null — net insulin on board, may be negative
basal_iob    float,    nullable — temp-basal deviation component
bolus_iob    float,    nullable — bolus + SMB component
cob          float,    nullable — grams on board
device       string,   nullable — devicestatus `device` ("Trio", "openaps://…", "loop://…")
source_uid   string,   not null, unique — devicestatus `_id` (→ `identifier` → "ds-<epoch ms>")
created_at / updated_at
index (day, sampled_at); unique index source_uid
```

**No `raw` column.** A devicestatus document is 3–5 KB (four `predBGs`
arrays of 40–47 floats, a free-text `reason`); at 551/day that is ~2 MB/day,
~700 MB/year. Diaberry has no use for a forecast. Store the six numbers.

Model `OnBoardSample` (`app/models/on_board_sample.rb`), modelled on
`GlucoseReading`: `scope :on`, `scope :between`, `scope :chronological`,
`IMPORT_COLUMNS`, `self.import(rows)` — `upsert_all(unique_by: :source_uid,
record_timestamps: true)` in slices of 500. Not encrypted — same standing as
`glucose_readings.value_mgdl` and `treatments.insulin`.

### 3.2 Where the numbers come from (SPEC §5.8, new)

`GET /api/v1/devicestatus.json?find[created_at][$gte]=<ISO Z>&find[created_at][$lt]=<ISO Z>&count=1000`

Verified live on Nocturne, from source on cgm-remote-monitor
(`NIGHTSCOUT-DATA.md` §2, §9): **both honour this filter** — the only
collection where that is true of both servers. Two details are load-bearing:

- The ISO form must end in **`Z`**; Nocturne ignores `+00:00`. `Client#iso`
  already produces `Z` via `Time#utc.iso8601`. Comment it, and add a client
  test asserting the query value ends in `Z`.
- Timestamps are **not unique** (bursts of 2 per loop cycle, seconds apart,
  sometimes identical). Dedupe on `_id`; never key anything on the timestamp.

Field mapping, in priority order (first non-nil wins), from the shapes in
`NIGHTSCOUT-DATA.md` §4:

| Column | Paths tried | Evidence |
|---|---|---|
| `sampled_at` | `created_at` → `mills` → `date` | verified |
| `iob` | `openaps.iob.iob` → `loop.iob.iob` | openaps verified (Trio); loop shape **unverified** — read from Loop's documented upload format, keep the code path, mark the test fixture as such |
| `basal_iob` | `openaps.iob.basaliob` | verified |
| `bolus_iob` | `openaps.iob.bolusiob` | verified |
| `cob` | `openaps.suggested.COB` → `openaps.enacted.COB` → `openaps.cob` → `loop.cob.cob` | openaps verified; loop unverified |
| `device` | `device` | verified |

Defensive: on some OpenAPS rigs `openaps.iob` is uploaded as an **array**
(index 0 = now). `iob = iob.first if iob.is_a?(Array)`. Unverified, cheap, test it.

A document with no readable IOB (pump-only status, uploader battery only) is
**skipped**, not stored as zero. `cob` may be nil when IOB is present.

Use `openaps.iob.iob`, not `suggested.IOB`/`enacted.IOB`: those disagree with
each other 43% of the time because they are decisions at two moments;
`iob.iob` is the state. This is already argued in `NIGHTSCOUT-DATA.md` §4.

### 3.3 How it is fetched — always paged, never bulk

`Importer#import_on_board(from:, to:)` uses the **paged, date-filtered** walk
only, whatever `Capabilities` says about entries/treatments. Reasons, to put in
the code comment:

1. One page of 1000 devicestatus documents is roughly 3–5 MB. A 28-day bulk
   pull (~15k documents) would be ~60 MB and trip `Client::MAX_BODY_BYTES`.
2. An unfiltered request to cgm-remote-monitor is silently capped at four
   days (`NIGHTSCOUT-DATA.md` §9). A `$gte` is what keeps that from happening.
3. The filter is honoured on both servers, so there is nothing to probe.

Still **slice the result to `[from, to)` in Ruby** (the `slice` helper exists)
so a server that did ignore the filter cannot import the same newest page into
every window — harmless because of the upsert, but wasteful and misleading.

**Paging cursor overlap.** `fetch_paged` sets `cursor = oldest` and asks
`$lt cursor`; documents sharing that boundary timestamp but cut off by `count`
would be lost. Add an `overlap:` keyword (default `0`) and pass `1.second` for
devicestatus: `cursor = oldest + overlap`. The `break if oldest >= cursor` guard
still terminates (next page's oldest ≤ this page's oldest < cursor). The
unique index absorbs the re-fetched boundary documents. Test it with a fixture
that puts three identical timestamps across a page boundary.

`count_seen` currently guesses the collection from `sgv`/`mbg` keys; give
`fetch_paged` an explicit counter (or a `kind:`) so devicestatus pages land in
a new `@samples_seen`, not in `@treatments_seen`.

**Failure is optional here.** Wrap the whole of `import_on_board` in
`rescue Error → log, return 0`, the way `import_basal_profiles` does. An
instance with the collection disabled answers 404 → `BadResponse`; an MDI
user's instance has nothing; neither may fail a sync that has already imported
readings. Do not cache the failure in `capabilities` — one cheap request every
12 hours is fine, and a transient error must not switch the feature off.

Wire it in:

- `Backfill#run` — after `import_treatments` in each window:
  `@importer.import_on_board(from: window_start, to: window_end)`. **Do not**
  add its count to `found`: the early-stop rule stays about readings and
  treatments. Windows past the server's retention return `[]` in one request.
- `Sync#run` — `@importer.import_on_board(from:, to:)` alongside the other two.
- Neither adds days to `@touched_days`: `day_stats` reads nothing from samples.

### 3.4 The lane (`Charts::OnBoardLane`, rewritten in place)

Same class name, same file, same public surface the view and JS use:
`title`, `carbs?`, `any?`, `insulin_path`, `carb_path`, `carb_fill_path`,
`samples`, constants `HEIGHT/TOP/BASELINE/STEP_MIN/...`. Remove `note` (no
view renders it). Add `etag` (see 3.5). Internals:

- **Input:** `OnBoardSample` rows for the day, plus the tail of the day before
  so the 00:00 grid point has a neighbour:
  `OnBoardSample.where(day: (day - 1)..day).where(sampled_at: (midnight - GAP_MIN.minutes)..(midnight + 1.day)).chronological.pluck(:sampled_at, :iob, :cob)`
  — index-served by `(day, sampled_at)`, ≤ ~1100 rows. Keyword `samples:` for tests.
- **Resample** to the existing 5-min grid (`0..1440 step 5`): for each grid
  minute the **nearest** sample within `GAP_MIN = 15` minutes (largest gap
  observed live), else `nil`. Two-pointer walk, O(n). Nearest rather than
  interpolated: the value shown is one the loop actually reported.
- **Series** may contain `nil` and negative numbers. `any?` = any non-nil IOB.
- **Zero line shared by both series.** `top = max(MIN_INSULIN_SCALE, ceil(max(peak, 0)))`,
  `bottom = min(0, floor(trough))`, `zero_y = BASELINE − (−bottom / (top − bottom)) × FULL_HEIGHT`,
  `y(v) = BASELINE − ((v − bottom) / (top − bottom)) × FULL_HEIGHT`. With no
  negatives `bottom = 0`, `zero_y = BASELINE`, and the geometry is exactly
  today's. COB keeps its own scale (`max(10, ceil(peak/10)×10)`) but is drawn
  upward from the **same zero line**, and `carb_fill_path` closes along it.
- **Gaps break the path**: split the series at `nil`s; each run of ≥2 points is
  its own `M … L …` subpath; a lone point draws nothing. No straight line across
  an hour the phone was off.
- **`samples`** for the scrub: `[minute, iob_or_nil, cob_or_nil]` on the grid,
  IOB rounded to 3, COB to 2 — same shape as now, with nulls allowed.

### 3.5 View, controller, JS — the smallest change that keeps the UI identical

- `days_controller.rb#show`: `@onboard = Charts::OnBoardLane.new(@date, carbs: Current.user.counts_carbs?)`
  (unchanged line). ETag: add `@onboard.etag` — `[rows.length, rows.last&.first]`
  (count + newest `sampled_at`) computed from the rows already loaded. A re-sync
  that changes nothing leaves the etag alone; a sync that lands samples for the
  day changes it, which nothing else in the key would otherwise notice.
- `_charts.html.erb`: render `days/onboard_chart` **only when `onboard.any?`**;
  pass `onboard: onboard.any?` to `days/scrub_bar` and render the IOB (and COB)
  `scrub-bar__stat` spans only then; `data-chart-scrub-onboard-value` gets `[]`
  when there is nothing (the JS already guards with `hasIobReadoutTarget`).
- `_onboard_chart.html.erb`: the fixed baseline `<line y1="92" y2="92">` becomes
  the zero line at `onboard.zero_y`. Everything else — rect, gridlines, legend,
  colours, stroke widths, `chart_tip` — stays byte-for-byte.
- `chart_scrub_controller.js#onBoardAt`: tolerate `null` — if either neighbour
  is null, use the nearer one when the pointer is within half a step of it,
  else return `null` (the tooltip hides, the bar shows "—"). `readout.second`
  falls back to "—" when `cob` is null. `toFixed(2)` already renders a negative
  ("-0.45 U"); optionally swap the ASCII hyphen for "−".
- CSS: nothing required. The `.chart--onboard` aspect-ratio rules keep working.

### 3.6 Everything that must know about a new table

- `Account::ERASED_IN_ORDER` — add `OnBoardSample` (before `Treatment` or after; it has no FKs).
- `lib/tasks/dev_seed.rake` — `dev:reset` and `dev:clear_data` delete lists.
- `Diaberry::TimezoneChange#run` — `rebucket(OnBoardSample, :sampled_at)`.
- `ExportController#json` — a streamed `on_board_samples` collection
  (`cursor: [:day, :sampled_at, :id]`), fields `sampled_at, day, iob, basal_iob,
  bolus_iob, cob, device`. SPEC §8.8.6 promises "full portability".
- `config/initializers/filter_parameter_logging.rb` — nothing: samples never arrive as params.
- SPEC §3.12 — add `OnBoardSample` to the "all global" list.

### 3.7 Development and test data (SPEC §10.5)

The seed must keep every screen developable without Nightscout, so
`Diaberry::SyntheticDay` grows `on_board` — `Sample = Struct.new(:minute, :iob,
:basal_iob, :bolus_iob, :cob)` every 5 minutes with a little jitter: decaying
bumps after each dose, a **negative** stretch during a zero-temp segment, one
20-minute silence per "rocky" day so the gap rendering is exercised. This is a
**fixture generator in `lib/`**, not app code — the SPEC text must make that
distinction so nobody reads it as the formula coming back. `dev:seed_synthetic`
writes the rows (`source_uid: "seed-s-<date>-<minute>"`); the system test that
seeds via `SyntheticDay` (`counting_carbs_test.rb`) and `daily_view_test.rb`
seed samples the same way; the perf test seeds samples for at least the day it
measures (`Current.today - 400`).

---

## 4. Steps, in order — each ends green

Run `bin/rails test` after every step; `test:system` at steps 4, 6.

### Step 1 — table and model
Migration `db/migrate/20260825130000_create_on_board_samples.rb` per §3.1;
`bin/rails db:migrate` (updates `db/schema.rb`); `OnBoardSample` model;
`Account`, `dev_seed.rake` lists, `TimezoneChange`, export JSON (§3.6).
Tests: `test/models/on_board_sample_test.rb` (import idempotent, negative IOB
round-trips, `on`/`between`); extend the account-deletion tests in
`test/integration/profile_test.rb` (~lines 300–320, `delete account_path`) and
`test/models/timezone_change_test.rb` with a sample row that must be gone /
re-bucketed; export JSON test asserts the new key streams.

### Step 2 — client and mapper
`Client#devicestatus(from:, to:, count: PAGE_SIZE)`; comment on `iso` about `Z`.
`Mapper.on_board_sample(document, timezone:)` and `Mapper.devicestatus_time`
per §3.2. Tests in `client_test.rb` (path, both bounds, `Z` suffix, nil bounds
leave the filter off) and `mapper_test.rb` — one test per row of the mapping
table, plus: array-form `openaps.iob`; `loop.*` shape (labelled unverified);
pump-only document skipped; negative net IOB preserved; `cob` nil when absent;
`_id` → `identifier` → synthetic uid.

A minimal fixture for the verified shape (trim the real document to this):

```json
{ "_id": "68ac1f2e9a1b3c4d5e6f7a8b", "device": "Trio",
  "created_at": "2026-08-25T13:57:31.211Z", "mills": 1787666251211,
  "openaps": {
    "iob": { "iob": -0.412, "basaliob": -0.688, "bolusiob": 0.276, "timestamp": "2026-08-25T13:57:30Z" },
    "suggested": { "IOB": -0.41, "COB": 0, "timestamp": "2026-08-25T13:57:30Z" },
    "enacted":   { "IOB": -0.41, "COB": 0 },
    "cob": 0 },
  "pump": { "reservoir": 112.5, "battery": { "percent": 80 } },
  "uploader": { "battery": 67 } }
```

### Step 3 — importer, backfill, sync
`Importer#import_on_board` per §3.3 (`fetch_paged(overlap:)`, slice, rescue,
`@samples_seen`, `@samples_imported`); calls from `Backfill` and `Sync`.
Tests:
- `sync_test.rb`: imports samples for the window; twice → identical counts;
  a 404 on devicestatus still ends with `status: "ok"` and the readings imported;
  the request carries `find[created_at][$gte]` ending in `Z`.
- `backfill_test.rb`: one devicestatus request per window; empty devicestatus
  windows do not affect the early stop.
- New `importer` test: boundary-timestamp fixture across a page boundary —
  every `_id` ends up stored exactly once.
- `nocturne_instance_test.rb`: add a devicestatus fixture in the §4 shape,
  filter-honouring (unlike its entries/treatments stubs), with ~27% negative
  IOB and duplicate timestamps; assert samples imported, negatives present,
  no duplicates. Keep the "nothing branches on which server" test passing.
- `awkward_instance_test.rb`, `capabilities_test.rb`: stub devicestatus to
  `[]` or 404 so the new request does not hit WebMock's net-connect guard.

### Step 4 — the lane, the view, the JS; delete the model
Rewrite `Charts::OnBoardLane` per §3.4; edit the three partials and the
controller per §3.5; JS null-guards. **Delete** `app/models/insulin/`,
`app/models/carbs/`, `test/models/insulin/`, `test/models/carbs/` (whole
directories). Apply D5 to `Treatment`. Rewrite
`test/models/charts/on_board_lane_test.rb` around samples: resampling to the
grid, nearest-within-15-min, `nil` beyond, negatives below a moved zero line,
geometry identical to before when nothing is negative, paths split at gaps,
COB fill closes on the shared zero line, `any?` false → nothing drawn, the
day-before tail feeds minute 0, `etag` changes when a sample lands.
`carbs_test.rb` and `daily_view_test.rb`: seed samples where a lane is
expected; add "with no samples the lane is not drawn" (3 `.chart`, 24
gridlines, no IOB in the bar). `SyntheticDay#on_board` + seed task + the two
system tests (§3.7); `test/models/dev_seed_test.rb` asserts the seed writes
samples too. `counting_carbs_test.rb` keeps every assertion; add a
hover over a negative stretch reading "-x.xx U".

### Step 5 — documents
- **SPEC.md** — §3.6b new table; §3.12 list; §4.8 rewrite the IOB/COB half (source
  is the loop's `devicestatus`; the six fields; negative IOB; gaps; D1; D7; the
  carbs preference still governs COB; delete the two formula blocks and every
  "reconstruction" sentence); §5.1 endpoint row; §5.4 and §5.5 add the call;
  **§5.8 new** "Field mapping — devicestatus" (the table in §3.2, the skip rule,
  no raw, `_id` dedupe, paging overlap, always-paged rule and why); §8.3.4 (zero
  line, negatives, gaps, hidden when no samples, scrub "—" in gaps); §8.8.6
  export key; §10.5 seeds; §11.2 add "one day of `on_board_samples`" to the
  raw-read allow-list; §12 replace "the IOB/COB curves against hand-computed
  values" with the new unit/integration items. Never renumber.
- **README.md** — replace the paragraph at ~line 25 ("The on-board numbers are
  Diaberry's own arithmetic…") with the truth: the loop's own IOB/COB as it
  uploaded them, kept from install day on, first backfill limited by the
  server's retention; no lane at all without a loop. Also line 4 ("pulls
  readings and treatments") → "readings, treatments and your loop's status",
  and the sync paragraph near line 200 ("The first import walks back 90
  days…") gets one sentence: loop status reaches back only as far as your
  Nightscout keeps it (about a month), and is kept for good from then on.
- **NIGHTSCOUT-DATA.md** — evidence stays. Update the *interpretation*: §4 "Why
  this beats the local reconstruction" → past tense or fold into §7; §5's note
  about `Insulin::OnBoard`; §7 "The IOB/COB hybrid" → "What was built" pointing
  at SPEC §5.8, and drop the storage sketch now that the table exists.
- **AGENTS.md** — one working rule: *"IOB and COB are the loop's own numbers from
  `devicestatus` (SPEC §5.8); never compute them locally."*
- No token change → no `tokens:bundle`.

### Step 6 — verification and commit
`bin/rails test` · `bin/rails test:system` · `PERF=1 bin/rails test test/performance`
· `bin/rubocop` · `bin/brakeman -q` · `bundle exec bundler-audit check --update`
· `bin/importmap audit`. Then the greps from §0. Then `git status` — the only
deletions should be the two model dirs, two test dirs and this file. Commit
(one commit, or Steps 1–3 / 4 / 5 as three) with messages in the repo's style.

---

## 5. Things to be suspicious of while doing it

- **Do not touch `Capabilities`, `Client#entries`, `Client#treatments`, or the
  bulk path.** Nothing here needs them and `NIGHTSCOUT-DATA.md` §7/§9 explains
  what breaks if the filters go.
- **`iso` must stay `utc.iso8601`.** A well-meaning `iso8601(3)` or a `+00:00`
  form silently turns every devicestatus request into "newest 1000" on Nocturne.
- **Loop (iOS) and AAPS shapes are read from documentation, not a live probe.**
  Label those fixtures `# unverified — NIGHTSCOUT-DATA.md §10` so the next
  person knows the grade of evidence.
- **The lane is now hidden on many test days by default.** Every existing test
  that asserts four charts must seed samples; every test that asserts the
  glucose/bolus/basal charts alone must still pass with three. Check the
  `reading_a_day_test.rb` system test and the report views (they do not render
  the lane — confirm with a grep).
- **Perf.** One day is ≤ ~1100 rows through one indexed query; the render
  budget test must not gain a per-page query count. The `etag` reads nothing
  extra — it reuses the loaded rows.
- **`upsert_all` bumps `updated_at` on the overlap re-sync**; that is why the
  etag uses `count + newest sampled_at`, not `maximum(:updated_at)`.
- **Rubocop omakase**: double quotes, `it` block parameter as the codebase does,
  no `services/`. Ruby via `mise exec --` if `bin/rails` finds the system Ruby.
