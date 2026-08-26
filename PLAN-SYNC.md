# Plan: a sync that asks for what it needs, and asks four times a day

**For the implementing agent.** This is the one document to work from. Read
`AGENTS.md`, then this, then the SPEC and `NIGHTSCOUT-DATA.md` sections it
points at. Do the parts in order; every part ends with both test suites green.
Delete this file in the final commit.

Written 2026-08-26 against `7868687` (branch `dev`, clean tree).

---

## 0. Why, and what "done" means

Two changes, one theme: the incremental sync should cost what an incremental
sync costs, so that running it more often is free.

**Part A — the bulk path fetches the whole collection on every sync.**
`Nightscout::Importer` has two ways to get a date range out of Nightscout
(SPEC §5.3, `NIGHTSCOUT-DATA.md` §2, §7):

- *filtered* — the server honours `find[date]` / `find[created_at]`; ask for
  the window, page backwards through it. This is `cgm-remote-monitor`, i.e.
  most instances.
- *bulk* — the server ignores date filters and returns the newest `count`
  documents whatever you ask (Nocturne). The only way to reach history is one
  large page sliced in Ruby.

The bulk path was built for the 90-day backfill and sized for it:
`BULK_ENTRIES = 30_000`, `BULK_TREATMENTS = 20_000`. The twice-daily sync
reuses those numbers unchanged, so against the owner's instance every sync
downloads the whole ~28-day collection (~7,400 entries + ~5,500 treatments,
a few MB) to keep the last ~19 hours. Nothing is wrong in the result — the
slice is correct and the upserts are idempotent — it is just ~50× more than
the window needs. Doubling the cadence would double it.

**Part B — sync every 6 hours instead of 12.** The owner's reason is
practical: a morning appointment should see last night's data. Cost after
Part A is negligible on both server types (see §4).

**Done means:**

1. Against an instance that ignores date filters, a routine sync makes **one
   request per collection at a small `count`** and never asks for
   `BULK_*` unless the window genuinely reaches further back than that page
   did. A backfill still reaches the whole history (the existing
   `nocturne_instance_test` keeps passing, unchanged in what it asserts).
2. A filtering instance (`cgm-remote-monitor`) sees **no change in the
   requests it receives** — the bulk path is never entered there.
3. `config/recurring.yml` runs `SyncNightscoutJob` every 6 hours; the
   concurrency semaphore on both Nightscout jobs no longer lasts as long as
   the interval between runs.
4. Every sentence that says "12 hours" / "twelve" about the sync — code
   comments, SPEC, README, the Profile screen and its test — says the new
   thing (list in §3.3). `NIGHTSCOUT-DATA.md` §7 describes the bulk path as it
   now is.
5. `bin/rails test`, `bin/rails test:system`, rubocop, brakeman,
   bundler-audit, importmap audit — all green. `git status` shows nothing
   stray; this file is deleted.

---

## 1. Decisions already taken (change them only with the owner)

| # | Decision | Chosen | Not chosen |
|---|---|---|---|
| **D1** | How the bulk path decides its page size | **Driven by the window's `from`, not by who is calling.** Fetch a small page first; if its oldest document is still newer than `from` *and* the page was full, fetch the large page. Backfill and Sync call the same `import_entries(from:, to:)` and need no flag, no new argument. | A `mode:`/`sync:` argument on `Importer`, or separate constants chosen by the caller. Rejected: two callers already share one importer on purpose (`nocturne_instance_test` header), and a manual "Refresh now" after a week offline must reach back a week without anyone telling it to. |
| **D2** | Small page sizes | `SYNC_ENTRIES = 1_500` (a 1-minute CGM's 19-hour window fits; ~5 days at 5-minute spacing), `SYNC_TREATMENTS = 500` (~4 days at the observed ~114/day). Both are far above any 6- or 12-hour window plus the 6-hour overlap, so the second fetch is the exception, not the rule. | Tighter numbers. A few hundred KB is already ~30× smaller than today; shaving further buys nothing and risks a second request every sync on a fast sensor. |
| **D3** | A page shorter than asked | **Means the collection is exhausted** — Nocturne honours `count` and returns everything it has when that is fewer (`NIGHTSCOUT-DATA.md` §2, §8). Do not fetch again, whatever `from` is. | Fetching the large page "to be sure": it would return the same documents. |
| **D4** | Number of tiers | **Two**: small, then `BULK_*`. | Geometric growth. The backfill's first window (`from = now − 7d`) already misses the small page, so it would go small → big in two requests anyway; more tiers add requests, not reach. |
| **D5** | `OVERLAP = 6.hours` in `Nightscout::Sync` | **Unchanged.** It exists to catch late uploads (a phone offline for an evening), and its cost after Part A is one small page re-upserted. | Shrinking it to match the new interval. |
| **D6** | Schedule string | `every 6 hours` — Fugit turns it into `0 */6 * * *` on the **server's clock** (UTC on a typical VPS: 00/06/12/18 UTC). | A zone-pinned cron such as `"0 6,12,18,0 * * * Europe/Oslo"`, which Solid Queue accepts and Fugit parses. Not chosen because the user's zone lives in the database, not in a YAML file; note it in SPEC §5.5 as the operator's option. |
| **D7** | `limits_concurrency … duration:` on `SyncNightscoutJob` and `BackfillJob` | **`2.hours`** on both (they share `group: "nightscout"` and should match). A semaphore left behind by a killed job must expire well inside one interval, or the next scheduled sync silently blocks for a whole slot. A backfill is minutes, not hours, even paging 90 days. | Leaving `6.hours`, now equal to the interval. |
| **D8** | Re-probing capabilities on a schedule | **Out of scope.** The probe still runs at connect time and when the URL/secret changes (`NightscoutConnection`). Mention in SPEC §5.3 that a reconnect re-probes. | Periodic re-probe. Worth doing for a multi-user product; not this change. |

---

## 2. Part A — the bulk path asks for a page sized to the window

### 2.1 Where

`app/models/nightscout/importer.rb`. Today (lines ~48–78, ~149–165):

```ruby
BULK_ENTRIES = 30_000
BULK_TREATMENTS = 20_000

def import_entries(from:, to:)
  documents =
    if @capabilities.entry_dates_filtered?
      fetch_paged(from: from, to: to) { |cursor| ... }
    else
      slice(bulk_entries, from: from, to: to) { Mapper.entry_time(it) }
    end
  ...
end

def bulk_entries
  @bulk_entries ||= begin
    documents = Array(@client.entries(from: nil, to: nil, count: BULK_ENTRIES))
    @entries_seen += documents.length
    documents
  end
end
```

`bulk_treatments` is the same shape. Both are memoized once per `Importer`
instance; a `Sync` builds a fresh `Importer` every run, so nothing is stale
across runs.

### 2.2 What to build

Replace the two memoized `bulk_*` methods with **one small page cache per
collection that knows how far back it reaches** and grows to the `BULK_*`
tier only when a window asks for more than it has:

```ruby
SYNC_ENTRIES = 1_500
SYNC_TREATMENTS = 500

# The newest documents of a collection whose server ignores date filters,
# fetched at the smallest size that reaches `from`. A routine sync's window
# fits inside the small page, so it costs one request of a few hundred KB; a
# backfill window, or a Refresh after a week offline, misses it and gets the
# large page once, after which every later window reuses it.
def bulk_entries(from)
  @bulk_entries = grow(@bulk_entries, from, SYNC_ENTRIES, BULK_ENTRIES, :@entries_seen) { |count|
    Array(@client.entries(from: nil, to: nil, count: count))
  } { Mapper.entry_time(it) }
end
```

(Shape is a sketch; write it however reads best — a tiny `BulkPage` value
object holding `documents`, `asked`, `oldest` and a `reaches?(from)` is a
reasonable choice. Keep it inside `Importer`; no new file is required.)

The rule, exactly:

1. If nothing fetched yet → fetch the **small** page.
2. A page **reaches** `from` when `oldest_time(page) <= from`, **or** when
   `page.length < asked` (D3: the server has nothing older).
3. If the current page does not reach `from` and it was fetched at the small
   size → fetch the **large** page and replace it. Never fetch a third time.
4. `slice(page, from:, to:)` as today — the local slice is what makes an
   over-wide page harmless, and it stays.

Compute `oldest` with `filter_map { time }.min`, not by trusting document
order (the paged walk in `fetch_paged` already does it that way).

Keep the `@entries_seen` / `@treatments_seen` counters incrementing on
**every** fetch (they are diagnostics, not dedup).

`import_entries` / `import_treatments` change only in the bulk branch:
`slice(bulk_entries(from), …)`. Their signatures, return values and the
touched-days bookkeeping do not change. `Backfill` and `Sync` are untouched.

### 2.3 What must not change

- The filtered path (`fetch_paged`) and `import_on_board` — not a character.
  `devicestatus` is always windowed and both servers filter it (SPEC §5.8).
- `Capabilities` — the probe, its caching on the connection row, and
  `assuming(...)` for tests.
- Row counts, `source_uid` handling, `record_timestamps`, upsert semantics.

### 2.4 Tests (`test/models/nightscout/`)

Use WebMock's `assert_requested` / `assert_not_requested` with a `count:` query
matcher; the `nocturne_instance_test.rb` `stub_the_instance` helper is the
model for stubbing a server that returns the newest N regardless of filters.

Add to `nocturne_instance_test.rb` (or a sibling `bulk_page_test.rb` if that
file is getting long):

1. **A routine sync asks small and stops there.** Connection with
   `last_synced_at: 10.hours.ago`, capabilities assumed unfiltered for both.
   Run `Nightscout::Sync`. Assert exactly one `entries` request with
   `count=1500` and one `treatments` request with `count=500`; assert **no**
   request with `count=30000` or `count=20000`. Assert the imported rows equal
   the documents inside the window — the slice still works.
2. **A window the small page cannot reach gets the large page, once.**
   `last_synced_at: 20.days.ago` (a Refresh after a long outage). Assert two
   `entries` requests (small, then large) and two `treatments` requests; rows
   imported equal everything the server held inside the window.
3. **A short page is the end of the collection.** Server holds 200 entries
   in total; window reaches back 30 days. Assert exactly **one** `entries`
   request and all 200 imported.
4. **The backfill still reaches the whole history** — the existing first test
   in `nocturne_instance_test.rb` passes unchanged. Add one assertion to it:
   exactly two `entries` requests and two `treatments` requests over the whole
   backfill (small then large per collection), not one per window.
5. **A filtering instance is untouched.** In `sync_test.rb` (which assumes a
   filtering server) add `assert_not_requested` for any `entries`/`treatments`
   request lacking a date filter. Cheap insurance that the bulk branch is not
   entered.

The existing `sync_test.rb` "running it twice adds nothing" and
`importer_test.rb` cases must pass unmodified.

### 2.5 Documents

- `NIGHTSCOUT-DATA.md` §7 (and the summary bullet 2 near the top): the bulk
  path is now "one page sized to the window, grown to the whole collection
  only when the window reaches further back than the page did", with the two
  sizes and D3's rule. Update the `Importer#bulk_entries` reference (§9 area,
  line ~470) to the new method.
- `SPEC.md` §5.3 / §5.4 wherever "one large page" is described; the
  `import_on_board` comment in `importer.rb` line ~90 mentions the cadence
  ("one cheap request every twelve hours") — fix in Part B.

### 2.6 Commit

One commit. Title in the repository's voice (a sentence, no prefix), e.g.
*"The sync asked Nocturne for a month to keep a night"*. Body: what the bulk
path did, what it does now, D1–D4 in a line each.

---

## 3. Part B — every 6 hours

### 3.1 Code

- `config/recurring.yml`: `schedule: every 6 hours`. Keep the header comment's
  point (slow on purpose; Nightscout is the real-time layer) — six hours is
  still slow.
- `app/jobs/sync_nightscout_job.rb:7` and `app/jobs/backfill_job.rb:9`:
  `duration: 2.hours` (D7). Update the comment on the sync job: the semaphore
  must expire inside one interval so a killed run cannot cost a slot.
- `app/models/nightscout/sync.rb:2` comment: "every six hours".
- `app/models/nightscout/importer.rb` ~line 90 comment: "every six hours".
- `app/controllers/diary_controller.rb:13` comment ("changes at most every
  twelve hours").
- `app/controllers/nightscout_connection_controller.rb:6` comment.
- `config/queue.yml:2` comment ("twelve-hourly").
- `app/views/profile/_nightscout.html.erb:49`: "checks Nightscout every 6
  hours on its own".
- `test/integration/connecting_nightscout_test.rb:193–209`: the two
  assertions on that sentence.

### 3.2 A guard against the text drifting again

Add one small test (e.g. `test/config/recurring_schedule_test.rb`) that loads
`config/recurring.yml` and asserts `production.nightscout_sync.schedule ==
"every 6 hours"`, and that the Profile sentence in the view test names the
same interval. Same spirit as the tokens-bundle drift test in `AGENTS.md`.

### 3.3 Documents (every "12"/"twelve" about the sync)

- `SPEC.md:18` — principle 3 ("Sync every 12 hours (not every 5 minutes)").
- `SPEC.md` §5.5 (lines ~430–445): heading text, the YAML block, and add one
  sentence after it: *the schedule runs on the server's clock; an operator who
  wants fixed local times may use a zoned cron string, e.g.
  `"0 6,12,18,0 * * * Europe/Oslo"`* (D6).
- `SPEC.md` §5.8 line ~499 ("one cheap request every twelve hours").
- `SPEC.md` §10 table row for `SyncNightscoutJob` ("recurring every 12 h"),
  and mention the 2-hour semaphore.
- `SPEC.md` §11.6 ("data changes at most every 12 h").
- `README.md:210` and `README.md:441`.
- `AGENTS.md` — no change needed unless a sentence there names the interval
  (it does not today; check).

Do **not** renumber any SPEC section (AGENTS.md rule).

### 3.4 Commit

Second commit, e.g. *"Four syncs a day, so the morning appointment has the
night"*. Body: the practical reason, D5–D7, and that Part A is what made it
free. Delete `PLAN-SYNC.md` in this commit.

---

## 4. Cost, for the record

Measured rates (`NIGHTSCOUT-DATA.md` §8): 278 entries, ~114 treatments,
551 devicestatus per day. A sync window is interval + 6 h overlap + 1 h.

| | today (12 h, bulk 30k/20k) | after A (12 h) | after A + B (6 h) |
|---|---|---|---|
| Entries fetched per run (Nocturne) | whole collection (~7,400) | 1,500 | 1,500 |
| Treatments fetched per run (Nocturne) | whole collection (~5,500) | 500 | 500 |
| Devicestatus per run (both servers) | ~435 | ~435 | ~300 |
| Runs per day | 2 | 2 | 4 |
| Transfer per day (Nocturne) | ~10 MB | ~1.5 MB | ~2.5 MB |
| Rows upserted per day | ~1,500 | ~1,500 | ~2,000 |

On `cgm-remote-monitor` the filtered path already fetched only the window;
Part B adds ~35% rows and 2× requests there, all trivially small. SQLite,
Solid Queue rows (pruned after 2 days by `CleanupJob`) and RAM do not move.

---

## 5. Order of work

1. Commit this file (owner's convention: the plan lands before the work).
2. Part A: tests first (§2.4 cases 1–3 red), then §2.2, then §2.5. Both
   suites green. Commit (§2.6).
3. Part B: §3.1, §3.2, §3.3. Both suites green, rubocop clean. Delete this
   file. Commit (§3.4).
4. Do not push; the owner reviews the two commits on `dev`.
