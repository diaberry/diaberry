# Diaberry — Specification

**A self-hosted diabetes diary in Ruby on Rails + SQLite.**
This document is the app's specification: architecture, schema, glucose math, the Nightscout protocol, the security model, and per-screen behavior. Code comments cite it by section ("SPEC §4.1"), so **section numbers are stable — never renumber them**. When the code and this document drift, update the document.

---

## 1. Product summary & principles

Diaberry is the simplest possible way for one person with diabetes to see their glucose data and get ready for a clinic consultation. Since 2.0 it stands where a Nightscout would: in **Default mode** the user's AID uploads straight to it over the Nightscout API (§5.10) and follower apps read from it the same way (§5.11); in **Sidecar mode** it **connects to** an existing Nightscout instance instead, polls readings and treatments every five minutes, and never writes to it. Either way it turns the data into a diary, pattern insights, and clinic-grade AGP reports.

**Deployment model:** each user runs their own instance on their own VPS (or home server). The app is designed for exactly **one account**. There is no multi-tenancy, no user administration, no sign-up for a second person.

**Principles that drive every technical decision:**

1. **Boring, omakase Rails.** Rails defaults everywhere: Hotwire, importmap, Propshaft, Solid Queue, Solid Cache, Minitest. No JavaScript build step, no SPA framework, no CSS framework. Every dependency is a liability for a solo self-hoster running `bundle update` twice a year.
2. **SQLite as the only datastore.** One file to back up, zero services to babysit. Rails 8+ makes SQLite production-grade (WAL mode, litestream-friendly).
3. **Lightweight on the server.** A five-minute poll that asks only for the fifteen minutes since the last one — three small requests and one day's aggregate — with a six-hourly deep sweep behind it (§5.5); aggressive per-day caching; nothing that needs more than ~512 MB RAM.
4. **Never crash on volume.** The app must stay fast with 5+ years of CGM data (~500k readings). Every screen reads from bounded queries or pre-computed day aggregates (§11).
5. **Health data is sensitive.** Passkey-only auth, application-level encryption of personal fields, TLS everywhere, encrypted backups (§6).
6. **Mobile is a first-class citizen.** Responsive throughout, installable as a PWA on phone and desktop, landscape phone mode gives wider charts.
7. **Future-proof means updatable.** Pinned gems, Dependabot security updates, `bin/rails app:update` compatibility, CI running tests + Brakeman + RuboCop omakase on every push. No update button inside the app — updates happen by deploying.

---

## 2. Stack & architecture decisions

| Decision | Choice | Why |
|---|---|---|
| Ruby | Latest stable 3.4.x | Current, YJIT on by default |
| Rails | Latest stable 8.x (`rails new` at build time) | SQLite-first production defaults, Solid Queue/Cache, built-in PWA scaffolding, built-in rate limiting |
| Database | SQLite3, WAL mode | One user, one file, trivially backed up |
| Background jobs | Solid Queue (Puma plugin, in-process) | No Redis, no separate worker daemon; `SOLID_QUEUE_IN_PUMA=true` |
| Cache | Solid Cache | Same reasoning |
| Frontend | Hotwire (Turbo + Stimulus), importmap-rails, Propshaft | Zero build step |
| Charts | Hand-computed inline SVG in ERB partials, math in POROs under `app/models/charts/` | No chart library to age out |
| CSS | Two hand-written files: `tokens.css` (the bundled design tokens) + `app.css` | ~40 utility-ish component classes; no CSS framework |
| Fonts | Figtree, vendored woff2 in `app/assets/fonts/` | No external font host; app works offline/air-gapped |
| Auth | `webauthn` gem (webauthn-ruby ~> 3.x), passkeys only | Explicit product requirement; no passwords exist anywhere |
| HTTP client | `Net::HTTP` wrapped in one class (`Nightscout::Client`) | One API to talk to; a full HTTP gem is not warranted |
| Image handling | Active Storage (local disk) + `image_processing` gem for avatar variants | Rails default |
| Export archive | `zip_kit` gem, one deflated entry at a time (§8.8) | A correct streaming zip is a file format we should not own; no runtime dependencies, so five years never sit in memory (§11.3) |
| Testing | Minitest + fixtures + Capybara system tests + WebMock for Nightscout | Rails default |
| Deployment | Kamal 2 (Rails default) with a documented plain-systemd alternative | VPS target |
| Web server | Puma behind Thruster (TLS, HTTP/2, asset caching) | Rails 8 default Dockerfile ships Thruster |

**Gemfile beyond Rails defaults** (keep this list this short):

```ruby
gem "webauthn", "~> 3.4"
gem "image_processing", "~> 1.14"
gem "rqrcode", "~> 3.1"          # the install QR, drawn server-side as SVG (§7.5)
gem "zip_kit", "~> 6.3"         # the export zip, streamed one deflated file at a time (§8.8)
group :development, :test do
  gem "webmock"
end
```

`rqrcode` is pure Ruby and earns its place by removing two things that would otherwise be needed: an outbound request to a QR image service carrying this server's address, and a client-side library the CSP would have to be widened for (§6.2).

`zip_kit` is the same kind of choice: the CSV download is a zip (§8.8), and writing one that unzips everywhere, with entries whose sizes are only known once they are written, is a format to borrow, not to own. It streams, has no runtime dependencies, and is MIT.

**Application structure conventions:**

- Domain logic lives in POROs under `app/models/` namespaces, not in fat controllers or a `services/` junk drawer:
  - `Nightscout::Client`, `Nightscout::Sync`, `Nightscout::Backfill`
  - `Glucose::Stats` (aggregation math), `Glucose::Buckets` (range classification), `Glucose::Units` (conversion/formatting)
  - `Charts::DayTrace`, `Charts::Agp`, `Charts::HourByHour`, `Charts::MiniProfile`, `Charts::BasalPath` (each takes data + geometry, returns coordinate arrays / SVG path strings for the ERB partials)
  - `Insights::Engine` and one class per insight rule (§9)
- Controllers are thin and RESTful (§8.0 route table).
- All timestamps stored UTC; day bucketing via the time zone timeline — the user's homes and trips (§3.23, §4.4).

---

## 3. Domain model & schema

Single SQLite database. All tables use Rails defaults (`id` integer PK, `created_at`/`updated_at`) unless noted. 🔒 marks columns encrypted with Active Record Encryption (§6.3).

### 3.1 `users` — exactly one row

```
name                 string   🔒 (deterministic: false)
date_of_birth        date     🔒
diagnosed_on         date     🔒 (nullable) — when this started
setup_finished_at    datetime (nullable) — nil while the setup screen still owns the first session
source_mode          string   — enum: default | sidecar (default sidecar, CHECK users_source_mode_is_known)
aid_app              string   — enum: trio | loop | androidaps (nullable, CHECK users_aid_app_is_known)
units                string   — enum: mmol | mgdl (default mmol)
clock                string   — enum: 12h | 24h (default 12h, CHECK users_clock_is_known) — how a time of day is written (§4.9)
low_mgdl             float    — bottom of target range, canonical mg/dL (default 70.0)
high_mgdl            float    — top of target range, canonical mg/dL (default 180.0)
timezone             string   — IANA name, e.g. "Europe/Oslo" (captured at onboarding from the browser); the current home, mirrored from `zone_periods` (§3.23)
count_carbs          boolean  — NULL = derive from the data, true/false = the user said so (§4.8)
webauthn_id          string   — random WebAuthn user handle, generated once
```

- **The diabetes type is gone**, and `diagnosed_on` replaces it. The type decided nothing on any screen, and a report that names it says something about the person the numbers beside it do not; how long this has been going on is the fact a clinician actually reads. Optional, unlike the date of birth: plenty of people do not know the day, and a required field would make them invent one. A migration turned each `diagnosis_year` into the **first of January** of that year — the only part of the year the old number ever told us (`User.diagnosed_on_from_year`).
- `source_mode` is where the readings come from: `sidecar` polls someone else's Nightscout every five minutes (§5.5), `default` is the Nightscout-compatible endpoint the person's AID uploads to. Existing installs are Sidecar by definition. `aid_app` names that AID and stays nil in Sidecar mode, where we talk to Nightscout and never learn what is behind it; `User#aid_name` is the name to put inside a sentence ("Trio hasn't sent any readings"), which is `Your AID app` when it is nil — the case for the whole of Sidecar mode and for anyone who switched to Default from the Manage panel, which never asks which app it is. There is deliberately no *Other* option: the picker exists only to choose the one help sentence, and an app it does not name has no sentence to give (decided 2026-09-01).
- `clock` is asked on the onboarding units screen, pre-pressed from the timezone (§8.1), and changed in Profile (§8.8). The migration that added it gave every existing account the same guess — `24h` for a timezone beginning `Europe/`, `12h` otherwise — in SQL rather than through `Clock.guess`, so the two rules are written twice and must change together. The column default only catches a row nothing else set; the synthetic seed keeps it.
- Avatar: `has_one_attached :avatar` (Active Storage, local disk).
- Guard: a `before_create` raises if `User.exists?` — the app is single-account by construction.
- `User.sole` (or a memoized `Current.user`) is used everywhere instead of `current_user` lookups by id — but session auth still gates access (§6.1).
- `patterns_seen_at` **datetime, nullable** — when Patterns was last opened. Read by §8.4.4 to pick the default period, written once a day with `update_column` (its date is in the tab's ETag key, and `users.updated_at` is too, so writing it on every render would turn the key over on every visit). Not health data.

### 3.2 `passkeys`

```
user_id       references
external_id   string, unique  — WebAuthn credential ID (Base64URL)
public_key    string
sign_count    integer, default 0
nickname      string          — "MacBook", "iPhone" — user-editable
last_used_at  datetime
```

### 3.2b `devices` — one row per sign-in

```
user_id           references
passkey_id        references (nullable) — which credential opened it; null for a recovery link
token             string, unique  — the only thing the session cookie carries
name              string          — "iPhone", "Mac", from the user agent
browser           string          — "Safari", "Chrome", "Home screen app" (nullable)
ip_address        text   🔒       — the address the sign-in came from
user_agent        text   🔒       — the whole string, kept for the two guesses above
authenticated_at  datetime        — when the passkey was proved; the thirty days run from here
last_seen_at      datetime        — touched at most every 5 minutes (Device::SEEN_EVERY)
```

- One row per sign-in, not per machine: Safari and the home-screen app on the same phone are two sessions, and the user agent is what tells them apart in the list.
- `Device` is deliberately not called `Session`, so that `session[...]` (the cookie) and the row are never confused in the same file. See §6.1.

### 3.3 `nightscout_connections` — one row

```
user_id         references
url             string  🔒 — normalized: https, no trailing slash
api_secret      string  🔒 — the raw secret or token as entered
auth_kind       string  — enum: api_secret | token (auto-detected, §5.2)
status          string  — enum: unverified | ok | unauthorized | unreachable
last_synced_at  datetime — success only; a failed check never moves it
last_checked_at datetime — every attempt, successful or not
consecutive_failures integer, default 0 — what the poll's backoff counts (§5.5)
last_error      string
oldest_data_at  datetime — timestamp of the oldest entry we ever received
empty_source    boolean, default false — true when the connect-time probe found zero entries
timezone        string   — tz reported by Nightscout profile.json (informational)
read_until      datetime (nullable) — the overlap deadline; nil = read indefinitely (Sidecar)
forget_after_import boolean, default false — true for a Default-mode history import
```

- **`consecutive_failures` and `last_checked_at` are the poll's backoff** (§5.5). At a five-minute cadence a Nightscout that has gone away would otherwise be asked 288 times a day for nothing, so three refusals in a row stand the fast poll down to one attempt per half hour and the first answer resets the count. They are deliberately not `last_synced_at`, which is success-only and is what the status line reads as *last synced*. Neither is health data, so neither is encrypted.
- The row is permanent in Sidecar mode and temporary in Default mode. `read_until` is set when the first upload arrives, so the two sources overlap for a week and no reading is lost in the handover; `NightscoutConnection#reading?` is what the sync asks, and the job deletes the row once the deadline has passed. `forget_after_import` is the other temporary case: a Default-mode install that wanted its history imported hands over an address and a secret for one walk, and the backfill destroys the row when it finishes (§5.4).

### 3.4 `glucose_readings` — the big table

```
measured_at  datetime, indexed  — UTC
value_mgdl   integer            — Nightscout `sgv`, always mg/dL
trend        string             — Nightscout `direction` (nullable)
device       string             — what sent it: "Dexcom G7", "loop://Mia's iPhone" (nullable)
source_uid   string             — "sgv-{epoch seconds}"; unique index (§5.6)
day          date, indexed      — the date measured_at is filed under by the timeline (§4.4), at insert time (denormalized for fast grouping)
```

- Composite index on `(day, measured_at)`.
- Inserted only via `upsert_all(..., unique_by: :source_uid)` — sync is idempotent, and the key is the same whichever door the reading came through (§5.6).
- **`day` denormalization rule:** `day` is `Zones::Timeline#day_of(measured_at)` — the same for treatments and on-board samples — and nothing else writes it. When the timeline changes, `Zones::Refile` files the rows of the stretch it reached again and rebuilds those days' `day_stats`; it rewrites `day` and never a time. Changing the home zone because it was wrong from the start (rare; only via console, D7) is `bin/rails 'diaberry:timezone[Europe/Oslo]'`: a home edit, which changes the current home's zone (`users.timezone` and its row together) and files the stretch that home covers again through `Zones::Refile` — every day back to the first for someone who never moved — leaving earlier homes and trips as they were (`Diaberry::TimezoneChange`, D18). Trips and moves are Profile's (§8.8). `bin/rails zones:verify` is the dry run behind all of it: it files every row again in memory, recomputes every aggregate, and prints what would move, writing nothing — *0 rows would move* on any healthy database.

### 3.5 `treatments`

```
occurred_at   datetime — UTC; every reader filters on day first, so the composite index below is the only one it needs
day           date, indexed (with occurred_at) — same denormalization as readings
kind          string — enum: bolus | smb | carbs | temp_basal | profile_basal | note | temp_target | override | profile_switch | site_change | sensor_start | other; CHECK-constrained, since rows arrive by upsert and skip validations
insulin       float  (nullable) — units, for bolus/smb
carbs         float  (nullable) — grams
rate          float  (nullable) — U/hr, for temp_basal
duration_min  float  (nullable) — for temp_basal, and for a finite adjustment; nil when `indefinite`
automatic     boolean, default false — SMB / automated temp basal (detected from eventType, §5.4)
label         string — e.g. "Meal Bolus", "Correction"; on the three adjustment kinds it is the **display name** the user would recognise (the preset name, the temp target's reason, the profile's name), not the eventType — the eventType stays in `raw`
source_uid    string, unique index — the client's own identifier, or the time and event type (§5.6)
raw           json — the original Nightscout document, for future-proofing
percentage    float  (nullable) — insulin needs as a percentage of usual; 100 = unchanged
target_low    float  (nullable) — mg/dL
target_high   float  (nullable) — mg/dL; equal to `target_low` on a single target, a real pair on Loop's `correctionRange`
timeshift_min float  (nullable) — minutes the profile's whole schedule was shifted; AndroidAPS only
indefinite    boolean, default false, not null — no end time was ever set
```

**The three adjustment kinds** — `temp_target`, `override`, `profile_switch` — are what the user told the loop to *do*, as against what the loop then did. All three arrive as ordinary treatments from all three AID apps (§5.6), and they are what the adjustments lane draws (§8.3.5). They are purely additive: `bolus?`, `boluses`, `temp_basals`, `DayStat.recompute` and both doors are untouched by them, and `Treatment.adjustments` is the only scope that selects them.

**The two kit kinds** — `site_change`, `sensor_start` — are what the person changed about the hardware, and they are additive in exactly the same way: `Treatment.kit_events` is the only scope that selects them, `DayStat.recompute` and both doors are untouched, and a row keeps the `eventType` it arrived with as its label. All three apps send Nightscout's own event names, so the mapper is keyed on `eventType` alone: `Site Change` and `Insulin Change` (Nightscout's older name for the same event) are one kind, and `Sensor Start`, `Sensor Change` and `Sensor Insert` are the other. They are read by §9 rules 20 and 21 and by nothing else.

- `percentage`, `target_low`, `target_high`, `timeshift_min` and `indefinite` are **not encrypted**, the same standing as `treatments.insulin` and `glucose_readings.value_mgdl`: they are already inside an at-rest-encrypted database (§6.3), and a column-level cipher on a value a chart reads every render buys nothing.
- Changing the CHECK constraint rebuilds the table in SQLite, so it has a migration of its own and `UPGRADING.md` says to back up first.

### 3.6 `basal_profiles`

Snapshot of the scheduled basal pattern from Nightscout `profile.json`, used to draw the basal line where no temp basal overrides it.

```
starts_at   datetime — when this profile became active
schedule    json     — [{ "minutes": 0, "rate": 0.85 }, ...] (minutes since local midnight)
document    text 🔒  — the whole profile document as it arrived (nullable)
source_uid  string, unique
```

- `document` is kept beside the derived schedule because **a follower app wants the ratios, the sensitivities and the targets**, and none of those can be read back out of a basal schedule. Both doors store it: the write door from what the AID uploaded, the sync from what Nightscout returned. Nil on rows imported before the column existed, until the next sync re-upserts them; the read door skips those.
- `schedule` may be `[]`. A Loop profile carries ratios and targets and leaves the basal schedule to the pump, and that is still a profile worth keeping.

### 3.6b `on_board_samples`

What the loop said was on board, as it said it. One row per `devicestatus` document (§5.8) — never anything Diaberry worked out for itself.

```
sampled_at  datetime, indexed with day — UTC; devicestatus `created_at`
day         date — sampled_at in the user's tz, same denormalization rule as §3.4
iob         float, not null — net insulin on board; **may be negative**
basal_iob   float (nullable) — the temp-basal deviation component
bolus_iob   float (nullable) — boluses and SMBs
cob         float (nullable) — grams on board
device      string (nullable) — devicestatus `device` ("Trio", "openaps://…", "loop://…")
source_uid  string, unique index — devicestatus `_id`
```

- Composite index on `(day, sampled_at)`; inserted only via `upsert_all(..., unique_by: :source_uid)`.
- **No `raw` column**, unlike `treatments`. A devicestatus document is 3–5 KB, most of it four BG forecasts of 40-odd floats each and a free-text `reason`; at ~551 documents a day that is ~700 MB a year to store data no screen reads. The six numbers are kept and the rest is dropped.
- **Timestamps are not unique.** The loop uploads in bursts of two a few seconds apart, and identical timestamps carrying distinct `_id`s have been observed. Nothing is ever keyed on the timestamp.
- Not encrypted, the same standing as `glucose_readings.value_mgdl` and `treatments.insulin`.
- A busy loop writes ~551 rows a day, so like §3.4 this is never read without a bounded `day` filter (§11.2).

### 3.7 `day_stats` — the aggregate cache (the "years of data" answer)

One row per calendar day that has any data. **Every multi-day screen (diary calendar, patterns rail, deltas, report headline numbers) reads only this table.** Raw readings are queried only for single-day charts and for percentile computations over a bounded window (≤ 92 days).

```
day               date, unique index
readings_count    integer
expected_count    integer  — 1440 / detected sensor interval (§4.6)
avg_mgdl          float
sd_mgdl           float
min_mgdl          integer
max_mgdl          integer
pct_vlow          float — % of readings < 54 mg/dL
pct_low           float — % in [54, low)
pct_target        float — % in [low, high]
pct_high          float — % in (high, 250]
pct_vhigh         float — % > 250
bolus_units       float
basal_units       float
carbs_g           float
auto_pct          float (nullable) — % of day under automated delivery (§4.7)
sensor_pct        float — readings_count / expected_count * 100, capped 100
gap_minutes       integer, default 0 — minutes the sensor was not reporting:
                  max((expected_count - readings_count) * interval, 0). Today is
                  measured against the minutes elapsed, as expected_count is.
range_low_mgdl    float — the target range used when this row was computed
range_high_mgdl   float
hourly            json, nullable — the day vector: 24 entries, one per local
                  hour h = 0..23, each [count, mean_mgdl, sd_mgdl, n_below,
                  n_above]. ~500 bytes a day. Nullable until recomputed.
```

- **The day vector, `hourly`.** An experiment (§8.4.3) watches one part of the day across up to 90 days before a change and 90 after. That is 180 days of readings, which §11.2's ≤ 92-day raw-read rule forbids, so each row carries its own hour-by-hour summary instead. An hour with no readings is `[0, nil, nil, 0, 0]`; the array always has 24 entries. `n_below` counts readings `< range_low_mgdl` and `n_above` readings `> range_high_mgdl`, the edges `Glucose::Buckets` draws (`low ≤ v ≤ high` is in range), so **time in range over any set of hours is exact**: `(count − below − above) / count`. The pooled mean and SD are exact too, from the per-hour mean, SD and count — the same identity `Glucose::Aggregate#sd_mgdl` uses across days. Percentiles are not in it and cannot be; the hour-by-hour chart keeps its bounded raw read. `DayStat.hourly_from(readings, low:, high:, zones:)` computes it as a pure class method, and `DayVector` reads it: `tir(hours)`, `coverage(hours)`, `mean(hours)`, `sd(hours)`, `count/below/above(hours)`. A row whose `hourly` is nil — one written before the column existed — reads as a day with no data rather than a day of zeroes, and the UI says the sensor was off (§8.4.3). The hour is the **clock's** (§4.4): on the two DST days an hour holds none or twice its readings, and a 41-hour day after a flight west counts seventeen of its hours twice; that is the truth of that day and is stored as such. Rows written before the column existed held `NULL` until their next recompute; the 2.0.0 migration `BackfillHourlyDayVectors` recomputes every such row once, newest first, on the way through (~1,800 rows at five years, tens of seconds), and `bin/rails diaberry:recompute_all` repeats the pass by hand if it ever has to.
- Recomputed by `DayStat.recompute(day)` (single SQL pass over that day's readings + treatments).
- `gap_minutes` is derived, but **stored**, because the diary draws it on every cell of a window up to 92 days and must never reach for the readings table to do it (§11.2). It is a **total, not a stretch**: a sensor that lost a dozen single reads across the day, five minutes apart, and a sensor that was off for an hour are the same number here. A working Dexcom on a phone that is sometimes in another room delivers ≈278 of the nominal 288 (`NIGHTSCOUT-DATA.md` §3), so an untroubled day carries 50–120 of these minutes and every day in the diary tripped a 30-minute threshold — twelve days of real data, twelve warnings, two real holes. `DayStat#gap?` is therefore **180 minutes or more**, a size scattered misses cannot reach and the first at which the bar's hollow (§8.2.2) is wide enough to see. There is no label: `gap_minutes` phrased as *"1.3 h with no data"* read as a stretch of dead sensor, which it was not, and no reader could act on it — the hollow carries what is left to say. Rows written before the column existed hold 0 until their next recompute; `bin/rails diaberry:recompute_all` forces the issue.
- After each sync: recompute only affected days.
- When the user changes their target range or units: enqueue `RecomputeDayStatsJob`, which recomputes all rows where `range_low_mgdl/high` differ from the current range (batched, low priority). Screens tolerate briefly-stale rows.

### 3.8 `tags` and `day_tags`

```
tags:      name string (unique, case-insensitive), position integer
day_tags:  tag_id references, day date; unique index on [tag_id, day]
```

- Seeds create the default library: **Sick, Exercise, Travel, Hormones, Stress, Alcohol** (positions 1–6).
- Deleting a tag destroys its `day_tags`.

### 3.9 `questions` — the appointment to-do list

```
text      string 🔒
done      boolean, default false
position  integer
```

### 3.10 `appointments` — kept visits

```
visited_on      date   — stamped the day the visit is kept; one row per calendar day
window_start    date   — the first day of the window whose numbers were frozen
window_end      date   — the last day of it
period_label    string — e.g. "Last 2 weeks", frozen at keep time; only still read
                         for rows written before window_start/end existed
stats_snapshot  json   — the frozen numbers, versioned (see below)
questions_text  text 🔒 — the questions list, one per line, frozen at keep time
agreed_text     text 🔒 — what they told me — frozen; nothing edits a kept visit
```

`stats_snapshot` has two shapes and `Appointments::FrozenSnapshot` is the only thing that knows either:

- **v2**, a Hash: `{version: 2, tir: {target:, stack: [{key:, pct:}, …]}, insulin: {total:, basal:, bolus:}, rows: [{key:, label:, value:, unit:, tone:}, …]}`. Values are formatted strings, so a visit keeps the unit it was taken in. Bucket keys and tones are stored, never colours — `Glucose::Buckets` is asked for the fill at render time, so a palette change never has to reach back into a kept record. A metric with no data behind it is **absent from `rows`**, not frozen as a zero.
- **v1**, an Array of `{label:, value:}` — written before Appointments 2.0. It cannot be backfilled: you cannot reconstruct a frozen window's distribution after the fact, which is the point of freezing it. So it degrades (§8.5) rather than inventing anything.

Both `visited_on` and the window dates are unencrypted, as `visited_on` always was; everything the user wrote stays 🔒.

### 3.11 `reports`

```
title           string — "Clinic visit summary" | "My full record" | custom section list
preset          string — enum: clinic | me | custom
sections        json   — {ident: bool, agp: bool, basics: bool, daily: bool, trends: bool, visit: bool}
period_start    date
period_end      date
questions_snapshot text 🔒 — the questions frozen at creation, for the visit section:
                            JSON `[{text:, done:}, …]` so a question already ticked
                            off prints ticked (§8.7). Reports written before that
                            hold one bare line per question and read as none ticked.
```

- Reports **store the period and section toggles, not rendered output**. Charts re-render from the database on open — historical data is effectively append-only, so a report opened later shows the same numbers. The `visit` section renders from `questions_snapshot`, never from the live questions list.

### 3.12 Entity relationships

```
User 1—n Passkey
User 1—n Device        (Passkey 1—n Device, dependent: :destroy)
User 1—1 NightscoutConnection
Therapy::Sheet 1—n Therapy::Preset   (dependent: :destroy)
Therapy::Sheet 1—n Therapy::Setting  (dependent: :destroy)
Therapy::Sheet 1—n Therapy::Change   (as `entries`, dependent: :destroy)
Therapy::Preset 1—n Therapy::Setting (dependent: :destroy — a preset's rows go with it)

GlucoseReading, Treatment, OnBoardSample, BasalProfile, DayStat, Tag/DayTag,
Question, Appointment, Report, Therapy::Sheet — all global (single-user app, no
user_id needed beyond users/passkeys/connection; keep them user-less for
simplicity). A therapy sheet is keyed on `aid_app` instead, which is what makes
switching apps keep the old one (§3.17).
```

### 3.13 `upload_credentials` — at most one row

```
sha1_form_digest    text     🔒, not null — SHA256(SHA1_hex(password))
sha512_form_digest  text     🔒, not null — SHA256(SHA512_hex(password))
claimed_at          datetime (nullable) — NULL = minted by the wizard, no account yet
rotated_at          datetime (nullable)
last_upload_at      datetime (nullable) — bumped on every accepted write, at most once a minute
last_upload_device  string   (nullable) — `device` of the newest document that named one
last_refused_at     datetime (nullable) — the door last turned a password down, at most once a minute
```

- The password an AID uploads with, in Default mode (§6.6). One row, the way `users` is one row: there is one upload door and one key to it, and a `before_create` raises `"Diaberry holds one upload password"` rather than let a second key exist that nobody can see or revoke.
- **The plaintext is never stored.** What a client sends in `api-secret` is `SHA1_hex(password)` (Trio and Loop) or `SHA512_hex(password)` (Nightscout also accepts this), so the row holds the SHA-256 of each of those two forms and `UploadCredential.authenticate` compares the digest of what arrived, in constant time, against both. A stolen database therefore cannot be replayed as a header.
- The plaintext exists only in the moment it is minted: `UploadCredential.mint!` and `#rotate!` return it, the screen prints it once, and the only way back is a new one. Rotating invalidates the old password immediately — uploads stop until the new one is pasted into the app, which is what makes ✕ a real revocation.
- `claimed_at` is nil while the wizard holds the row: the credential is minted before the account exists, so the AID can be pointed at Diaberry and already be uploading by the time the last question is answered (§8.1). It is claimed by the end of a Default onboarding, by `to_default!` (§5.9), by `rotate!`, and — if it is still pending when it meets a Default account — **by the door itself on the first request it would otherwise have refused** (§5.10). A Sidecar onboarding destroys it, at the switch and again at completion. A pending row is replaced by the next `mint!` **unless it has accepted an upload**: that password is in somebody's phone, so a second browser opening the connect step is shown *"Already in Trio, and uploading."* rather than a new password minted over it. Every one of these was a way for a Trio that had said *connected* to be answered 401 for ever (2026-09-10, `BEACON-DATA.md`).
- `last_refused_at` is stamped by `refuse` when a password was offered and matched nothing — never for a missing header or a share token in it — so the setup screen can tell *"nothing has arrived"* from *"it is arriving and being turned down"* (§8.1).

### 3.14 `device_status_documents` — the ring buffer

```
recorded_at   datetime, not null, indexed — the document's created_at / mills / date
device        string   (nullable)
source_uid    string, not null, unique index — `_id` → `identifier` → "ds-{ms}" (§5.6)
document      text 🔒, not null — the whole devicestatus document, `serialize coder: JSON`
```

- **Nothing in Diaberry reads this table.** Everything the app needs from a devicestatus document is already distilled into `on_board_samples` (§3.6b), which is bounded by day and indexed for it. This exists so the read door can hand a follower app the loop's own document — its predictions, the reasons it gives for what it did, the pump's battery and reservoir — all of which is shaped by the AID and not by us.
- So it is a **ring buffer, not a table**: `KEEP = 2.hours` and `CAP = 600` rows, both enforced on **every** write by `Beacon::RingBuffer`. Two hours is what any follower app asks about; six hundred rows covers two documents per loop cycle from two devices at once. Two indexed deletes against a table that never holds more than six hundred rows is cheap enough to do every time, and doing it every time is what removes the need for a job that could fail silently.
- **Written by both doors.** The write door stores every document it accepts; the Sidecar sync stores the ones it fetched that are newer than `KEEP`, so a Sidecar install can serve a follower too. It is **not** in the export or the `.berry` (§8.8 item 6, §8.12.3) — a two-hour cache is not part of anybody's record — and it is in `Account::ERASED_IN_ORDER` like every other table.

### 3.15 `shares` — one row per person or device

```
name              text     🔒, not null
kind              string   not null — enum: person | device (CHECK)
icon              string   (nullable) — enum: display | phone | watch | tablet (CHECK); devices only
token             text     🔒, not null — the plaintext; the address is the credential
token_digest      string   not null, unique index — SHA256(token), how it is looked up
first_fetched_at  datetime (nullable) — the "Since" date, written once
last_fetched_at   datetime (nullable) — throttled to once a minute (SEEN_EVERY)
```

- `has_one_attached :photo` (person; validated like the avatar), `has_one :invite` (a `RevealLink` of kind `invite`, §3.16, cascading).
- **The plaintext token is kept as well as its digest.** The invite page and the device panel have to print the address *after* the row was created, and a digest cannot be turned back into a link. Encrypted at rest, at the same standing the Nightscout secret already has (§6.3); the digest is what the read door looks up by, because non-deterministic encryption cannot answer an equality query.
- **State is derived, never stored** — `dormant | live | waiting | expired`, worked out from those three timestamps and the invite every time it is asked. **A person's row follows the invite's own clock** (`RevealLink#expired?`, §3.16): seven days to open it, then the fifteen minutes it stays readable once tapped. It used to read only `expires_at`, so a tapped invite that had run out its grace sat at *"Invite not opened yet · expires in 6 days"* for the rest of the week while the page it pointed to said it had run out (2026-09-10). Once opened, `detail` says *"Invite opened · not connected yet"* and the row's only offer is **Make a new invite** (`reinvite?`) — the old link is bound to the browser that opened it, so *Send the invite again* would hand over a page that says it has already been opened. Nothing sweeps: a nightly job that failed would leave a live address behind, and `Share#servable?` is asked at request time instead. A share is refused when it has fetched nothing for **30 days** (`DORMANT_AFTER` — an address left alive on a forgotten screen is the risk, not the silence), and a **device** is refused when it never fetched at all within **7 days** of being made (`UNFETCHED_LIFETIME` — it was set up wrong or never set up, and its address should not outlive the attempt).
- `group` ∈ `live | todo | dormant` is what the list is drawn in (§8.9). `detail` is deliberately only ever about the **log**: we never know *who* is fetching — the address authenticates itself and a forwarded link is invisible — nor whether a human looked, since apps poll on a timer.
- **Shares are not in the export, or in a `.berry`.** They are credentials, not the record: a copy of your export should not be a working set of keys to your glucose. Hard delete on ✕ — no `removed_at`.

### 3.16 `reveal_links` — invites and both self-links

```
kind                string   not null — enum: invite | share_setup | upload_setup (CHECK)
share_id            references (nullable, cascade) — set for invite and share_setup
token_digest        string   not null, unique index
expires_at          datetime not null — created_at + OPEN_FOR (7 days)
revealed_at         datetime (nullable) — the deliberate tap
browser_key_digest  string   (nullable) — SHA256 of the cookie set at reveal
secret              text     🔒 (nullable) — upload_setup only: the upload password, for the link's life
app_label           string   (nullable) — upload_setup only: the AID the page names before an account exists
```

**One model for three kinds**, because the rule is identical for all of them and worth writing once:

- **Loading the page does not spend the link.** WhatsApp, iMessage and Slack fetch a URL to build a preview, so a bare `GET` must never burn an invite or count as opened. The reveal is a deliberate tap.
- **Revealing binds it to that browser; it does not destroy it.** She taps, goes to the App Store, installs the app, comes back — and the details are still there for **`GRACE` = 15 minutes**, same browser. Any other browser, or one carrying no cookie, is told it has already been used. `page_state(browser_key)` ∈ `intro | ready | used | ran_out` is the whole rule in one method.
- **Done is a one-way door.** There is no "show me those details again": a lost link means a new invite from the owner, not a way back into an old one.
- `upload_setup` links carry no `share_id`. What they reveal is the upload credential, whose plaintext is not stored (§3.13) — so the link holds the password 🔒 for its seven-day life, and the nightly sweep nulls it.
- **The plaintext token is kept beside its digest**, encrypted, exactly as `shares.token` is (§3.15) and for the same reason: the share panel prints an invite's URL every time it is opened, and that is a `GET`. A digest cannot be turned back into a link. It costs nothing that was not already spent — a database read with the keys already yields `shares.token`, which is a permanent address, where this is a link that expires in a week and dies the moment it is opened.
- **One live setup link per share.** Opening *Set it up from another device* reuses the `share_setup` link nobody has opened yet, and mints a fresh one once the old has been revealed or has run out.

### 3.17–3.20 The Therapy sheet — four tables

The settings the loop runs on, kept by hand, plus a log of every change to them (§8.11). **Nothing in these tables ever syncs**: there is no `synced_at`, no remote id, and no column that could hold one.

The shape answers the open question in the design notes with **both** — the current value of every setting *and* an append-only change log. Deriving the values from the log alone would be cleaner, and it would make the origin snapshot a required record; keeping both means every datum is kept, which is what later Patterns work needs to correlate a change with what happened after it.

#### 3.17 `therapy_sheets` — one per AID app the user has ever had

```
aid_app     string, unique index — CHECK in ('trio','loop','androidaps')
started_on  date (nullable) — nil until "Start tracking changes"; then the origin entry's date
```

Keyed on the app rather than being one row, because switching apps leaves the old sheet and its whole log exactly as they were (§8.11.8). `Sheet.current` finds or creates the sheet for `users.aid_app` and fills it from that app's tree on creation; it returns **nil** when `aid_app` is nil, which is Sidecar mode and has no tab.

#### 3.18 `therapy_presets` — the user's own preset groups

```
therapy_sheet_id  references
kind              string — CHECK in ('adjustment','temp_target','preset')
name              text 🔒
position          integer, default 0
```

Not tree rows: these are objects the user built on their phone (§8.11.5). A preset's own settings are keyed off its **id**, so two presets called Sleep never collide and renaming one does not orphan its values.

#### 3.19 `therapy_settings` — the standing value of every setting

```
therapy_sheet_id   references
therapy_preset_id  references (nullable)
key                string — "section/row", or "preset:<id>/row"; unique with sheet_id
value              text 🔒 (nullable) — JSON; nil while the row is blank
state              string, default "blank" — CHECK in ('blank','default','own')
changed_on         date (nullable) — the sheet's "since {date}" line
```

- **`value` is JSON** because one column has to hold every type the tree has: a number, a boolean, a string, `{on:, val:}` for a `boolnum`, `[lo, hi]` for a `range`, or `[{t:, v:}, …]` for a schedule — where `v` is itself a pair on a range-valued one. Glucose values are stored canonically in **mg/dL** (§4.1).
- **The three states are the three classes of row** (§8.11.1). `blank` — nobody has written it down, so the row reads `—` and the first run counts it. `default` — the app's shipped value standing in, which the change sheet says out loud (*"Trio's default, not yours yet"*). `own` — the user's own number. A stored `false` or `0` **is** a value; only `blank` means nothing has been written down.
- `key` is deliberately **not** encrypted: `therapy/basal` is the same string for everyone running the same app, and it is what the URL carries and what the unique index is on.
- Seeding writes through `insert_all`, which casts every value through its attribute type — and for an encrypted attribute that type *is* the cipher, so the plaintext JSON goes in and lands enciphered. Encrypting by hand first put it through twice.

#### 3.20 `therapy_changes` — the timeline

```
therapy_sheet_id  references
setting_key       string (nullable)
setting_name      text 🔒 — denormalised, so the log survives a tree edit
kind              string — CHECK in ('change','written_down','origin','kept_defaults','app_switched')
changed_on        date, not null — indexed with sheet_id
old_value         text 🔒 (nullable) — JSON, the same shapes as therapy_settings.value
new_value         text 🔒 (nullable) — JSON
reason            text 🔒 (nullable)
from_default      boolean (nullable) — was old_value the app's own shipped value? (§8.11.4)
count             integer (nullable) — kept_defaults only: how many rows it covered. Neither is written any more (§8.11.6); rows from sheets started before 2026-09-11 remain and are skipped
```

- **The delta is not stored.** The line the user reads — `30 → 90 min`, `07:30 · 5.3 → 5.0 mmol/L`, `3 segments changed` — is computed at render time from `old_value` and `new_value` through the one formatter (§8.11.7), so switching display unit or fixing a piece of copy reaches entries written a year ago.
- **`from_default` is read before the patch, because the patch is what destroys it.** `30 → 90 min` states the old number as a fact about the user's therapy; where the row was still standing on the app's own shipped value — filled in from the tree by Diaberry and never confirmed by anybody — it never was one, and the timeline says so: **`Trio's 120 → 140%`** (§8.11.4). It cannot be worked out afterwards, because the same number could equally be one the user wrote down and meant. Nullable and not backfilled: an entry written before the column existed does not know, and says nothing rather than guess. Never true on a schedule — every schedule is class one in every tree, so the app ships nothing for it and there is no default to move off.
- `setting_name` is denormalised beside `setting_key` for the mirror-image reason: the log has to survive a row being renamed in the tree, or a preset being removed.
- **Newest first, and within a day the newest write first.** Several changes on one day share one dot and one date and stack under it — which is the shape the same-day warning is designed to produce (§8.11.3).
- The `origin` entry is not counted among a day's real changes: starting to track is not something the user did to a setting. Nor is a legacy `kept_defaults` entry — confirming a section's shipped values before the start was not a change either.
- The association on `Sheet` is `entries`, not `changes` — Active Record owns that word for dirty tracking, and an entry is what the timeline calls one of these anyway.
- **Every field is sensitive by default** (§6.3). A basal rate says as much about a person as a glucose reading does, and the line of why they changed it says more. A test dumps every column of all four tables out of SQLite and asserts no value, reason or preset name is readable; `filter_parameters` covers `value`, `reason`, `why`, `steps`, `lo` and `hi` alongside `name`.

---

### 3.21 `experiments` — one deliberate change, watched

```
text            🔒 text, not null  — what is being tried
note            🔒 text, nullable  — what made them try it
window          string, not null   — all | mornings | afternoons | evenings | nights
days            integer, not null  — 7 | 14 | 30 | 90
started_on      date, not null
state           string, not null, default "running"  — running | closed
outcome         string, nullable   — archived | stopped
verdict         string, nullable   — working | flat | other | coin_toss | unclear
verdict_data    json, nullable     — the whole comparison, below
decided_on      date, nullable
source          string, not null, default "manual"  — pattern | therapy | appointment | manual
pattern_rule    string, nullable   — which pattern the door was
therapy_change_ids  json, nullable — the Therapy entries this run is about (§8.11.3)
appointment_id  integer, nullable
seen_at         datetime, nullable — when the answer was read (§7.2)
deleted_at      datetime, nullable
CHECK on window, days and state; index [state, started_on]; index deleted_at;
index [state, verdict, seen_at]
```

Four fields are the whole model: what you are trying, which part of the day to watch, how long, and optionally why. Everything else is bookkeeping.

- **`text` and `note` are encrypted** (§6.3): what a person is trying, and why, is as much a fact about them as a glucose reading. A test dumps the SQLite file and asserts neither is readable.
- **The CHECK constraints are at the database as well as the model.** A window the arithmetic has no hours for would decide a verdict against nothing.
- **Nothing is ever destroyed** — `deleted_at` is set — and there is **no `default_scope`**, because a soft delete that hides rows from every query is exactly how a collision check quietly stops seeing changes that happened. Scopes: `kept`, `running`, `closed`, `with_verdict`, `history` (`kept.closed`, archived, with a verdict — a run stopped early is not a result).
- **Dates.** `end_on = started_on + days` is the first day *after* the run, which is what "until 27 August" means; `ready?` is `today >= end_on`; `progress` is `(today − started_on) + 1` clamped to `1..days`, because a run started today is on its first day, not its zeroth.

**`verdict_data`** is `Insights::Verdict::Result` as JSON, floats to two decimals: `verdict`, `reason` (`sensor` | `collision` | null), `before_pct`, `since_pct`, `delta`, `ci_low`, `ci_high`, `ahead_pct` (whole), `settles_days` (7/14/30/90/null), `before_days`, `since_days`, `coverage_before`, `coverage_since`, `collided_with` (an experiment id or null). `reason`, `ahead_pct` and `settles_days` are what the copy reads out; a verdict that cannot be a result still has to say something.

### 3.22 `pattern_mutes` — Ignore, with an expiry

```
rule          string, not null  — the rule key
subject       string, not null, default ""  — what the ignore applies to
muted_until   date, not null
unique index on [rule, subject]
```

Ignoring a pattern is not deleting it: the rule keeps running, and a thing that is still true in three months says so again. A first ignore lasts `MUTE_DAYS` (90); a second one, pressed after the first has run out, lasts `MUTE_AGAIN_DAYS` (365) — someone who ignores the same thing twice has answered the question. Pressing Ignore on a row that is already gone changes nothing, so the clock cannot be restarted by accident.

Keyed on `(rule, subject)`, because a rule can be about more than one thing: ignoring *You run high in the afternoon* must not silence the same rule when it starts firing about the evenings. `subject` is `""` — not NULL, which would not take part in the unique index — for the rules that can only be about one thing. `PatternMute.active` is `muted_until >= today` (inclusive: an ignore does not lapse on its last day), and `PatternMute.active_keys` hands the engine one hash for all thirteen rules.

### 3.23 `zone_periods` — which clock, when

```
kind          string, not null — home | trip (CHECK zone_periods_kind_is_known)
city          string 🔒, not null — the name the person picked, as shown ("Tokyo")
zone          string 🔒, not null — IANA identifier, validated against TZInfo
starts_at     datetime — nil only for the first home
start_minute  integer — the "Around what time?" answer; nil = start of the day
ends_at       datetime — trips only
end_minute    integer — trips only; nil = start of the day
```

- **Homes chain end to end**, ordered by `starts_at`: the first has none, each move starts the next. The latest home is the current one and `users.timezone` **mirrors it** (§3.1) — `User` writes the latest home whenever the column changes (`ZonePeriod.follow_home!`), so code that reads the column (`Clock.guess`, onboarding) keeps working. The account's first home is written with the account; the migration that made the table wrote one for an existing account from `users.timezone`.
- **Trips lay over the chain.** Before an arrival the home in force applies, from it until the return the trip's zone, then home again. The arrival instant is read **in the trip's zone**, the return **in the home zone** in force then, a move **in the new zone** — each stored resolved, as `starts_at`/`ends_at`; the minutes are kept only to reopen the form as it was entered. Back-to-back trips are allowed and overlapping ones refused; a move can't be dated before the last one. A trip still running at a move's moment ends there.
- `Zones::Timeline` reads the whole table — a handful of rows for life, and `city`/`zone` are encrypted without determinism, so it could not be queried by value anyway — and answers which day and hour every moment is filed and drawn under (§4.4). `Current.zones` holds it for a request.
- Every save or delete **touches the user**, because every page's ETag carries `users.updated_at` and every day may have moved, and drops `Current.zones`.
- Rows only say where the clock was. Stored readings never change: a trip changes which `day` a row is filed under and which hour it is drawn at, so adding, editing or deleting one is safe and reversible.

---

## 4. Glucose math & conventions

Get these exactly right; they are the product.

### 4.1 Canonical unit

Everything is **stored in mg/dL** (Nightscout's native `sgv` unit, integers). Display converts at the edge:

```
mmol = mgdl / 18.0182          # display with 1 decimal, e.g. "7.8"
mgdl = round(mmol * 18.0182)   # display as integer, e.g. "140"
```

`Glucose::Units.format(mgdl, units:)` is the **only** place formatting happens. The user's target range is entered in their display unit but persisted in mg/dL floats.

### 4.2 Range buckets

Five buckets, matching the international consensus:

| Bucket | Rule (mg/dL) | Color token | Text token |
|---|---|---|---|
| `vlow` | `< 54` (3.0 mmol) | deep coral (`color-mix(in oklab, var(--coral-500) 82%, #3B2A22)`) | same |
| `low`  | `54 ≤ v < low` | soft coral (`color-mix(in oklab, var(--coral-500) 62%, var(--paper))`) | `--coral-500` |
| `target` | `low ≤ v ≤ high` | `--green-500` | `--green-700` |
| `high` | `high < v ≤ 250` (13.9) | `--violet-300` | `--violet-400` |
| `vhigh` | `> 250` | `--violet-500` | `--violet-600` |

The coarse 3-segment bars (calendar cells) merge `vlow+low` → coral and `high+vhigh` → `--violet-400`.

### 4.3 Derived metrics

- **TIR** = `pct_target`. Goal chip: ≥ 70% good.
- **Average glucose** = mean of readings in window. Report goal: < 154 mg/dL (8.6 mmol).
- **CV (variability)** = `sd / mean * 100`, rounded. Goal ≤ 36%.
- **GMI** = `3.31 + 0.02392 × mean_mgdl` (%), 1 decimal. Goal < 7%.
- **Deltas** = current window metric − previous window metric, where the previous window is the same number of days immediately before the current one.
- Band goals on the report: vhigh < 5%, high < 25%, target ≥ 70%, low < 4%, vlow < 1%.

### 4.4 Time & days

- **A date never comes back.** A date starts the first moment the clock the person was on reaches its midnight and lasts until that clock first reaches the next one: a running maximum of local wall time. *Which* clock is the timeline's (§3.23): the home in force, or a trip's zone between its arrival and its return. On an ordinary day at home this is midnight-to-midnight in `users.timezone`, exactly as it always was.
- **Consequences.** A day lasts anywhere from **0 to about 49 hours** (`Zones::Timeline#minutes`): a flight east shortens it, a flight west stretches it, and a date the clock jumps over entirely — Pago Pago to Apia — has none at all. When a clock goes back across a midnight (a flight west in the evening, a move, and in Santiago, Asunción, Beirut, Cairo and Tehran the night summer time ends, at 24:00) the date it had reached **holds** until the new clock catches up: the repeated hour is filed under the new date, not the old one. Everyone whose clocks change at 02:00 or 03:00 has no such stretch, and the 2026-09 migration that brought the rule in re-filed the midnight ones once (`Zones::Refile.held_stretches!`).
- **Two minutes, never mixed up.** The **clock minute** is what the wall said (0–1439), in the zone in force at that instant; hour-of-day statistics (`day_stats.hourly`, `Glucose::Slots`, Patterns, the AGP), the basal schedule (`rate_at`) and every time a person reads use it. The **elapsed minute** is minutes since the day's first instant, 0 to the day's length; only drawing one day, and arrays sized to the day (`Charts::BasalPath`), use it. On an ordinary day they are the same number — which is how mistakes between them hide.
- `Current.zones` is the timeline for a request, `Current.today` its `day_of(now)`. A time shown to a person (the loop light, the share list, the updater line) is written in the zone in force **now**.
- Readings/treatments store UTC plus the denormalized `day` date column.
- "Today" is partial: the calendar cell shows stats "so far" and pads the remainder of its bar with transparent space.
- Windows: **2 weeks (14), 1 month (30), 3 months (90)** ending today, or a custom start date + length picked in the period dialog. Window length is capped at 92 days everywhere.

### 4.5 AGP / percentile machinery

For patterns and reports, group a window's readings by time-of-day slot:

- **Hour-by-hour chart:** 48 × 30-minute slots. Per slot compute p0, p10, p25, p50, p75, p90, p100. Layers: full range (p0–p100), middle 80% (p10–p90), middle 50% (p25–p75), median tick.
- **AGP curve (report):** 96 × 15-minute slots, p5/p25/p50/p75/p95, drawn as smooth cubic-bezier bands + median line (`Charts::Agp`).
- One indexed SQL fetch per window: `SELECT measured_at, value_mgdl FROM glucose_readings WHERE day BETWEEN ? AND ?` (≤ ~26k rows for 90 days), sliced in Ruby. Quantile helper = linear interpolation.

### 4.6 Sensor wear

Detect the sensor interval per day as the median gap between consecutive readings (typically 5 min; some sensors 1 or 15). `expected_count = minutes_in_that_local_day / interval_min` — 1440, except the DST switch days' 1380/1500 and the days around a flight, anything from 0 up (`Diaberry::DayLength`, the timeline's `minutes`, §4.4); everything that divides by it survives a 0 — and `sensor_pct = min(100, readings * 100 / expected)`. Below 85% ⇒ show the "these numbers cover only part of the period" note; below 70% ⇒ report goal flag.

### 4.7 Time in automated

Best-effort, honest when unknown:

- `auto_pct` for a day = share of the day covered by `temp_basal` treatments with `automatic: true`, plus SMB events counting as automated markers. AID systems (Loop, AAPS, OpenAPS) emit continuous automated temp basals, so coverage ≈ time in closed loop.
- If a day has **no** automated treatments at all, `auto_pct` is `NULL` and every UI tile/row for "Time in automated" is **hidden** for windows where all days are NULL (MDI users never see a bogus 0%).

### 4.8 Carbohydrates, and what is still on board

**Whether carbs are counted at all.** Plenty of people with diabetes count carbohydrates and plenty never will, and the data already knows which. `users.count_carbs` is nullable, and the three states are not on/off/unset but *derived*, *pinned on*, *pinned off*:

- `NULL` — derive it: on if any carbs were recorded in the **last 14 days**, off otherwise. Summed from `day_stats.carbs_g`, never from raw treatments (§11.2), so it re-evaluates for free after every sync and needs no job of its own.
- `true` / `false` — the user touched the toggle, and from then on nothing changes it back. An interface that flips itself after you have told it otherwise is worse than one that guessed wrong.

`User#counts_carbs?` is the only thing the UI asks. There is no visible "automatic" state; automatic only picks the default. The effective value is part of the ETag on every screen that renders the rail (§11.6) — it can change without the `users` row changing.

**Insulin on board (IOB), carbs on board (COB).** **The loop's own numbers**, as it uploaded them to Nightscout's `devicestatus` collection and dosed on them at the time (§5.8). Diaberry stores them (§3.6b) and draws them; it never works them out for itself. There is no local formula and no fallback to one — a reconstruction from stored boluses cannot include the temp-basal deviation a closed loop delivers most of its insulin through, so it is structurally wrong for about a quarter of every day rather than approximately right.

What that buys, and what it costs:

- **The figures match what your pump app showed you**, because they are the same figures.
- **IOB goes below zero.** A loop that has been holding delivery back has given you *less* than your scheduled basal, and its net IOB says so — measured negative in 27% of samples on the instance in `NIGHTSCOUT-DATA.md` §4. The chart draws a zero line and puts insulin debt beneath it (§8.3.4).
- **Gaps are gaps.** Where the loop was off, or the phone out of range, the lane draws nothing rather than a straight line across the silence.
- **No loop, no lane.** Someone on injections has an empty `devicestatus`; so does any day before Diaberry was installed. The chart, its legend and the IOB/COB slots in the phone readout are simply not rendered — the same rule §4.7 uses for the "Time in automated" tile. An empty plot with a note in it would be worse.
- **History reaches back only as far as your server keeps.** `devicestatus` was retained about 28 days on the probed instance (`NIGHTSCOUT-DATA.md` §8). Diaberry keeps every sample it has ever fetched, so from install day onward the record is complete; only the first backfill is limited by what the server still holds (§5.4). Older days keep their glucose, boluses and basal and simply have no on-board lane.

It answers "how much was in me at 3pm on Tuesday", never "how much is in me now" — live IOB belongs to the AID system holding the insulin, and Diaberry is read-only and syncs four times a day.

**Whether COB is drawn at all** is the carbs preference above, not a question about the data. With it off the lane draws insulin alone and titles itself *Insulin on board*; the samples still carry `cob`, and nothing about the import changes. `day_stats.carbs_g` continues to count grams off **any treatment carrying them**, not off `kind: "carbs"` alone — most food is logged as a meal bolus with grams attached (§5.6).

**Carry-over.** The 00:00 point of a day's chart needs a neighbour, so the lane reads the tail of the day before as well — bounded to the fifteen minutes it would join across anyway (§8.3.4). Still one day's worth of rows on one index, so §11.2 holds.

### 4.9 Clock

`Clock` (`app/models/clock.rb`) is the **only** place a time of day becomes a string, the way `Glucose::Units` is for glucose (§4.1). In the browser, `controllers/clock.js` follows the same rules, and the two must agree to the character: the scrub bar and the hover cards sit beside text the server rendered. A system test pins the exact strings both write (`reading_a_day_test`, `reading_patterns_test`), because there is no JavaScript test runner to do it.

Nothing stored changes. Readings and treatments are UTC timestamps, schedule starts are `"HH:MM"` on a 24-hour clock (§8.11.3), and a time of day inside the app is a minute of the local day, 0–1440. Only what a person reads goes through `Clock`, and nothing ever parses its output back.

| Method | Writes | 12-hour | 24-hour |
|---|---|---|---|
| `Clock.time(minute)` | a minute of the local day | `"12:00 am"`, `"7:35 am"`, `"12:00 pm"`, `"11:59 pm"` | `"00:00"`, `"07:35"`, `"12:00"`, `"23:59"` |
| `Clock.hour(h)` | a whole hour, 0–24 | `"12 am"`, `"2 am"`, `"12 pm"`, `"5 pm"` | `"00:00"`, `"02:00"`, `"12:00"`, `"17:00"` |
| `Clock.span(from, to)` | a run of time (the adjustment pills, §8.3.5) | `"5:20 – 6:50 pm"`, `"10:30 pm – 12:30 am"` | `"17:20 – 18:50"`, `"22:30 – 00:30"` |
| `Clock.hour_pair(from, to)` | the two ends of "between X and Y" | `["2", "5 am"]`, `["11 am", "1 pm"]` | `["02:00", "05:00"]` |
| `Clock.hour_labels` | the daily charts' axis, every three hours | `"12 am"`, `"3 am"` … `"9 pm"` | `"00:00"`, `"03:00"` … `"21:00"` |
| `Clock.guess(timezone)` | which clock a new account is offered first | anything else, nil included | a zone beginning `Europe/` |

The rules, written once:

- **12-hour**: no leading zero on the hour, minutes always two digits, a space, then `am` or `pm` in lowercase, **never dotted** — a full stop would end a Patterns sentence (§9).
- **The meridiem said once.** `span` and `hour_pair` print it only on the second end when both ends share it: "between 2 and 5 am", but "between 11 am and 1 pm".
- **The end of the day.** A minute is taken modulo 1440, except exactly 1440, which is the end of *this* day rather than the start of the next — a part of the day that runs to midnight ends there. In 12-hour that is `"12:00 am"` (and hour 24 is `"12 am"`): midnight closing a window is the midnight the next one starts from. In 24-hour it is **`"24:00"`** — the end of the Evening tile (`"18:00 – 24:00"`), a Patterns window that runs to midnight, the hour-by-hour chart's last slot — and only there; every other midnight is `"00:00"`.
- **24-hour**: `"07:05"`, always padded — a whole hour too (`"07:00"`, never `"7"`) — never a meridiem, and never shared across a range.

**The setting.** `users.clock` is `12h` or `24h` (§3.1), and `Current.clock` reads it; with no account (a job, a `Patterns::Preview` built without `Current.user`) it is `12h`. Every method defaults to `format: Current.clock`, so a caller passes nothing. It is asked once, on the onboarding units screen, with a guess already pressed (§8.1), and changed in Profile (§8.8). The chart controllers get it as a Stimulus value (`data-chart-scrub-clock-value`, `data-hour-tooltip-clock-value`), never by asking. **Switching it turns every page's etag over**, because each key already carries `users.updated_at` (§11.6); a test flips it and expects a 200, not a 304, on the diary, the daily view and Patterns. Reports follow it too, printed ones included: the clinic reads times the way the patient does.

**What does not follow it.** The **CSV export** stays `HH:MM` 24-hour in every file of the zip (§8.8), because spreadsheets and other tools parse it. The **Beacon doors** (§5.10, §5.11) are ISO timestamps, and `status.json`'s `timeFormat` stays `24`: nothing measured shows a follower reading it (`BEACON-DATA.md`), and a follower prints times in its own format anyway. **Text already saved keeps the format it was saved in** — a question added from Patterns (`questions.text`), a report's frozen question list, an experiment title written from a Therapy change — exactly as it already keeps the glucose unit it was written in. After a switch, a Patterns card whose ask carries a time offers *Ask about this* again once, because `Question.add_unless_present` compares exact text; that is accepted, not normalised away.

Words stay words. "Between midnight and six" and the other parts of the day in `Insights::Words::SPAN` are spoken English, not clock readouts, and do not go through `Clock` (§9's language law).

**`Clock.moment(at, now:, zone:)` is the one date `Clock` writes.** The red loop light (§7.2) says when the source last spoke, and after a quiet night a time with no day reads as this afternoon. So a moment on `now`'s own day in `zone` is the time alone, an earlier day this year is *"22 Sep, 14:02"*, and an earlier year *"22 Sep 2025, 14:02"*. It is an exception made for that sentence; dates everywhere else are not a clock's business and do not go through it.

---

## 5. Nightscout integration

### 5.1 `Nightscout::Client`

One PORO wrapping `Net::HTTP` with: base URL, auth, 15 s timeouts, JSON parsing, and typed errors (`Nightscout::Unauthorized`, `Nightscout::Unreachable`, `Nightscout::BadResponse`).

Endpoints used (Nightscout API v1 — universally supported, including old Heroku-era instances):

| Purpose | Request |
|---|---|
| Connection test | `GET /api/v1/status.json` |
| Glucose entries | `GET /api/v1/entries/sgv.json?find[date][$gte]=<ms>&find[date][$lt]=<ms>&count=1000` — fields `_id, date (epoch ms), sgv, direction, device` |
| Treatments | `GET /api/v1/treatments.json?find[created_at][$gte]=<iso>&find[created_at][$lt]=<iso>&count=1000` |
| Loop status | `GET /api/v1/devicestatus.json?find[created_at][$gte]=<iso Z>&find[created_at][$lt]=<iso Z>&count=1000` — always windowed, never bulk (§5.8) |
| Basal schedule | `GET /api/v1/profile.json` |

### 5.2 Auth — support both Nightscout schemes

- **API secret** (classic): send header `api-secret: SHA1_hex(secret)`.
- **Token** (roles/access tokens): append `?token=<value>`.
- Detection at connect time: if the entered secret looks like a token (`name-hexdigits` shape) try token auth first, else api-secret; on 401, try the other; persist whichever worked as `auth_kind`.

### 5.2b Which Nightscout is it?

"Nightscout" is not one server. Alongside `cgm-remote-monitor` (Node, the
original) there is **Nocturne** (.NET, `/api/v3/version` → `name:
"Nocturne.API"`), and instances of both are in the wild. They answer the same
URLs and disagree on things that matter:

| | cgm-remote-monitor | Nocturne (observed) |
|---|---|---|
| `find[date]` / `find[created_at]` on entries & treatments | honoured | **ignored — returns newest, with a 200** |
| `find[created_at]` on devicestatus | honoured | honoured, but **only** with `Z`-suffixed ISO |
| large `count` | honoured | honoured, returns the whole collection |
| token shape | `subject-1a2b3c4d5e6f7a8b` | `noc_<random>` |
| extra entry fields | — | `mgdl`, `mmol`, `isValid`, `utcOffset` |

**Nothing in `Nightscout::*` branches on which server it is talking to**, and a
test enforces that. Every difference is either absorbed by the capability probe
(§5.3) or is additive in a document, where the mapper simply ignores what it does
not need. Field-level evidence lives in `NIGHTSCOUT-DATA.md`.

### 5.3 Connect-time probe (onboarding & profile "Connect")

1. `status.json` — verifies URL + auth. Failure → inline error ("That address didn't answer" / "Nightscout said the secret is wrong"), user can retry or go back.
2. Fetch 1 newest entry. **Zero entries ever** → set `empty_source: true`; onboarding still completes but the diary shows the empty-state popup: *"There are no readings here yet. Come back after 14 days."* (§8.2.7).
3. Store connection, enqueue `BackfillJob`.

The probe's four requests are cached on `nightscout_connections.capabilities`; changing the URL or the secret clears them, so reconnecting is what re-probes. There is no scheduled re-probe — the answers are properties of the server, not of the day.

### 5.4 Backfill (initial import)

`Nightscout::Backfill` walks **backwards from now in 7-day windows** until it has covered 14 days, requesting entries (paged by 1000 within each window), treatments and `devicestatus` (§5.8) per window, `upsert_all`-ing as it goes and recomputing `day_stats` per completed window.

- **How far back is a parameter**, `target_days:`, defaulting to `TARGET_DAYS = 14`. Two weeks is what the diary needs to be worth opening and it arrives in a couple of minutes rather than an afternoon; anything older is history and history can follow behind. `BackfillJob.perform_later(target_days:)` passes it through, so a history import — Default's import step or Sidecar's connect step (§8.1 items 6 and 8) — can ask for three months or for `EVERYTHING = 3650` — ten years, past any CGM history there is, and bounded rather than open-ended. The progress panel counts up without a total once the target is `EVERYTHING`, because there is no total to count towards.
- **`forget_after_import`** (§3.3): when the walk finishes, `finalize` destroys the connection row if the column is set. This is the Default-mode history import, which borrows an address and a secret for one walk and hands them back. A *failed* walk keeps the row, because that row is what the person edits to try again.
- If a window returns zero entries **and** we already have some data, allow up to 3 consecutive empty windows (sensor gaps) before stopping early — "get the maximum available" when less than the target exists.
- **`devicestatus` does not count towards that.** It is typically retained about a month, so every window past that answers empty in one request — a statement about the server's retention, not about whether the day had data. The early stop stays a question about readings and treatments alone.
- **An instance that ignores date filters** (§5.2b) has no window to be asked for, so `Importer` fetches one page of the newest documents and slices every window out of it in Ruby. **How large that page is is decided by the window, not by the caller** — backfill and sync call the same `import_entries(from:, to:)`: the first fetch asks for a page sized to the window, which is a sync-sized page (1,500 entries / 500 treatments, five days at ordinary spacings) for anything reaching back more than an hour and a poll-sized one (100 / 60) for the five-minute poll's fifteen minutes (§5.5); only a window reaching further back than that page did falls through to one bulk page (30,000 / 20,000), which every later window then reuses. A page that comes back **shorter than the `count` asked for** is the collection saying it has nothing older (`NIGHTSCOUT-DATA.md` §2, §8) and is never re-fetched larger. There is no third size. The point is that a routine sync costs what its window costs — a few hundred KB rather than the whole collection — while a backfill still reaches everything in two requests per collection.
- Progress: the job updates `connection.last_synced_at` and a progress counter in Solid Cache; the post-onboarding screen shows "Bringing your history across." with N of target days via Turbo polling (every 3 s, `refresh`-meta or a small Stimulus poller), landing on the diary when done.
- Runs at low queue priority, sequential requests with a 200 ms pause between pages — deliberately gentle on both servers.

### 5.5 Incremental sync — a fast poll and a deep sweep

`SyncNightscoutJob` runs at **two depths**, from two entries in Solid Queue's `config/recurring.yml`, plus a manual "Refresh now" button in Profile. `Nightscout::Sync::EVERY` (5 minutes) and `SWEEP_EVERY` (6 hours) are the same two numbers where Ruby needs them — the loop light's Sidecar thresholds (§7.2) and the copy that tells a person the cadence — and a test fails if a constant, its schedule entry and that copy drift apart.

**The fast poll**, every five minutes, is what makes Sidecar feel like Default:

1. Fetch entries, treatments and `devicestatus` (§5.8) since `last_synced_at - 15.minutes`. Fifteen minutes is enough for a document that arrived a moment late and no more: at this cadence a six-hour overlap would re-read and re-upsert the same window some seventy times over, which is the one thing a poll this frequent must not do.
2. **No `profile.json`.** A basal profile moves when a person edits one, a few times a year; the sweep refreshing it four times a day is plenty, and the poll asking too would be 288 requests a day for a document that did not change.
3. Recompute `day_stats` for the day touched — in practice today, ≤ ~300 rows plucked into pure-Ruby stats. On-board samples touch none: no aggregate reads them.
4. Update `status/last_synced_at/last_checked_at/consecutive_failures/last_error` (§3.3). Failures never raise to the user — the Profile page shows the connection status dot + message, and the diary keeps serving cached data.

**The chase.** A sensor reads every five minutes at its own fixed offset, and the poll runs every five minutes at the server's — so the gap between "the reading landed in Nightscout" and "Diaberry looked" is a **constant**, not a random one. Unlucky by forty seconds means every reading is fetched nearly five minutes old and shown at five to nine minutes, for as long as the sensor keeps its rhythm (the maintainer watched a real Sidecar sit at *"9 min ago"* for days). `Nightscout::Chase` breaks the phase lock without touching the cron: a successful run that landed a **new** reading books one more fast sync (`SyncNightscoutJob.set(wait_until:).perform_later("chase")`) for `newest measured_at + EVERY + SLACK` (45 s: Bluetooth, the loop's own run, the upload) — and never sooner than a minute from now, because a reading that only reached Nightscout late says the next one will too. A chase that finds nothing new retries `RETRY_AFTER` (1 min) later, `RETRIES` (2) times, then stands down; the cron is nearer than a third retry and is what catches a sensor that skipped a reading, so the chase never has to. Its only state is one marker in the cache (`nightscout:chase`: when the pending chase is due, empty looks in a row, the newest reading last seen), which is what stops the cron and a chase both booking one for the same reading; a lost marker costs at most one duplicate chase, which the job's semaphore serialises. A **failed** run books nothing — the backoff owns an instance that is not answering — and neither does a run that found no readings at all. With the retries and the cron removed the chase *is* the poll it sits on top of, and that is the design: the worst case is the old behaviour, never worse. Steady state is two runs per five minutes (the cron's, then the chase's forty-five seconds after the reading) and a reading on the diary within about a minute of reaching Nightscout; a phone that uploads slower than the slack costs one retry a cycle rather than a miss.

**The deep sweep**, every six hours, is the run this job used to be: the same steps with `OVERLAP = 6.hours` and `profile.json` included. It is what catches a phone that was offline all evening and uploaded it all at once, and it is why the poll can afford to look at so little. It also **ignores the backoff**, so an instance that came back overnight is noticed by the next sweep even when the poll had given up on it.

**A first run has no previous sync to overlap from**, so there is no short window to be fast about: both depths reach back `FIRST_RUN_REACH` (2 days) plus the six-hour overlap.

**Backoff on failure.** Three consecutive failed checks stand the *fast* poll down to one attempt per 30 minutes (`SyncNightscoutJob::BACKOFF_AFTER`, `BACKOFF_FOR`); the first successful check resets the count and the poll snaps back to five minutes. Standing down costs one SELECT. A **crash** — a locked database, a killed process — is not counted: the job's own retry owns that case, and backing off for something on this side of the wire would punish the instance for our fault. **"Refresh now" bypasses and resets it**, and asks for a *deep* run: a person pressing it means "go and get everything I might have missed". So does saving a repaired address or secret (§5.3), which may have been wrong for days.

**Keeping the poll cheap on filter-ignoring instances.** Against a server that ignores date filters (§5.2b) every run fetches a newest-N page whole, and at the sync-sized page that is ~400 KB × 288 runs a day of identical documents — the one real cost trap. So the **first rung of the page ladder is chosen by the window** (§5.4): a window reaching back no further than an hour asks for `FAST_ENTRIES` (100) / `FAST_TREATMENTS` (60) — a fifteen-minute overlap holds ≤ 20 readings even on a one-minute sensor, and a handful of treatments at the ~114/day observed live — and anything reaching further back takes the sync-sized page as before. Both still grow to the bulk page if the window turns out not to be covered; a short page still means "end of collection". `devicestatus` is filtered on every server, and a twenty-minute window is ~8 documents.

```yaml
# config/recurring.yml
production:
  nightscout_sync:            # the fast poll
    class: SyncNightscoutJob
    schedule: every 5 minutes
  nightscout_sweep:           # the deep sweep
    class: SyncNightscoutJob
    args: [ deep ]
    schedule: every 6 hours
```

**The schedule runs on the server's clock.** Fugit reads `every 5 minutes` as `*/5 * * * *` and `every 6 hours` as `0 */6 * * *`, which on a typical VPS means the sweep lands at 00/06/12/18 UTC — not the user's local times, since the timezone lives in the database rather than in this file. An operator who wants a different cadence, or fixed local sweeps, can put a zoned cron string here instead: `schedule: "0 6,12,18,0 * * * Europe/Oslo"`.

**What it costs.** Per fast run against a filtering instance: 3 GETs (~5–60 KB), ~10 documents mapped, ~10 idempotent upserts, one `DayStat.recompute`. Per day: ~864 requests for the cron, about as many again for the chase, plus 4 sweeps — still less than one follower app already does to a Nightscout, and it costs that little only because the unfiltered path stopped fetching the whole collection per run (§5.4). Nothing is retained between runs but the chase's one cache marker; the no-op paths (backoff gate, backfill running) are one SELECT each.

### 5.6 Field mapping — treatments

| Nightscout `eventType` | `kind` | notes |
|---|---|---|
| `Meal Bolus`, `Bolus`, `Correction Bolus`, `Snack Bolus`, `Combo Bolus` | `bolus` | `insulin`, `carbs`; label from eventType |
| `SMB` or `Bolus` with `automatic: true` / `isSMB` | `smb` | `automatic: true` |
| `Temp Basal` | `temp_basal` | `rate` (from `rate` or `absolute`), `duration_min`; `automatic: true` when `enteredBy` matches `/openaps|loop|aaps|Trio/i` |
| `Carb Correction` | `carbs` | grams only |
| `Temporary Target` | `temp_target` | Trio and AndroidAPS. `target_low`/`target_high` from `targetBottom`/`targetTop`; `label` from `notes` (Trio's preset name) or `reason` (AAPS's six fixed reasons), else `"Temp Target"` |
| `Exercise` | `override` | Trio's "Adjustment". `label` from `notes`, else `"Custom Override"`. **Nothing else travels** — no percentage, no target, even when the preset sets both. `duration >= 43200` (thirty days) is Trio's way of saying no end time: `indefinite: true`, `duration_min: nil` |
| `Temporary Override` | `override` | Loop's presets, the rich one. `label` from `reason` (`"🌙 Sleep"` — the emoji is part of the name); `percentage` from `insulinNeedsScaleFactor × 100`; `target_low`/`target_high` from `correctionRange`. `durationType: "indefinite"` **or** an absent `duration` → `indefinite: true` |
| `Site Change`, `Insulin Change` | `site_change` | What the person changed about the pump. `Insulin Change` is Nightscout's older name for the same event and means the same thing; both keep the `eventType` they arrived with as `label`. No insulin, no carbs, no duration |
| `Sensor Start`, `Sensor Change`, `Sensor Insert` | `sensor_start` | The same event under three names, one per app's habit. `label` is what arrived |
| `Profile Switch` | `profile_switch` **or** `other` | AndroidAPS only, and an adjustment only when it changes something: `duration > 0 \|\| percentage != 100 \|\| timeshift != 0`. `label` from `profile` (the customised name, `Weekend(120%,1h)`); `timeshift` arrives in **milliseconds** beside a `duration` in minutes and is stored as `timeshift_min`. `duration == 0` → `indefinite: true`. A switch that changes nothing is a settings change, not an adjustment, and stays `other` |
| `Note` carrying `originalProfileName` | `other` | AndroidAPS's "effective profile switch" — one per profile the pump accepted. It is the echo of a switch, not something the user typed, so it must never read as a `note` and is drawn nowhere |
| `OpenAPS Offline` | `other` | AndroidAPS's running modes (pump disconnected, suspended, open loop, LGS). Out of scope for the lane: a fact about the pump, not an instruction to the loop |
| anything else with insulin | `bolus` | defensive |
| anything else | `other` | kept in `raw`, ignored by UI |

Entries with no `sgv` (calibrations, `mbg`) are skipped. **A treatment carrying `isValid: false` is not stored at all** — AndroidAPS marks a record invalid rather than deleting it on some paths, and a row nobody should draw is better absent than filed. Both doors still echo the document they were handed, so the client is none the wiser and Loop's same-length-echo rule holds.

**The adjustment kinds are read off `eventType` alone, never off who uploaded it.** Trio is not reliably identifiable from `enteredBy`, an `Exercise` relayed through someone else's Nightscout in Sidecar mode carries whatever that server put there, and the fields are what tell the three apps apart anyway. All targets on the wire are mg/dL from all three apps; a target below **30** cannot be — it is under the floor both sensors report — so it is read as mmol/L and converted (Trio has a path that could send the other unit, `BEACON-DATA.md` Trio item 5).

Because `label` on these three kinds holds a display name rather than the eventType, `Beacon::Query`'s `find[eventType]` filter matches `COALESCE(json_extract(raw, '$.eventType'), label)` — the document first, `label` only for rows imported before `raw` was kept, where the two were the same thing.

**Identity — the one rule for both doors.** `source_uid` is what makes a document arriving twice one row: during a mode switch (§5.9) the same reading and the same dose come in through Nightscout *and* through the write door, and Trio and Loop both re-post their own documents. So the key is derived in `Nightscout::Mapper` **from client-stable fields only**, never from Nightscout's minted `_id` — the same document carries a different `_id` on each path.

| Collection | `source_uid` | Mirrors |
|---|---|---|
| entries | `"sgv-{measured_at.to_i}"`, always. `_id`, `id` and `identifier` are ignored for keying | Nightscout's `{sysTime, type}`; we store only `sgv`, and a CGM does not emit two readings in one second |
| treatments | `identifier` → `syncIdentifier` → `"tr-{occurred_at ms}-{eventType.parameterize}"` | Nightscout's `identifier` → `{created_at, eventType}`, plus Loop's `syncIdentifier` so a carb edit that moves `created_at` still finds its row |
| devicestatus | `_id` → `identifier` → `"ds-{recorded_at ms}"` | `insertMany` |
| profile | `_id` → `"profile-{store name}"` | `insertMany` |

`Mapper.normalize_client_id!` is Nightscout's own `normalizeTreatmentId`: an `_id` that is **not** a 24-character hex ObjectId was minted by the client, so it moves to `identifier` and the `_id` slot is left for the server. Trio's `id` is a different field and is **not** promoted — Nightscout does not promote it either, so both paths fall through to the time and the event type and land on the same key. Trio's `find[id][$eq]` deletes resolve through `json_extract(raw, '$.id')` instead.

Rows imported before this rule are keyed on Nightscout's `_id`. `Diaberry::Rekey` (run once by a migration, repeatable as `bin/rails diaberry:rekey`) rewrites them in batches of 5,000; where two rows collapse onto one key it keeps the treatment whose document carries an `identifier`, else the lower `id`. It is idempotent, and `day_stats` need no recompute — the keys change, the values do not.

Every adjustment the diary already holds is filed as `kind: "other"` with the whole document in `raw`, because until this release there was no kind for it. `Diaberry::ReclassifyAdjustments` (run once by a migration, repeatable as `bin/rails diaberry:reclassify_adjustments`) reads those documents again in batches of 5,000 and writes back the kind and the five adjustment columns — **never the time, the key or the document**. It reads only `kind: "other"` rows, so nothing that already means something can be turned into something else, and it writes only rows the mapper now reads as one of the three adjustment kinds, so an ordinary sensor-start note is left byte-identical. It is idempotent: after one pass those rows are no longer `other`, and a second run changes nothing. `day_stats` need no recompute — nothing in them reads these kinds, and a test asserts the same day summarises to the same numbers before and after.

### 5.7 Building the basal series for a day (for charts + `basal_units`)

1. Start from the active `basal_profiles.schedule` → step function over the day.
2. Overlay `temp_basal` treatments (their `rate` for `duration_min`).
3. Result: ordered segments `[{start_min, len_min, rate}]`. `basal_units = Σ rate × len/60`. Implemented in `Charts::BasalPath.segments_for(day)`; also used by `DayStat.recompute`.

### 5.8 Field mapping — `devicestatus`

Where the on-board numbers come from (§3.6b, §4.8). Field-level evidence in `NIGHTSCOUT-DATA.md` §4; the shapes below are graded by how they were established.

| Column | Paths tried, first non-nil wins | Evidence |
|---|---|---|
| `sampled_at` | `created_at` → `mills` → `date` | verified |
| `iob` | `openaps.iob.iob` → `loop.iob.iob` | openaps verified against a live Trio; the Loop (iOS) shape read from its documented upload format, **not probed** |
| `basal_iob` | `openaps.iob.basaliob` | verified |
| `bolus_iob` | `openaps.iob.bolusiob` | verified |
| `cob` | `openaps.suggested.COB` → `openaps.enacted.COB` → `openaps.cob` → `loop.cob.cob` | openaps verified; loop **not probed** |
| `device` | `device` | verified — stored, deliberately never shown (naming the loop on screen buys nothing) |

**`iob.iob`, not `suggested.IOB` or `enacted.IOB`.** Those two disagree with each other in 43% of documents, because they are decisions taken at two different moments — what the algorithm proposed and what it did. `iob.iob` is the *state*, which is what a retrospective chart should show.

**Documents with no readable IOB are skipped, not stored as zero.** A pump reporting its reservoir, or an uploader reporting its battery, is not a statement that no insulin is on board. `cob` may legitimately be nil where `iob` is present.

**Defensively, `openaps.iob` may arrive as an array** (index 0 = now) on some OpenAPS rigs. Not probed; cheap to tolerate, and tested.

**Deduplication is on `_id`** (→ `identifier` → a synthetic `ds-<epoch ms>`), never on the timestamp: the loop uploads two documents per cycle a few seconds apart and identical timestamps carrying distinct `_id`s have been observed.

**No `raw` is stored** — see §3.6b for the arithmetic.

**Always paged with a date filter, never through the bulk path**, whatever `Nightscout::Capabilities` concluded about entries and treatments. Three reasons:

1. One page of 1000 devicestatus documents is 3–5 MB. A 28-day bulk pull would be ~60 MB and would trip `Client::MAX_BODY_BYTES`.
2. An unfiltered request to cgm-remote-monitor is **silently capped at the last four days**, whatever `count` says (`NIGHTSCOUT-DATA.md` §9). The `$gte` is what keeps that from happening.
3. Both servers honour this filter — the only collection where that is true of both — so there is nothing to probe. The result is still sliced to `[from, to)` in Ruby, so a server that did ignore it cannot import its newest page into every window.

**The ISO bound must end in `Z`.** Nocturne ignores a `+00:00` offset and answers with the newest 1000 documents and a 200 that looks like success. `Client#iso` is `time.utc.iso8601`, which produces `Z` and satisfies both servers — do not "improve" it.

**Paging overlaps by one second.** `fetch_paged` asks the next page for `$lt oldest + 1s` rather than `$lt oldest`, so documents sharing the boundary second with the oldest one on a page are not cut off by `count`. The re-fetched documents are deduped by `_id` before the upsert. Progress is judged on the oldest document seen rather than on the cursor, since with an overlap the cursor deliberately sits above it.

**Failure here is not a sync failure.** An instance with the collection disabled answers 404; an MDI user's has nothing to give. `import_on_board` logs and returns 0, the way `import_basal_profiles` does, and the sync that already imported readings still ends `ok`. The failure is deliberately **not** cached in `capabilities` — a poll's window is ~8 documents, cheap enough to ask for every five minutes, and a transient error must not switch the feature off for good.

### 5.9 Switching modes

`users.source_mode` (§3.1) decides which door the readings arrive through, and `Beacon::ModeSwitch` is the only thing that changes it. Both directions are one tap from the Manage panel (§8.8 item 4), and **neither direction throws anything away**.

**Sidecar → Default.** `to_default!` mints a claimed `upload_credential` if there is not one already, and returns the plaintext so the panel can show it once; if a password already exists it returns nil, because it was shown when it was minted and the server cannot produce it again (§6.6) — and if that row is still pending from the wizard, it is claimed here, since the phone already holds it. The `nightscout_connections` row is **kept, reading**: the AID has not uploaded yet, and a gap in the diary is the one thing a handover must not produce. The panel says *"Waiting for your first upload…"* while that is true.

**The overlap.** The first accepted write calls `Beacon::ModeSwitch.first_upload_arrived!`, which sets `read_until = 7.days.from_now` — once, so a loop uploading every five minutes cannot push the deadline out forever. For those seven days both sources run: the AID writes to Diaberry and the poll still reads Nightscout, in case anything *else* still uploads there (a second CGM uploader, a bridge, a pump sharing service). The panel says so in one sentence and offers **Stop reading now** (`stop_reading!`, which sets `read_until` to now) for someone who is already sure.

**The end of the overlap.** `SyncNightscoutJob` destroys the connection once `read_until` has passed — before the run when the deadline is already gone, so no fetch is made for a source nothing needs, and again after the run, because a deadline can pass mid-run and the last sync before it ends is the one that matters. `NightscoutConnection#reading?` is the question both places ask. After that the address and the secret are no longer in Diaberry, which is what re-entering them means if the person ever goes back.

**Default → Sidecar.** `to_sidecar!` flips the mode and nothing else. The `upload_credentials` row stays (the write door refuses uploads in Sidecar with 401, §5.10) and the `shares` rows stay listed but are not served (§5.11), so trying the other mode and changing your mind costs nothing. A person coming back this way re-enters a Nightscout address and secret, because the previous overlap deleted them.

### 5.10 The write door — `/api/v1/*`

In Default mode Diaberry **is** the Nightscout the AID is configured with, so this speaks Nightscout's dialect exactly. `Beacon::WriteDoorController < Beacon::DoorController` (an `ActionController::API`: no session, no CSRF, no layout, no `Authentication` concern) owns every `/api/v1/*` route, at the origin root — both clients discard any site path and build URLs from scheme, host and port. What the two clients actually send is evidenced in `BEACON-DATA.md`, the way §5 is evidenced by `NIGHTSCOUT-DATA.md`.

**Auth on every request, GETs included.** `api-secret` (the SHA-1 or SHA-512 hex of the password, §6.6) or `?secret=`, verified by `UploadCredential.authenticate`. Anything else is `401 {"status":401,"message":"Unauthorized","description":"Invalid/Missing"}` — **with one exception, §5.14**: a valid share token offered as `?token=` reads here, and only reads. In **Sidecar the door is shut, not absent** — every request 401s, because an app still pointed here after a switch back should be told its password is no good rather than left believing its readings are landing. While `User.none?` a **pending** credential authenticates (§3.13), so the AID can be uploading before the wizard finishes. Once a **Default** account exists, a credential still pending is **claimed on its first request** rather than refused: it is the key the connect step handed the phone, and `Onboarding::Completion` would have claimed whichever row it found — the door makes the same decision where it was missing. In Sidecar it is refused like everything else, and stays pending. A password offered and not matched stamps `last_refused_at` (§3.13).

**Two shapes the clients demand, and neither gets to be almost right:**
- **Loop treats a POST as failed unless the answer is a JSON array of the same length, in the same order, each element carrying a string `_id`** — 201 and 204 are failures, and it re-sends the whole batch on the next trigger until it gets one (`NightscoutKit`'s `postToNS`, which also tolerates a missing `_id` by recording `"NA"`). So every write echoes the documents it was handed, whether or not there was a row to put them in: an `mbg` fingerstick is not a sensor reading and is still answered for.
- **NightscoutKit writes profiles to `/api/v1/profile` and reads them from `/api/v1/profiles`**, so both doors serve both spellings of that one collection. Loop, LoopFollow and LoopCaregiver are all built on that kit and all read the plural path.
- **`/api/v2/notifications/loop` is answered `404`, by decision.** It is how Loop asks a Nightscout to relay a remote command — an override, a bolus, carbs — to another device. Diaberry relays nothing and initiates nothing (§14), and a JSON 404 tells the app the feature is absent rather than broken.
- **Trio needs exactly 200 from a profile POST** and reads nothing else.

`Beacon::Intake` does the work, one instance per request, all writes in one transaction: a hundred entries is one upload as far as the client is concerned, and half of it landing is worse than none. Every accepted write ends with `DayStat.recompute` for the touched days, `UploadCredential#saw_upload!`, and `Beacon::ModeSwitch.first_upload_arrived!` (§5.9).

**Deletes are never a mass delete.** `DELETE /treatments/:id` resolves by `source_uid`; `find[id][$eq]` resolves through `json_extract(raw, '$.id')` (Trio's own `id`, §5.6); `find[created_at][$eq]` by instant; a query we do not recognise removes **nothing**, because the alternative is an unrecognised filter emptying the diary.

**Limits.** Bodies over **2 MB** → 413. `rate_limit` 300/minute per address. A wrong secret costs the address that sent it: **ten failures in a minute** and it is refused for a minute (`Beacon::FailureCounter`) — Nightscout's own answer is five seconds of sleep per failure, which spends a server thread on the attacker's behalf. Every response is `Cache-Control: no-store`, and JSON whatever `Accept` says. Anything else under `/api/v1` is `404 {"status":404,"message":"Not Found"}`, never an HTML page.

> The action behind `/api/v1/status` is called `site_status`. `ActionController::Metal` already defines `status`, so Rails excludes it from `action_methods` and would never dispatch to it.

### 5.11 The read door — `/b/:token/api/v1/*`

Default mode only. `Beacon::ReadDoorController` shares `Beacon::ServesCollections` with the write door, because a follower app cannot tell which one it is talking to and must not have to.

**The path is the credential.** `Share.authenticate(token)` — digest lookup, constant-time compare, then `servable?` (§3.15). `Beacon::TokenToQuery` (§6.6) has already moved the token into the query string before routing, so nothing logs it. `api-secret`, `?token=`, `?secret=` and `Authorization` are **ignored, never rejected** — a follower app sends whatever its settings screen collected, and refusing it would be a support problem for no gain.

**The handshake comes first.** A real follower app will not touch `/api/v1` until `/api/v2/authorization/request/<token>` has answered (§5.13). That is one route out of `/api/v2` and not the version as a whole; everything else under `/api/v2` is still `404`. Four `/api/v3` routes are served here as well (§5.15), because two of the three tested follower apps speak v3 and one speaks nothing else.

> **Known limitation, 2026-08-30.** Zukka also polls `/socket.io/` **at the
> origin root with the path stripped** — sixty-three times in twenty seconds.
> Diaberry has no real-time channel and the stripped path means one could not
> be scoped per share anyway: the token is simply not in that URL. Whether
> answering the handshake alone is enough for such an app is **unverified** —
> it has not been tried against a phone since. See `BEACON-DATA.md`.

**Every refusal is `404`.** A removed share, a dormant one, a device that never connected, an owner in Sidecar, and a token that never existed are all the same answer, so nothing here can be used to find out which tokens are real. Failures feed the same counter as the write door's. Only `GET` and `HEAD`; a known collection asked with the wrong verb is `405`, an unknown path is `404`. `rate_limit` 120/minute **per share** rather than per address, so a household behind one router cannot lock each other out.

**Read only, and only what the loop itself produced.** Diaberry's own half — the diary's tags, the day notes, the questions for a clinic visit — is not served, and there is no route that could serve it. That is the promise the invite page makes, kept by there being nothing to serve rather than by a filter someone could get wrong.

Each accepted request calls `share.fetched!` (`first_fetched_at` once, `last_fetched_at` throttled to once a minute). Headers: `Cache-Control: no-store`, `Referrer-Policy: no-referrer`, `X-Robots-Tag: noindex`.

**`Beacon::Query`** parses what the clients actually send and **ignores the rest rather than erroring**: `count` (default per collection, max 1000, `0` → default; treatments answer 1000 once any `find[]` is present, as Nightscout does), `find[<date field>][$gte|$gt|$lte|$lt]` in epoch ms or ISO 8601 (a `+` that arrived as a space is repaired; unparseable is ignored), `find[type]`, `find[eventType]`, `find[carbs|insulin|duration][$exists]=true`, and the `$eq` forms the clients delete with — including inside `find[$or][n]`, which is the shape Trio sends. **Everything is capped to the last 7 days** (`DEPTH`), whatever is asked for: a follower shows the last few hours, the ring buffer holds two, and an unbounded query against five years of readings is the one request that could take this server down (§11.2). Profiles are not capped — a handful of rows.

### 5.12 Serializers

`Beacon::Serializers::{Entries,Treatments,Devicestatus,Profile,Status,Authorization,V3,V3Write}` — the mirror image of `Nightscout::Mapper`, beside it in `app/models/`. Shapes exactly as Nightscout serves them; plain Ruby hashes and `render json:`, no Jbuilder, no serializer gem.

- **Entries**: `_id` (the `source_uid`), `type`, `sgv`, `date` (ms), `dateString`/`sysTime` (ISO with milliseconds, `Z`), `mills`, `utcOffset: 0`, and `direction`/`device` **omitted rather than null** when absent, because a follower that sees the key expects an arrow behind it. `sgv` is mg/dL by definition — Nightscout's own unit for the field — so nothing here goes through `Glucose::Units`.
- **Treatments**: the client's document **verbatim**, then `_id`, `created_at` normalised to UTC ms, `carbs` and `insulin` always present (null when absent, as Nightscout serves them), `utcOffset` 0 unless the client sent one. Verbatim because a treatment carries notes, a bolus calculator's working, an override's target — fields Diaberry has no column for, and a round trip through us should not lose what a round trip through Nightscout keeps.
- **Devicestatus** and **Profile**: the stored document, untouched.
- **Status** (§4.6 of the plan): `units` in Nightscout's spellings (`"mmol"` / `"mg/dl"`), thresholds as mg/dL integers, and **every alarm flag false** — alarms belong to the follower's app, which is the same promise the invite page makes to the person receiving the link.
- **Authorization** (§5.13): `token`, `sub`, `permissionGroups`, `iat`, `exp` — Nightscout's five keys, in seconds, `permissionGroups` a list of lists.
- **V3** (§5.15): the same documents inside `{"status", "result"}`, with `identifier`, `srvModified`, `srvCreated` and `mills` added — and `units` never added to an entry. One keyword, `stamped:`, swaps `srvModified`/`srvCreated` for the row's own `updated_at`/`created_at`, which is what a delta sync's checkpoint is built from (§5.16) and what the read door never asks for.
- **V3Write** (§5.16): the documents only the root v3 door serves — the `status` gate with its six `"crud"` permissions, `lastModified`, and the two **bare** create answers. Bare because AAPS parses a create straight into `CreateUpdateResponse`; an envelope leaves `identifier` null and the record uploads for ever.

### 5.13 The handshake — `/api/v2/authorization/request/:token`

Answered on **both** doors, and the reason it exists is not tidiness. A real follower app asks for this before it asks for anything else and **never falls back to `/api/v1`**: in seventy-eight requests Zukka asked for this fifteen times and for `entries.json` not once (`BEACON-DATA.md`). A `404` here ends the conversation, so the whole read door was unreachable for a shape of client that has to be supported. This is one route, not the rest of `/api/v2`.

The body is Nightscout's, key for key, read out of `cgm-remote-monitor`'s `lib/authorization/{index,endpoints}.js` rather than guessed:

```json
{ "token": "…", "sub": "…", "permissionGroups": [["*:*:read"]], "iat": 1756…, "exp": 1756… }
```

- **Read door.** `sub` is the share's name, `permissionGroups` is Nightscout's own `readable` role, and `token` is the share token — the credential the app already holds, handed back rather than a new one minted. **The token in the last path segment is ignored**, because the path was already resolved through `Share.authenticate` before the action ran and what the app put in its token field is whatever its settings screen collected — the same reason §5.11 ignores `api-secret`, `?token=` and `Authorization`. A wrong *address* is still `404`, like every other refusal. Each answer counts as a fetch (§3.15), so connecting is what flips a share to *Since <date>*.
- **Write door.** The token in the path *is* the credential — `UploadCredential.authenticate_token`, which takes the password as a person types it as well as the SHA-1 and SHA-512 forms a client puts in the header (anyone holding the plaintext can compute the hash, so accepting it directly concedes nothing). `sub` is `"uploader"`, `permissionGroups` is Nightscout's `admin` role, and a token that resolves to nothing is `401 {"status":401,"message":"Unauthorized","description":"Invalid/Missing"}` — the same words and the same failure counter as a bad `api-secret`. Shut in Sidecar, like the rest of that door.
- **`exp` is eight hours out**, which is what Nightscout's JWT lifetime makes it. Nothing of ours expires then; it is when an app should ask again, and copying the number is cheaper than explaining a different one to a client whose source we cannot read.
- **Neither token is ever in a logged path.** `Beacon::TokenToQuery` (§6.6) moves the last segment to `auth_token=` exactly as it moves `/b/<token>` to `share_token=`. Without it the **upload password** would be written into the log in full, which `/api/v1` has never done.

**Not a JWT.** Nightscout mints and signs one; Diaberry has no second credential to mint, no key to sign with, and an address that already *is* the credential. So the token that came in comes back out — which is also what makes accepting `?token=` at the root the natural next step, if the handshake alone turns out not to be enough: an app that stores what this returned then holds something that works, rather than a signature nothing here would verify.

### 5.14 A share reading at the origin root — `?token=`

**Why this exists.** `/b/<token>` was chosen so a follower needs one string and no separate password (§5.11). Some apps cannot use it. xDrip4iOS — which Zukka is built on — constructs every request from **host and scheme with the path as a constant**:

```swift
return Endpoint(host: host, scheme: scheme, path: "/api/v1/entries/sgv.json", …)
```

so the `/b/<token>` prefix is discarded before the URL exists. Observed against a real phone and then confirmed in that source: twenty-eight requests to `/api/v1/*` at the root, every one refused, and the tenth failure locked the address (`BEACON-DATA.md`). **Every path it asked for is already implemented and already correct.** The only thing missing was knowing which share was asking.

**The rule.** When no upload password authenticates a request to `/api/v1/*`, a **share token** is tried: `?token=` (Nightscout's own scheme, and what xDrip4iOS appends) or the raw `api-secret` header (what nightguard sends on the calls it routes that way). It resolves through `Share.authenticate` — the same digest lookup, constant-time compare and `servable?` as the read door — and the request is then served exactly as `/b/<token>` would serve it.

- **A share reads and only reads.** `READABLE_BY_SHARE` is a **whitelist** of the nine collection actions, so a write action added later is refused by default rather than exposed by omission. Anything else, including every POST, PUT and DELETE, is the same `401` as no credential at all.
- **`verifyauth` answers `canWrite: false`**, which is the only way a follower app can tell what it is holding.
- **Everything else is the read door's rule, kept.** Default mode only; refused when the share is dormant or a device never connected; `share.fetched!` on a response actually served, never on a refusal; failures feed the same counter; a second `rate_limit` of 120/minute **per share** rather than per address, applied only when a token is offered so anonymous requests do not share one bucket.
- **Never the upload password.** The two credentials cannot be confused: the password is only ever offered hashed (§6.6), a share token only ever in the clear.

**Refusals here are `401`, not the read door's `404`.** The address is the origin root, which is a real address whether or not a token is any good, so there is nothing to conceal by pretending it does not exist — and `401` is what tells a follower app its credential is wrong rather than its URL.

**A share reads no `/api/v3` here** — see §5.15 and §5.16. v3 *is* served at the origin root, but only to the uploader (§5.16); a share token offered there is `401`. And `/api/v3/version` is answered by nobody at the root: nightguard probes it and treats `404` as *use v1 instead*, which is exactly the fallback that makes it work at this address, so answering that one probe would take the fallback away.

---

### 5.15 API v3, on the read door — `/b/:token/api/v3/*`

**Why this exists.** Of the three follower apps read in full, **two speak v3 and one of them speaks nothing else**. GlucoseBar asks for `/api/v3/entries` one second after the handshake and has no v1 path at all; nightguard prefers v3 and falls back to v1; Zukka is v1 only (`BEACON-DATA.md`). v3 here is not a richer API — it is the same rows, in a different envelope, because that is what the clients ask for.

**Four routes, `GET` only, under `/b/<token>` and nowhere else:** `version`, `entries`, `treatments`, `devicestatus`. Everything else under `/api/v3` is `404`.

**Not at the origin root for a follower, deliberately.** nightguard probes `/api/v3/version` and reads `404` or `405` as *this server is v1, use the compatibility path*; a `401` there is a hard failure it does not recover from. That one probe going unanswered at the root is what makes its v1 fallback fire, and that fallback is how nightguard works at an address where the token is not in the path (§5.14). The rest of v3 *is* served at the root, for the AID that uploads (§5.16) — AAPS never asks for `version`, so the two reconcile — and a share token opens none of it.

**The envelope** is `{"status": 200, "result": [ … ]}`. Inside it is **v1's document with v3's names added** — `identifier` beside `_id`, plus `srvModified`, `srvCreated` and `mills` — never a different document, because nightguard unwraps `result` and hands the inside to the same reader it uses for v1.

> **`units` is deliberately absent from an entry.** nightguard's `units(from:)` prefers an entry's own `units` over the one in `status.json`, so emitting it would show mg/dL to somebody who reads mmol/L. The units belong in `status.json` (§5.12), which is the only place that knows the owner's preference.

**`Beacon::Query.parse_v3`** understands v3's spelling of the questions v1 already answers, and produces the **same `Parsed`** — so every collection is read by the code that was already there, and only the query language differs:

| v3 | v1 | |
|---|---|---|
| `date$gte=`, `created_at$gte=`, `$gt`, `$lte`, `$lt` | `find[date][$gte]=` | epoch ms or ISO 8601, either way |
| `limit=` | `count=` | clamped to 1000 |
| `skip=` | — | only a positive one changes the query, so v1's SQL is untouched |
| `eventType$eq=`, `eventType$in=A\|B` | `find[eventType]=` | `where` takes the one or the list |
| `sort$desc=date` | — | newest first is the only order either door serves |
| `type$in=sgv\|mbg` | `find[type]=` | ignored: every row in `glucose_readings` is an sgv |
| `fields=`, `fields=_all` | — | **ignored** — the whole document is returned |

**`fields` is ignored on purpose.** Every client here decodes with a reader that skips keys it did not ask for, so a superset cannot break one, where a subset filtered wrongly can. It is the same rule as the rest of `Beacon::Query`: understand what is sent, ignore what cannot be honoured, never fail the request over a filter.

Everything else is §5.11 unchanged — Default mode only, `DEPTH` of seven days whatever is asked for, `share.fetched!` on a response actually served, refusals `404`, and the per-share rate limit.

---

### 5.16 The v3 write door — `/api/v3/*` at the origin root

**Why this exists.** AndroidAPS's `NSClientV3` plugin is API v3 end to end — reads, writes, edits and deletes — with no v1 path anywhere in it and no fallback (`core/nssdk/networking/NightscoutRemoteService.kt`, read at `master` on 2026-09-01). Its predecessor, the legacy `NSClient` plugin, writes only over socket.io, which Diaberry does not have and will not add (§14). So there is one way for an AAPS user to upload here and this is it. Everything is evidenced from that source in `BEACON-DATA.md`, the way §5.10–§5.12 are; **nothing in this section has been sent by or received from a real phone yet.**

`Beacon::V3DoorController < Beacon::DoorController`. `Beacon::Intake`, `Beacon::Query` and `Nightscout::Mapper` are shared with the v1 door underneath — this is a second dialect over the same tables, not a second API. **Nothing branches on `users.aid_app`**; the routes are always on and the password is the gate.

**Auth is §5.10's, plus one shape.** `Beacon::UploaderCredential` collects the three ways a client offers the password: `api-secret`, `?secret=`, and `Authorization: Bearer <token>` — which is what AAPS puts on every request. The Bearer is the **raw** password, because the handshake (§5.13) hands the pasted credential straight back rather than minting a JWT, so `UploadCredential.authenticate_token` is the form that takes it. The first request of a cold cycle carries an **empty** Bearer, expects the `401`, calls the handshake, and retries; the handshake's `FailureCounter.forget` means that dance cannot accumulate a lockout however many times it runs. Bearer applies to the v1 door too.

**A share token opens nothing here.** v3 at the root is the uploader's door; a follower reads at `/b/<token>/api/v3` (§5.15) and gets `401` at the root. **Shut, not absent, in Sidecar**, like §5.10: every route answers `401`.

**`GET /api/v3/version` is deliberately not routed, and that is load bearing.** nightguard probes it at the root and reads the `404` as *this server is v1, use the compatibility path* — the fallback that makes it work at an address where the token is not in the path (§5.14). AAPS never asks for it; it reads the version off `status`. Three tests pin the 404.

**Two shapes, and mixing them up fails silently on the phone.** A **create answers bare** — `{identifier, isDeduplication, deduplicatedIdentifier, lastModified}`, no envelope — because AAPS parses it straight into `CreateUpdateResponse`; an envelope leaves `identifier` null, the record is never marked synced, and it uploads again on every cycle for ever. **Every other answer is enveloped**, `{"status": 200, "result": …}`, exactly as §5.15 serves it. `identifier` is present in **every** create response, including for a document that mapped to no row: an `mbg` fingerstick is answered for the same way §5.10's echo answers for one.

**The status document is the gate.** `GET status` reports `version`, `apiVersion`, `srvDate`, a `storage` block and `apiPermissions` — every field present and non-null, because the Kotlin models declare them so and Gson will hand Kotlin a null it then trips over. `ApiPermissions.isFull()` demands `"crud"` on **all six** collections (`devicestatus, entries, food, profile, settings, treatments`) and `hasWritePermission` derives from it, so one missing collection turns the whole sync off. `version` is **Nightscout's**, `"15.0.3"`, not `Diaberry::VERSION`: the legacy v1 plugin refuses a server below 15.0.0 outright and NSClientV3 surfaces the string in its UI, so a future release gating on it would be a silent stop. The real version is one field down, as `storage.version`. The read door's `v3/version` still reports `Diaberry::VERSION` (§5.15) and does not change.

**Food and settings are claimed, and food is accepted and thrown away.** Neither is ever written by AAPS master — food upload is commented out, and no settings endpoint exists in its Retrofit interface at all — and claiming `"crud"` on the two Diaberry has no table for is what `isFull()` needs. `GET food` answers an empty result.

A **`POST food` is answered with an identifier and dropped**, which is deliberate and is the one place this door stores nothing on purpose. A `404` cannot be the answer: on a create it is the one refusal this client does not take, logging an error and re-uploading the same record on every cycle for ever, where on an edit or a delete it reads as success. Withholding the permission instead is worse — `isFull()` checks all six collections together, so a food that says no turns the **whole** sync off. So the document is accepted, answered, and nothing is written: the same rule §5.10 already applies to an `mbg` fingerstick, which is echoed with an `_id` and has nowhere to be put. **Food sent to Diaberry disappears without trace**, and that is the honest description of it — Diaberry has no food table, no screen that wants one, and no plan for either. Everything else under `food` or `settings` falls to the JSON `404` the catch-all already gives.

**The routes.** `GET status`, `GET lastModified`; `POST entries|treatments|devicestatus|profile`, one document per request and never an array; `PATCH` and `DELETE` on `entries/:identifier` and `treatments/:identifier`; `GET entries|treatments|profile`, `GET food` and `POST food`, and `GET {entries,treatments,devicestatus,profile}/history/:from`. An identifier is a `source_uid` and is matched as everything up to the next slash, like the v1 door's `treatments/:id`.

- **Writes** run the document through the same `Intake` methods the v1 door uses. `201` when the `source_uid` was new, `200` with `isDeduplication` when the upsert hit an existing one — known by one indexed lookup before the write, through `Intake#identifier_for`, which is the same rule the v1 echo hands back. `lastModified` is the row's `updated_at` in milliseconds.
- **`PATCH`** merges the body over the stored document, re-reads it through the mapper and upserts; an edit that moves the key the row is filed under takes the old row with it. **`PATCH` and `DELETE` answer `200 {}` when the row is here and `404` when it is not** — AAPS treats 2xx and 404 alike and moves its cursor on, so there is no `409` or `410` to invent.
- **Nothing is ever `400`ed over the shape of a field.** A `400` naming `utcOffset` makes AAPS retry once; a `400` saying a field *cannot be modified by the client* makes it give up for good. §5.10's tolerance is the model.
- **A response body must never contain the string `Date header out of tolerance`.** AAPS throws `DateHeaderOutOfToleranceException` on a 401 or 403 whose body carries it and stops. Its own `Date` header is **epoch milliseconds as a string**, not an HTTP date; it is ignored and never rejected on.

**`lastModified` and `history/{from}` are v3's delta sync.** `lastModified` is `MAX(updated_at)` per table in milliseconds, `0` for an empty one, with `food` and `settings` left out — the client defaults them to zero. `history/{from}` reads `updated_at > from` **strictly**, oldest touch first, so an old reading arriving late is still new to the client. `srvModified` in a history page is the row's own `updated_at` rather than the document's instant; `Serializers::V3` takes one keyword for that and the read door (§5.15) is unchanged.

The page carries **`ETag: W/"<max updated_at in ms>"`**, which is the checkpoint the client stores and which it parses **positionally** — `substring(3, length - 1)` — so the weak-validator wrapping is not decoration. An empty page hands the checkpoint back rather than no header at all. The millisecond arithmetic is exact on both sides (`Time#to_r`, `Rational(ms, 1000)`): `updated_at` is SQLite's own clock to the millisecond and `(t.to_f * 1000)` lands either side of the whole number depending on the value, so rounding down there hands the newest row back for ever.

**Hard deletes are not replayed** — there are no tombstones, and a row that is gone is simply absent from every page after it. The AID is the only writer of its own documents and learns nothing from its own deletes coming back.

**`history/{from}` is not capped to `DEPTH`** and defaults its page to 1000 rather than a follower's ten: it is the download half of a sync rather than a screen showing the last few readings, and it is windowed by the client's own checkpoint against an indexed column. `updated_at` is indexed on all five tables for exactly these two questions; §11's rule that multi-day screens read `day_stats` is untouched.

**Limits.** The per-address budget on both write doors is **1200 a minute for a request that authenticated as the uploader** and 300 for everything else. A first connect is `resetToNextFullSync()` — the phone's whole local history at one HTTP request per record ten milliseconds apart, past 300 in twenty seconds on a LAN, and a `429` aborts the round. The split keys on what the request **authenticated as**, never on what was offered, which is the same rule §5.14's per-share limit is gated on. The share limit is unchanged at 120.

> **Not built, deliberately.** WebSockets — `NsClient3UseWs` defaults **true** in AAPS and must be turned off by the user; Diaberry has no socket.io (§14). The legacy `NSClient` plugin, which is socket.io only. `/api/v2/notifications/loop`-style remote commands, which Diaberry relays nothing of (§14). Food **uploads**, which AAPS master does not send.

> **A delta page never splits a millisecond.** SQLite stamps every row of one `upsert_all` with the same `updated_at`, and the client's next checkpoint is strictly after the page's newest one - so a page cut inside an import chunk would lose the rest of the chunk for good. A full page is topped up with whatever else shares its last millisecond **and is still after the client's checkpoint** (`Beacon::Query#delta`); it can run a chunk over `limit`, and no row is ever skipped. The checkpoint half of that is load bearing: two imports can land inside one millisecond - 0.4ms apart is an ordinary gap between two `upsert_all` calls - and a top-up that asked only about the millisecond reached back over the previous page and handed the client rows it already had, for ever, on every sync.

> **Every answer carries a numeric `ETag`.** AAPS parses the header positionally and as a number on the delta pages *and* on the first-load profile read (`GET v3/profile?sort$desc=date&limit=1`); an answer without one of Diaberry's own carried Rack::ETag's MD5, the parse threw, and a thrown download worker ends the round before the upload worker runs - the phone would have uploaded once and never again. The reads stamp the newest row's `updated_at`, everything else stamps now (`V3DoorController#numeric_etag`; `BEACON-DATA.md`, "AndroidAPS, re-read 2026-09-12").

> **Not verified against a phone.** Everything here is read from AAPS's source, twice (2026-08-31 and 2026-09-12, master and dev). `BEACON-DATA.md` items 26 onwards are the emulator or phone run that would change that. The onboarding card was greyed until 2026-09-12 (`Onboarding::UNVERIFIED_APPS`, §8.1) and is offered now, as Loop's is: the first users of each are onboarded one-to-one, in person, and that sitting is the phone test (§8.1 item 5).

---

---

## 6. Authentication, encryption & security

### 6.1 Passkeys only (WebAuthn)

There are no passwords, no email flows, no OAuth. The `webauthn` gem does the cryptography.

**Configuration:**

```ruby
WebAuthn.configure do |c|
  c.allowed_origins = [ENV.fetch("APP_ORIGIN")]   # e.g. https://diaberry.example.com
  c.rp_name = "Diaberry"
  # rp_id derives from origin
end
```

**Registration (last onboarding step, and "Add a passkey" in Profile):**
1. `POST /passkeys/options` → server builds `WebAuthn::Credential.options_for_create(user: {id: user.webauthn_id, name: user.name}, authenticator_selection: {resident_key: "required", user_verification: "required"})`, stashes challenge in session.
2. Stimulus `webauthn` controller calls `navigator.credentials.create()`, POSTs the result to `POST /passkeys`.
3. Server verifies, stores `Passkey` (external_id, public_key, sign_count), nickname defaults to browser/OS family parsed from the user agent ("iPhone", "Mac").

**Login (`/session/new`):**
1. `POST /session/options` → `options_for_get(user_verification: "required")` — discoverable-credential flow, no username field on the login screen: one button, *"Sign in with your passkey"*.
2. `navigator.credentials.get()` → `POST /session` → verify signature + sign_count against the stored `Passkey` → open a `Device` for this sign-in and put its token in the cookie, `last_used_at` touched.

**Session rules.** A session is a `devices` row (§3.2b) plus its token in the Rails encrypted cookie; `SameSite=Lax`, `Secure`, `HttpOnly`, and — the part that is easy to leave out — **`expire_after`**, set from `Diaberry::SESSION_MAX_AGE` in `config/initializers/session_store.rb`. Rails' default writes the session cookie with no `Expires`, which makes it a browser-session cookie: discarded when the window closes, and on iOS every time the system evicts a home-screen web app. Thirty days of server-side session were unreachable for exactly that reason — the proof was thrown away first, and every open asked for the passkey again.

Two gates, one duration, and both are needed:

- The **cookie's** expiry, so the browser keeps it across restarts rather than for the afternoon.
- The **row's** `authenticated_at`, checked on every request against `Device::MAX_AGE` (the same constant). This is the one that decides: a cookie copied out of a browser and replayed gets nowhere, and the row it names is deleted on the spot.

`Current.device` holds the row for the request, beside `Current.user`. Log out destroys its own row and calls `reset_session`; every other device is untouched. `CleanupJob` deletes rows past thirty days so the list never claims a device is signed in when it is not.

**Revocation.** Deleting the row *is* the revocation: the cookie on that device still decrypts, but the gate it names is gone, so its next request is refused. Three ways in:

- **Profile → "Devices signed in"** (§8.8): every session with what it was read with, the address it came from, and when it last asked for a page, `· this device` on the one you are holding, and **Sign out** on the others (two-click confirm, as everywhere else). This is the answer to "my Mac was stolen, sign it out from my phone".
- **"Sign out my other devices"** — everything but the device in your hand, which has just proved itself.
- **Removing a passkey** ends the sessions that credential opened, and only those — `Passkey has_many :devices, dependent: :destroy`. The device doing the removing is detached from the credential first rather than bounced. Note what this cannot do: an iCloud Keychain passkey is *one* credential synced across your devices, so removing it takes your own access with it. Against a stolen device the levers are the two above, plus Apple's own (erase the device / remove it from the Apple ID), which is the only thing that takes the synced credential away.

**A fresh passkey for the three irreversible things** (`FreshPasskey`). A thirty-day session means someone holding an unlocked, signed-in device could read your glucose — bad, and bounded — but must not be able to walk off with the archive, remove a way in, or erase the account. Each of those three requires a WebAuthn assertion submitted *with* the request, verified exactly as a sign-in is:

| Action | Route | How the proof arrives |
|---|---|---|
| Choose a backup file / Replace with this backup | `POST /berry_import`, `PATCH /berry_import`, `DELETE /berry_import`, `GET /berry_import/progress`, `POST /berry_import/retry` | The file is read on the `POST` (`auto-submit` on the field), before the word and the passkey, which ride on the `PATCH` in a form wrapped in the `webauthn` controller (`kind: get`, no `download`: the answer is a page). See item 6b. |
| Download CSV files / Download a full backup | `POST /export/csv`, `POST /export/berry` | Each button is a form wrapped in the `webauthn` controller (`kind: get`, `download: true`), `data-turbo="false"` so the browser takes the file. `download` is why the button gets its label back once the device has answered: every other passkey form ends in a new page, which clears the waiting state, but a file never replaces the page, and the button used to read "Waiting for your device" for good. It stays off for two seconds so a second press does not start a second download. POST rather than GET, because a signed link is not something a browser can be asked to produce. |
| Remove a passkey | `DELETE /passkeys/:id` | The ✕ runs the ceremony and then submits. The ceremony *is* the confirmation here — a stronger "are you sure" than clicking twice, so this is the one destructive row in the app without confirm-twice. |
| Delete the account | `DELETE /account` | The dialog keeps the typed DELETE and adds the ceremony to the same submit. |

Not gated, deliberately: **adding** a passkey (after a recovery sign-in there may be no credential to prove with, and gating it would make the account unrecoverable), signing devices out (a nuisance at worst — you sign back in), and the Nightscout connection (Diaberry only ever reads *from* Nightscout, and the secret is never rendered).

The proof is per-request rather than a window of freshness stamped on the session: a window means the client cannot know whether to ask, so it either asks every time anyway or the server refuses a request it invited. The challenge is spent on use, so an assertion cannot be replayed. `PasskeysController#destroy` asks inside the action, not in a `before_action`, so the refusal that has nothing to do with identity — *this is your only passkey* — does not ask for a fingerprint first.

There is no `users.sessions_valid_from` any more. It was a single line that cut every other session at once and only ever moved as a side effect of deleting a passkey; the table replaces it with something a person can look at.

**Rate limiting:** Rails 8 built-in — `rate_limit to: 10, within: 1.minute` on `SessionsController` and `PasskeysController` option/verify endpoints.

**Routing gate (ApplicationController):**
- `User.none?` → everything redirects to `/onboarding` (the only reachable surface).
- User exists, no session → redirect to `/session/new`. Onboarding routes 404 once a user exists.

**The setup gate.** Onboarding and the claim flow are the two doors that open without a passkey, and until an account exists both stand open to whoever asks. On a public address that is a race the owner can lose: between the deploy finishing and the six questions being answered, the first stranger to arrive owns the account — and the hostname is not a secret, because Let's Encrypt publishes every certificate it signs to the public Certificate Transparency logs, which are scanned continuously.

So in production (`Diaberry.gated_setup`, on when `Rails.env.production?`; the env var `DIABERRY_GATED_SETUP=false` turns it off — the installer does that in tailscale mode, where there is no public address and no CT-log entry, so a link would be ceremony without threat) both doors stay shut. The way in is a signed URL (`SetupLink`): the server log prints it on every boot while the app is unclaimed — `docker logs diaberry`, the first thing anyone tries, shows it — and `bin/rails diaberry:setup_link` prints the same link over SSH. The link carries no expiry of its own; validity also requires that no passkey exists, so every minted link dies the moment the account is claimed and none can go stale in scrollback before then (an old link after the claim just redirects to sign-in). Opening it puts a 30-minute window in the session, and `SetupAuthorization` lets Onboarding and Claims through only while that window is open, or once `Current.user` is set. A stranger gets `setup/closed` and a 403. Development and test are never gated — the wizard is the front door you build against.

Deleting the account opens the same window on the way out (`AccountController#destroy`): you were signed in a moment before, which is proof enough to walk the wizard again without an SSH round trip.

The setup link is deliberately **not** single-use, unlike recovery: it opens a door onto an empty app, and the account can only be created once, so the first browser to finish is the only one that can.

**Recovery (all passkeys lost):** no web escape hatch (that would be a backdoor). Ship `bin/rails diaberry:recovery` — run on the server over SSH, it prints a single-use, 15-minute signed URL (`Rails.application.message_verifier`) that signs you in so a passkey can be registered. Document it in the README.

Single-use is enforced, not just described: `Recovery.mint` writes a nonce to `users.recovery_nonce` and signs it into the token; `Recovery.spend` requires the two to match and clears the column. So the link works exactly once, and minting a new one cancels any older one still sitting in a terminal. This matters because the URL lands in scrollback, shell history and sometimes a screenshot.

What it grants is an ordinary session, not a restricted one — the honest description, and what the task now prints. That is not a widening of the trust boundary: anyone who can run the task already has SSH, which is total access. A restricted "passkey ceremony only" session would be machinery bought for nothing. Multiple passkeys are the primary mitigation: onboarding's success dialog and the Profile security section both encourage registering a second device.

### 6.2 Transport encryption

- TLS terminated by Thruster (Let's Encrypt, automatic) or by a reverse proxy the user already runs — Kamal setup covers both (§13).
- `config.force_ssl = true` (HSTS included) in production. `config.assume_ssl = true` behind a proxy. One exception: an `APP_ORIGIN` that is explicitly `http://` — the installer's localhost/eval mode — turns both off, because with SSL assumed the app generates `https://` redirects onto a port serving plain http. Passkeys still work there (browsers treat localhost as a secure context), and passkeys are also why no non-localhost origin should ever be plain http.
- Strict Content-Security-Policy: `default-src 'self'`, no external hosts at all (fonts and JS are vendored). This is cheap to keep because nothing external is ever loaded.

### 6.3 Encryption at rest

- **Application-level:** Active Record Encryption on every 🔒 column in §3: name, date_of_birth, Nightscout url + api_secret, question text, appointment questions/agreed text, report question snapshots. These are the fields that turn "someone's CGM numbers" into "this identified person's medical record". Non-deterministic encryption everywhere (nothing encrypted is queried by equality).
- **Keys are derived from `SECRET_KEY_BASE`** (`config/initializers/active_record_encryption.rb`): the three ARE secrets come from `ActiveSupport::KeyGenerator` over `secret_key_base` — SHA-256, 1000 iterations, fixed per-key salt strings, hex-encoded — so one injected env var is the entire key ceremony. The derivation is permanent: a golden test pins its exact output, because any drift orphans every 🔒 column ever written. Keys set explicitly still win: the test suite pins public throwaway keys, and the **legacy path** — keys in Rails credentials from `bin/rails db:encryption:init`, unlocked by `RAILS_MASTER_KEY`/`config/master.key` — keeps booting installs that predate the derived scheme. `bin/rails diaberry:rotate_keys` re-encrypts every 🔒 column onto the derived keys so such an install can drop the credentials and the master key; it refuses to run unless `SECRET_KEY_BASE` is explicitly in the environment, so the keys can never be quietly derived from a secret that lives inside the credentials file being retired.
- **Glucose readings themselves are not column-encrypted** — encrypting 500k rows would break the SQL aggregation that makes the app fast, for little gain once the identifying fields are sealed. The database file is protected by:
  - file permissions `0600`, app runs as an unprivileged user — enforced by `umask 0077` in `bin/docker-entrypoint`, which also tightens files written before it was in place, so an upgrade fixes an existing install;
  - the VPS disk (recommend LUKS/encrypted volume in the README);
  - **encrypted backups**: nightly cron `sqlite3 .backup` piped through `age` to an off-box location (§13.3).
- `SECRET_KEY_BASE` is the crown jewel (on legacy installs, `config/master.key`): never in git, never in the backups, backed up separately from them (README instructions).

### 6.4 End-to-end encryption — honest assessment (decision)

True E2EE (server never able to read data) is **not compatible** with this product's architecture: the server itself computes TIR, percentiles, insights and renders reports; it must read the numbers. Doing that client-side would mean rebuilding the entire app as a JS SPA holding keys in the browser — the opposite of the simplicity requirement — and Nightscout credentials would still have to live server-side for scheduled sync.

The design answer Diaberry gives instead: **the server is the user's own.** Data never touches a third party; combined with TLS (in transit), ARE on identifying fields + encrypted disk and backups (at rest), and passkey-gated access (in use), this is the strongest posture available without destroying the product. State this in the README's security section so the guarantee is never oversold.

**And state the ceiling with it.** `SECRET_KEY_BASE` derives the ARE keys (on installs predating the derived scheme, `RAILS_MASTER_KEY` decrypts the credentials that hold them), and on a single-box deployment it lives in the environment of a container running on the same machine as the database it decrypts. It has to: the app cannot compute time in range without reading the numbers. So column encryption defends against someone who obtains the disk *without* the key — a stolen or decommissioned volume, a leaked backup — and not against anyone who can act as the server. On a VPS the parties who can realistically take the disk (root, or the hosting provider taking a volume or memory snapshot) take the key in the same motion.

The accurate sentence, and the one the README must carry: *encrypted against a stolen disk and against leaked backups; not encrypted against the hosting provider or anyone with root.* The encrypted off-box backups in §13.3 are the one control that still holds against the provider. Running on hardware the user physically owns is the only way to remove that party altogether, and the README should say so rather than implying a VPS achieves it.

### 6.5 Hygiene checklist

- Brakeman + `bundle audit` + `importmap audit` in CI, on every push and every pull request — which is what actually catches a dependency with a known advisory. Dependabot's *version* updates are off: a weekly pull request for every routine bump is noise on a one-person project, and the audits above already fail the build for anything with a CVE. Dependabot's *security* updates stay enabled at the repository, so a real vulnerability still opens a pull request on its own.
- No third-party analytics, no CDNs, no telemetry. Ever.
- Avatar uploads validated (content-type image/*, ≤ **25 MB**) and served through Active Storage's **proxy** route, not its default redirect (`resolve_model_to_route = :rails_storage_proxy`). The redirect is a 302 to a disk URL signed for five minutes, in a response that tells the browser to keep the redirect for five minutes — two clocks started together and run out together, so a browser replaying the saved redirect a moment late follows it to a signature that has already expired and gets a 404. In a browser tab that is a flicker; in an installed app, which restores its page rather than reloading it, the broken-image box sits in the header until someone forces a reload. The proxy streams the bytes from one URL that does not expire, cacheable for good, which also covers a resumed app that wakes a second ahead of its network. **A photo is drawn over its own initials** (`shared/_photo.html.erb`, §7.1): the letters are underneath from the start and a `photo` controller hides the `<img>` on `error`, so any *other* way a photo can fail to arrive shows a name rather than a broken square. **Only the downscale is kept** (`Avatar.downscale`): the photo is squared down to 512px, converted to JPEG and stripped, at both upload sites — the wizard's photo step and the profile. The ceiling is a guard against filling the disk, not a limit a person is meant to meet: a current phone JPEG is commonly 5–15 MB, and the old 5 MB wall refused ordinary photos. Stripping is also a privacy measure — EXIF carries where a photo was taken. A machine without libvips keeps the original instead, and the size validation answers for it. **A photo can be removed** (`user[remove_avatar]`), which purges the blob and puts the initials circle back. The onboarding photo step is rate limited (10/minute) and replaces rather than accumulates: it writes a blob before any account exists, and a 512 MB VPS has little disk to spare. The rest of the wizard is deliberately not limited — nudging a target range is forty taps of a button.
- No `html_safe` anywhere in `app/`. Attributes that vary are built with `tag.attributes`, which escapes for HTML; `String#inspect` does not (it writes `\"`, which HTML reads as the end of the attribute) and must never be used to quote one.
- Nightscout URL validated http(s), and the sync job never follows redirects off the configured host.
- Logs filter `api_secret`, WebAuthn payloads, and all 🔒 params (`config.filter_parameters`).
- **Delete account is a reset to a fresh install**, in one console-safe method, `Account.erase!`, used by the controller (§8.8 item 9). In one transaction: every row of every model in `Account::ERASED_IN_ORDER` (§10.5), the Active Storage blobs and their files, and the id counters (`sqlite_sequence`), so ids start from one again. Then, everything else this server holds a copy in: the **whole cache** (the chase marker, the refiling flag and the upload-failure counts as much as the backfill's progress), the queue's jobs that have not started, the ones that failed and the finished-job rows, and the **database snapshots and backup archives on the volume** (§13.3). Last, `VACUUM` and `PRAGMA wal_checkpoint(TRUNCATE)` on every database file, which is three in production (the diary, the cache and the queue, `config/database.yml`) and one elsewhere. In WAL mode the pages that held a deleted row can sit in the `-wal` beside the file until it is checkpointed, so the checkpoint is not optional, and a statement that cannot run says which database it skipped. `test/models/account/files_test.rb` reads the raw bytes of the file and its log for plain-text markers; it commits, because `VACUUM` cannot run inside the transaction every other test runs in. A running (claimed) job, the supervisor's rows and the recurring-task schedule are not the erase's to remove: the next sync tick finds no account and returns.
  - **Running work stands down.** A backfill or a sync is minutes of waiting on Nightscout, and the erase can land in any of them. `Nightscout::Importer` asks `Account.gone?(user)` between each fetch and its write, `Nightscout::Backfill` asks between windows and clears the progress it may have just published, and `Zones::Refile` asks between batches. `gone?` compares the account's random `webauthn_id` as well as its id, because ids start from one again and an account made a moment later is not the one that walk was for.
  - **A copy that cannot be removed does not fail the erase.** The rows are already gone. `erase!` returns the copies it could not remove, as labels, and the notice says so instead of claiming *"Everything is gone."* (§8.8 item 9). Nothing it logs carries a value from the tables it emptied.
  - **Out of reach, and the README says so:** backups copied off the server, the host's own disk and its snapshots, and logs.

### 6.6 Credential classes

Beside passkeys (§6.1) and device sessions (§3.2b), Default mode adds four kinds of secret. All are long, random and **hashed at rest**; all appear in a list and are removable in one tap.

| Kind | URL shape | Who holds it | Lifetime | Revocation |
|---|---|---|---|---|
| **Upload password** (§3.13) | address = the app's own origin; password `kq7f-8w2d-3m2p` | the AID app | until a new one is asked for | a new password invalidates the old immediately; uploads stop until it is pasted in |
| **Share token** (person or device) | `/b/<token>` — the address *is* the password | the follower app or display | an opened link lives until removed; an unopened one dies at 7 days | ✕ on the row, and the next request gets nothing |
| **Invite** (person) | `/i/<token>` — a web page | sent to the person however the owner likes | 7 days to open; once revealed, re-openable on that browser for 15 minutes | a new invite resets the same row to waiting |
| **Self-link** (owner's second device) | `/d/<token>`, `/s/<token>` — a web page, also carried in a QR code | the owner | 7 days to open; 15 minutes once revealed, same browser | — |

**Minting and hashing** (`Beacon::Secret`). Every value is drawn from a 32-symbol alphabet, `abcdefghijkmnpqrstuvwxyz23456789`, with `l`, `o`, `0` and `1` left out so a link read aloud or copied off a screen cannot become a different link.

- **Tokens** are 16 characters (80 bits). They are looked up by `token_digest = SHA256(token)` in an indexed, unique, unencrypted column: a digest of a random token is safe to index, and it has to be, because the lookup is by equality and non-deterministic encryption cannot answer that.
- **The upload password** is three groups of four (60 bits, above the twelve characters Nightscout itself insists on). It is never stored in any form a client could send: the two `api-secret` forms are hashed again with SHA-256 into the two 🔒 columns of §3.13.
- **Every comparison is constant time** (`ActiveSupport::SecurityUtils.secure_compare`), and both stored forms are always compared, so the answer takes the same time whichever form arrived and whichever one failed. The SHA-1 form is compared case-insensitively, as Nightscout does.

**A token in the path never reaches a log** (`Beacon::TokenToQuery`, `lib/beacon/token_to_query.rb`). A share link is a password that happens to live in a URL, and **Rails filters query parameters, not path segments** — so `/b/<token>/api/v1/entries` would be written verbatim into the request log and into every exception report, where a hosting provider's console, a shipped bug report or a screen share could read it and keep reading that person's glucose for as long as the link lives.

- A fifteen-line Rack middleware, inserted **before `Rails::Rack::Logger`**, rewrites `PATH_INFO` `/b/<token>/…` → `/b/_/…` and appends `share_token=<token>` to `QUERY_STRING`; likewise `/i/<t>`, `/d/<t>` and `/s/<t>` → `/<letter>/_?link_token=<t>`, and the last segment of `…/api/v2/authorization/request/<t>` → `auth_token=<t>` on both doors (§5.13), where on the write door that segment is the upload password itself. Routes are declared on the rewritten paths. Rails' own logger then prints `share_token=[FILTERED]`, because `:token` is already in `config.filter_parameters`, and every controller and error page downstream sees filtered params too.
- The alternative — replacing or subclassing `Rails::Rack::Logger` — is private API. This touches nothing else, and paths that are not one of those shapes pass through untouched.
- `REQUEST_URI` and `ORIGINAL_FULLPATH` are deliberately **not** rewritten: Rails builds `filtered_path` from `PATH_INFO` plus the filtered query, so nothing reads them for the log, and rewriting them would hide the real request from anyone debugging with a proxy in front.
- The middleware is built at boot, before `app/` and `lib/` are autoloadable, so it is `require`d explicitly from `config/application.rb` — and it is where the `Beacon` namespace and `Beacon::ALPHABET` are defined, since a `module Beacon` opened at require time would pre-empt Zeitwerk's autoload of any other file claiming that name.

---

## 7. App shell, design system, responsiveness, PWA

### 7.1 Design tokens & CSS

- **A hairline belongs between rows, never under the last one.** `.toggle-row`, `.passkey-row`, `.device-row`, `.report-row` and `.day-page` all draw a `border-bottom` and all cancel it on `:last-child` — a rule under the last row is a divider before nothing, and on a list of one (the carbohydrates toggle, an account with one passkey) it was the only line on the screen.
- The design tokens `{colors,typography,spacing,shape,motion,fonts,base}.css` live in `app/assets/stylesheets/tokens/` and are the files to edit; `bin/rails tokens:bundle` concatenates them into the single `tokens.css` the page links (a test fails when the two drift). The Figtree woff2 files live in `app/assets/fonts/`. These tokens (paper `#FBF8F7`, ink scale, green-500 `#6BA076` primary, coral/violet range colors, butter tag chips, radius/shadow scale) **are** Diaberry's visual identity.
- `app/assets/stylesheets/app.css` holds the components: `.card`, `.pill-button`, `.rail-tile`, `.day-cell`, `.tag-chip`, `.section-rule`, `.popover`, `.dialog`, `.tir-bar`, `.report-*`, etc. Keep it one file, organized by screen, ~semantic class names. No utility framework.
- `SectionRule` and `InitialsAvatar` are tiny ERB partials (`shared/_section_rule.html.erb`, `shared/_initials_avatar.html.erb` — initials from the first two words of the name, background from the `--who-*` palette hashed on the **first letter** — hashing the whole string made the circle change colour on every keystroke of the sharing composer's live preview, and again when a surname was added; one letter, one colour, settled from the first character).
- **Status colours are named for status, not for people.** `--status-amber` (`#B45E1C`) is the loop light's middle state, and the source line's clock icon. It holds the same value as `--who-orange`, which belongs to the initials-avatar palette: two things that happen to be the same colour today, and a shared token would tie them together for good.
- **The CSP nonce falls back to the request id when there is no session.** It is the session id normally, because the app's pages answer with an ETag and a 304 and a per-request nonce would leave the browser holding a cached body whose nonce no longer matches the header. But the pages a link opens (§8.10) have no session at all, and an **empty** nonce is not "no nonce" — `script-src 'nonce-'` matches nothing, so every inline script on the page is blocked and the page silently stops working. Those pages are `no-store`, so a per-request value costs them nothing.
- Light theme only, deliberately. `<meta name="theme-color" content="#FBF8F7">`.

### 7.2 Layout shell

One application layout:

- Header grid: left = period pill (‹ label ›) + "Today" button when in the past (hidden on Profile; replaced by "‹ Back to your data" there; on the day view below 700px it is the Diary pill and the date chip instead, §8.3.7); center = berry logo (≥700px only); right = avatar button → Profile.
- **The avatar is the loop light** (`Beacon::LoopLight`, §7.1). 28 px, the button's own **2 px of transparent padding** as the gap, then a **3 px ring** as one `box-shadow` on that 32 px box — **38 px outer, the same as the berry beside it** — and no ring at all when nothing has ever arrived. Those numbers are the design's own (`docs/2.0/sources/design_export/Diaberry 2.0.dc.html`, the header's `avatarRing`), and they were misread once: a `--surface-page` spacer shadow was drawn *on top of* the padding and the colour pushed out behind it, which gave a 2 px ring at 5 px of gap and 42 px outer — thinner, floatier, and wider than the mark it is meant to match. The current-page marker on a ringless avatar is the same 3 px, so the avatar never changes size between states. **The thresholds follow the mode, because the two modes deliver on different clocks.** *Default:* the AID uploads as it runs, so green under six minutes, amber from six, coral from ten — one missed five-minute cycle, then two. *Sidecar:* nothing arrives between polls, so the same question — has the next delivery arrived? — is asked against the cadence that actually delivers (`Nightscout::Sync::EVERY`, §5.5) rather than against the loop's. Now that the poll runs every five minutes that cadence is nearly the loop's own, and the thresholds are honest again: **amber from `EVERY * 3` (15 min)** — one source cycle, one poll cycle and some slack — and **coral from `EVERY * 5` (25 min)**, that gap having happened twice. This is what makes Sidecar behave like Default: a phone that stops uploading ambers within a quarter of an hour instead of hours later. The earlier six-hourly poll argued the other way, and had to: a loop's ten minutes called a healthy install dead ten minutes after every sync and kept it there until the next one, red for some ninety-seven percent of the day with nothing wrong. The constant, `config/recurring.yml` and the copy that states the cadence are held together by a test. The ring is a `data-loop` attribute and CSS `box-shadow`, never an inline style, because the CSP allows no style attribute. **The colour is never the only way to know**: the sentence rides on `aria-label` and **names the source the mode actually has**. *Default:* *"Loop ran 3 minutes ago."* / *"Loop last ran 14 minutes ago."* / *"Loop hasn't run since 14:02"* (on a 12-hour account *"since 2:02 pm"*, §4.9) — past the red threshold the question stops being how long and becomes since when. **When that was an earlier day, it says which**: *"since 22 Sep, 14:02"*, and *"since 22 Sep 2025, 14:02"* for an earlier year (`Clock.moment`, the date written `%-d %b` as the Therapy timeline and the share list write theirs). A time alone after a quiet night read as this afternoon. A date rather than *yesterday*, because a page left open past midnight would make a relative word wrong. "Today" is the day of the light's own `now` — the moment its age was measured from — in the zone the user is on at that moment (§4.4): UTC's date, or the server's, puts the hour after local midnight on the wrong side of it. The chip, the tooltip, the avatar's `aria-label`, the Profile chip and the status line below all read the one `Reading#clock`, so they change together; the etag needs nothing, since the age in it moves every minute. *Sidecar:* there is no loop to report on, only someone else's Nightscout that Diaberry read, so *"Newest reading from Nightscout 3 minutes ago"* / *"No readings from Nightscout since 06:30"*, and the long form carries the cadence — *"· Diaberry checks every 5 minutes"* — because a number that looks old is only alarming while nobody has said how often it moves. It said *"Checked Nightscout 9 minutes ago"* for a while, over a number that was the reading's age: true about the data, false about the word, since Diaberry had checked four minutes before. The sentence now names what the number measures, and **in Sidecar the number is the newest glucose reading and nothing else** — never a devicestatus document, which is what the Default sentence's "Loop ran" is about. A green or amber light is always minutes old at either mode's thresholds, so minutes are what it says; the hours form is there for an operator who slowed the schedule down by hand (§5.5), past which "412 minutes ago" stops being a number anyone reads as a duration. Hovering for **500 ms** opens a 214 px popover carrying the same sentence and a dot. The dwell is the point: a pointer crossing the corner on its way somewhere else opens nothing. There is no touch handling — on a phone the avatar is a link to the profile, and a tap that opened a tooltip instead would be a tap that did the wrong thing. Profile repeats it as a read-only chip in the identity row, in the short form (*"Loop ran 3 min ago"*, *"Newest reading 3 min ago"*), absent when there is no light — and without the cadence, which belongs in the tooltip that has room for it. That chip is written `.chip.chip--loop` and is an **inline-flex**: a `.chip` is an inline-block, a `gap` on one of those does nothing at all, and `.chip` sets `display` further down the stylesheet where at equal specificity it wins — which is how the dot came to sit flush against the L of *"Loop"*. A system test measures the space between the two. **The chip wraps** rather than run past the card: the red sentence is the long one (*"No readings from Nightscout since 22 Sep, 12:55 pm"*), and on a phone it overran the card even before it carried a date. Its radius is `--radius-xl`, over half a one-line chip's height, so it is drawn as a pill on one line and a rounded box on two.
- `Current.loop_light` memoises the reading for the length of the request, and its `etag` (`[state, age_minutes]`) joins every `fresh_when` that renders this header, so a page whose light has changed colour is never answered out of a browser's cache.
- **One status line, above the card, or none** (`Beacon::StatusLine`). One deliberately: two banners fighting for the top of a health app is how a person learns to stop reading either. It answers in a strict order and never renders two:
  1. **The loop has gone quiet** (`light.red?`) — *"{source} hasn't sent any readings to Diaberry since 14:05."* (the time in the user's clock, §4.9, with the date in front when it was an earlier day: *"since 22 Sep, 14:05."*), where the source is the AID in Default mode and `Nightscout` in Sidecar (the line names what stopped, and the ban on that word covers Default-mode copy). One sentence and no more: a clause about followers seeing the same gap used to follow it wherever a share existed, and it was cut — it says what the first sentence already implies, and it made the line wrap on a phone. CTA **Check the connection** → `/profile?manage=1`, dropped on Profile because the panel it opens is already on the page.
  2. **Glucose is low right now** (`light.green?`, newest reading inside 10 minutes, below the range) — *"You are very low right now. Treat it now."* under 54 mg/dL, else *"You are below your range right now."* No CTA, and never on Profile. Only ever on a green light: *right now* is a claim about the present, and an amber or red loop is exactly the case where the present is unknown — so an amber light silences a low rather than reporting one it cannot stand behind.
  3. **An experiment has an answer nobody has read** (§8.4.3) — one → *"Your experiment on lowering my overnight basal has an answer."* with **See it**; several → *"Three of your experiments have answers."* with **See them**, both → `/patterns#experiments`. Tone `:mint`, and it wears the experiments' own atom rather than a dot: it is the one case that is not about the loop. **Never on Patterns itself** — a line pointing at the page you are on is noise — and reading the tab is what marks them seen (`update_all`, so `updated_at` does not move: reading is not editing). Unlike the low line this survives an amber light, because it is not a claim about the present. `Experiment.unseen`, one query on `(state, verdict, seen_at)`, the same standing as the loop light's own.
  4. Otherwise nothing, which is most of the time.
  **Nothing notifies** — no push, no mail, no badge, no unread state (§14) — but nothing hides either: this line is the whole of what the app does about telling anyone anything, and a verdict that landed overnight is worth one line on the diary.
  The briefing's third case — a sharing failure, CTA *Contact support* — is **not in this release and nothing computes it**: the server cannot see its own unreachability honestly, and there is no support destination.
- The light's fallback reading is `MAX(measured_at)` on `glucose_readings`, and the low line's newest reading is one `ORDER BY measured_at DESC LIMIT 1`, fetched **only on a green light**. Those two are the whole exception to "multi-day screens never touch the readings table" (§11.2) — both served by the `measured_at` index, both stopping after one row, so they cost the same with five years of data as with five days. The tests that guard the rule exclude those two queries by name and nothing else.
- Below: the Tabs strip — **Diary · Patterns · Therapy · Appointments · Reports** (Turbo visits, `aria-current` styling; horizontally scrollable with a right-edge fade under 700px; not drawn on the day view below 700px, §8.3.7) with the bulk-tag pen button pinned top-right on Diary ≥ 700px. **The current tab is not a link**: it is rendered as an anchor with `aria-current="page"` and no `href`, so it takes no click, no focus and no Turbo visit — tapping the tab you are already on has nothing it could mean, and used to reload and jump the page (2026-09-10).
  - **Therapy** is a sheet the user keeps by hand of the settings their loop runs on, plus a timeline of every change to it (§8.11). **Nothing on it syncs**, and it never pre-fills from an uploaded profile — Diaberry cannot read a phone's settings, and a page that pretended otherwise would be worse than one that admits it. **The tab exists only once an AID app is known**: with `users.aid_app` nil — which is the whole of Sidecar mode, where Diaberry never learns what is behind the Nightscout it reads — `shared/_tabs` skips it and `/therapy` redirects to the diary. Profile is the one data screen that draws no strip at all, so it neither gains nor loses the tab.
- Content card (`.card`, radius-page, shadow-card) + right rail (`320px`, `258px` under 1200px, stacked full-width grid under 860px; sticky top otherwise; on the day view below 700px a single column of tiles, §8.3.7).
- Footer berry logo on phones (<700px).
- Viewport breakpoints: **480, 520, 560, 600, 640, 700, 860, 1160, 1200** — plain CSS media queries. The real *behavior* switches — phone calendar vs desktop calendar, the day view's phone drawing vs the desktop's (§8.3.7), tooltip vs the tablet's scrub bar — key off 700px and 860px.
- One **height** query, at 560px, for a phone held sideways (and for any short window): the berry goes, the paddings and the vertical rhythm come in, the type steps down a size, the content card stops reaching for a screenful, and the day's charts lie down (§8.3; on a screen still 700px wide or more — below that the phone's own drawing is shown, §8.3.7). Without it the chrome above the charts came to 295px of a 390px-tall viewport.
- Anything centred in the viewport is measured in `dvh`, not `vh`: an iOS home-screen app counts the status bar in `100vh` but starts the page below it, so the welcome card sat half a status bar low. `vh` stays first as the fallback, and the welcome screen pads by `env(safe-area-inset-*)` so its centre is the middle of what you can see.

### 7.3 JavaScript budget

Stimulus controllers only, each small and testable. One module beside them is not a controller: **`controllers/fold.js`** is the height animation every part of the app that opens and shuts shares — the Therapy sheet's sections (§8.11.2), the report builder's list (§8.7), the desk's last visit (§8.5), Manage under "Where my data comes from" (§8.8.4) and the diary's tag tray (§8.2 item 4). It takes a box between its own height and nothing, and **padding, margin and border go with it**: boxes here are `border-box`, so height alone stops short and the last stretch closes in one frame. It also carries `is-fold-clip`, which clips the box while it travels and pins its children at their own size — a flex column given a height squashes what is inside it rather than clipping it. **Nothing in a panel may sit outside it.** A negative margin on a panel's own child is invisible at rest and a bug under the fold: `.experiment__actions` carried `margin-top: -6px`, and on a run with no note those actions are the panel's only child, so they sat six pixels above the panel's top edge and `overflow:hidden` cut their top third off for the length of the reveal (the maintainer's screenshot). Spacing inside a folding panel is said as a `gap`, never as a negative margin, and a test samples every child against its panel's top edge on every frame of a reveal.

**A panel is faint while it is half-drawn**: a box growing from nothing has to clip what is arriving, so the last row in it spends about a tenth of a second sliced by the growing edge (a user report). That cannot be avoided — it is what a reveal is — but the panel fades with the fold, so at the moment the edge is halfway through a line of text the panel is at about a third of its opacity and reads as arriving rather than as cut. Only where one end is nothing: the frame's own fold, between two real heights, does not fade. `Panel` in the same file is the two-direction half, for the three panels that are `hidden` when shut rather than absent: both ways animate, because the panel is in the document either way, and a press during a collapse reads as shut so that it asks for the panel back.


| Controller | Used on | Job |
|---|---|---|
| `webauthn` | onboarding, login, profile | create/get ceremonies, error copy |
| `dialog` | period picker, delete confirms | open/close, backdrop, `Esc` |
| `popover` | tag popovers, delta chips, dob/type editors | anchored open/close, outside-click; on opening, slid sideways just far enough to sit 12px inside the screen (a chip well along a phone's row would otherwise open its panel off the side) |
| `calendar-jump` | period picker | length chips, month/year menus, mini-calendar draft selection + preview label, Save submits GET params |
| `tag-paint` | diary calendar | arm tags, click/drag over day cells, batches POST/DELETE to `/day_tags`, exit on Done; the tray grows in and collapses out (`Panel`, above) |
| `chart-scrub` | daily view | pointer/touch → nearest sample, or an interpolated point on the on-board curves; desktop: floating tooltip + guide line; 700–859px: sticky readout bar (time, glucose, bolus, basal, IOB, COB), tap to clear |
| `day-phone` | daily view, <700px | a finger (or a hovering mouse) on the phone's charts reads the minute under it into the big number, the line saying when, the adjustment running, the four headings, one cursor and a ring; lifting restores the server's own `data-idle` text (§8.3.7) |
| `hour-tooltip` | patterns | slot hover → median + spread tooltip; on touch, the slot under the finger (a finger enters nothing, so `pointerenter` cannot answer a drag) |
| `collapse` | rail TIR card | toggles `is-open` and `aria-expanded`; which face shows, the fold and the caret's turn are CSS (§8.6) |
| `into-view` | the experiment card, on the appointment desk and on Patterns | brings itself onto the screen on the frame after it arrives, if it is not already there (§8.5). On Patterns it replaces an `#experiments` anchor, which cannot survive a frame: a fragment is never sent to the server and the Fetch API strips it from the response (§8.4) |
| `refocus` | the question field on the appointment desk | takes the cursor back after the block it sits in is replaced (§8.5) |
| `slide` | the appointment desk, about its question rows | FLIP across a stream render: reads where each watched row was, and animates the difference away on the row that replaced it, skipping anything with no box and any travel over 200px (§8.5) |
| `frame-swap` | the share panel's setup half | measures a turbo frame either side of its swap and folds between the two heights while the arriving children fade in (§8.10) |
| `accordion` | the Therapy sheet's frame, the report builder's frame, the Patterns tab's frame | grows an arriving panel from nothing, collapses a leaving one before the swap lands (and puts it back only when the visit fails, or after 15s with no answer — a fixed 1.5s unfolded panels again under the finger over mobile data), and folds the frame itself — upwards only — for everything else. **The markup says what is a panel and what shuts it**: `data-accordion-key` on the panel, `data-accordion-closes` on the press. That is what lets Patterns hold four open at once where the sheet holds one, and how a panel that arrived is told from one that was already open — a Therapy row opened inside the section already showing is the same key, and does not grow again; where two arrive nested, the outermost is the one that grows. A panel cheap enough to sit in the page while it is shut can be drawn `hidden` and pressed open with `data-accordion-opens`: it unfolds at the press, the visit carries on behind it without dimming the frame, and the swap is held until the unfold has finished, so it lands on a panel already open (a run's, §8.4.3). **A panel that shuts at the press keeps the frame undimmed the same way** (`is-ahead`, until the swap lands or 1.5s pass): the section dimming to 55% for the whole round trip and lifting again read as the screen blinking on a phone. It also **turns the caret** on that press through its 180°, marked `data-caret`, because a frame hands back a new caret already at its destination and the `transition` on it has nothing to travel from (§8.11.2, §8.4) |
| `day-rise` | the diary, about the day view | grants the arriving day page its `view-rise` slide at `turbo:before-render`, once per stay (§8.3) |
| `confirm-twice` | last-time/archive/report/tag deletes | first click writes "Really delete?" into the row's ask slot and arms the ✕, second submits |
| `disclosure` | Last time, a share row's ✕, the source panel's ↻ | opens a panel from a toggle elsewhere on the page, swapping the toggle's two labels **only where both are declared** (a glyph toggle declares none, §8.9); `swap` targets are hidden while the panel is open, for a panel that opens *instead of* what it belongs to rather than under it; `fold` is opt-in and animates both directions, since nothing here is server-rendered |
| `inline-edit` | the questions list | click the text to edit it in place; Enter commits, Esc reverts |
| `auto-submit` | report toggles, dow chips, export span, units | submit form on change (Turbo) |
| `avatar-preview` | onboarding, profile | file input → instant preview |
| `ring` | the wizard's progress ring | travels the ring from where the step before left it. The attribute holds the **destination**, which is what a browser running nothing should show, and the travel is a scripted keyframe: it applies before the next paint, so there is no frame of the finished ring to snap back from. SVG's own `<animate>` could not do that — it painted the ring full and then yanked it back a third of the way, measured `39.1 → 26.1 → 39.1` (§8.1) |
| `poll` | backfill progress, the wizard's connect and setup frames | asks again on an interval until what it is waiting for arrives. **A frame reloads itself; a page is visited** — `Turbo.visit` on a frame's own URL replaces the whole document with a bare partial, which is how the connect step threw the reader onto a sentence on a white page five seconds after it opened (a user report), and the setup screen was three seconds from the same |
| `hold-still` | the shell, everywhere | takes every CSS transition on the page off while the viewport is changing size, and gives them back a tenth of a second after it stops. A browser zoom is a resize, and a resize moves the layout under a pointer that has not moved: the row that was hovered is somewhere else now, the row under the pointer now was not before, and both of their backgrounds start travelling in the same frame — while the browser scales the old raster over the top of a layout it has not finished redoing. Two rows lit at once, at two different widths (the maintainer's screenshot: *"when you zoom out card is stuck for like a few ms"*). The stale frame is the browser's own and cannot be helped; the half-finished transitions are ours, and they are what makes a zoom look broken rather than merely slow. **Transitions only** — a fold is a scripted animation and is mid-gesture, not mid-reflow |
| `live-refresh` | diary, daily view | a same-URL Turbo visit every 60 s while the tab is visible, morphed in place; skipped while a dialog is open, a field has focus or a pointer is down (§8.2, §11.6) |

No other JS. Charts are server-rendered SVG; hover/scrub controllers only *read* data attributes embedded in the SVG (per-point time/value), never fetch.

Two later additions deliberately did **not** add a controller: the fourth daily chart extended `chart-scrub` rather than bringing its own (§8.3.4), and the install dialog (§7.5) opens through the existing `dialog` while its iPhone/Android switch is two radio buttons and a `:has()` rule — a choice with no consequence beyond which three lines are on screen does not earn JavaScript.

### 7.4 PWA

Use Rails 8's built-in `app/views/pwa/`:

- `manifest.json.erb`: name "Diaberry", short_name "Diaberry", `display: standalone`, `background_color/theme_color: #FBF8F7`, start_url `/`, berry icon rendered to PNG at 192/512 + maskable variants (committed under `app/assets/images/`).
- `service_worker.js`: cache-first for `/assets/*` (immutable digests), network-only for HTML/data, plus a tiny offline fallback page ("Diaberry needs a connection to your server"). No data caching in the SW — health data stays off client disk beyond normal page lifetime.
- `apple-mobile-web-app-capable` / status-bar meta for iOS; the app is installable on iOS/Android/macOS/Windows from the browser menu.

### 7.5 "Add Diaberry to your phone"

§7.4 makes the app installable; nothing told anyone it was. Two surfaces do, both desktop-only — the prompt is aimed at the desktop browser reading it, and "add this to your phone" makes no sense read on the phone (hidden by CSS under 860px, the same breakpoint as the rest of the phone layout, §7.2). The rule is on `.install-prompt`, which is the root of both, because for a while only the banner carried it and the profile section stayed on a phone, telling it to add itself to itself.

**Both surfaces end when a phone has signed in** — `Current.user.devices.pocket.none?`, where `Device::POCKET` is the names `DeviceName` gives a device you carry (iPhone, iPad, Android phone). Every sign-in opens a `devices` row recording what it was on (§3.2b, §6.1), so this is the app being on a phone rather than a proxy for it. It counted **passkeys** (`< 2`) until the maintainer asked what happens with iCloud Keychain, and the answer is that the count is wrong in both directions: signing in on the phone with the passkey the keychain already holds creates no second passkey at all — `SessionsController` only stamps `last_used_at` — so the prompt would have stayed for ever for most Apple users, while a second passkey enrolled on a laptop ended a prompt about a phone the app had never been near. The passkeys section already said as much in its own copy ("Passkeys that sync may already be on your other devices") while this one line assumed otherwise.

1. **A floating banner**, bottom-left of the viewport, on every screen the app layout draws except the profile. Bottom-**left** deliberately: the right rail lives on the other side and a card over it fights the screen it sits on. Phone icon, "Add Diaberry to your phone", "One scan, and it sits on your home screen.", an ✕, and a **Show me how** pill.
2. **A permanent section in the profile**, same words, no ✕. One page, one prompt — the profile shows the section and never the banner.

Both open the same dialog: an iPhone/Android switch, the QR, "Scan with your phone's camera, or open {host} if you're already on it.", and the three steps for that platform. The switch is two `visually-hidden` radios and a `:has()` rule, with **no focus ring around the pair**: a radio matches `:focus-visible` when it is clicked as well as when it is tabbed to, so the ring appeared for anyone who simply tapped *iPhone*. Nothing is lost — focus in a radio group sits on the checked radio and the arrow keys move focus and choice together, so the white pill under the chosen tab is where focus is.

**The QR** encodes nothing but `request.base_url` — the origin the browser already loaded — and is drawn on the server as inline SVG (`Install::QrCode`, one `<path>` of merged horizontal runs plus the four-module quiet zone a scanner needs). Same reasoning as the charts: an image service would be an outbound request carrying this server's address, and a JS library would need a script the CSP does not allow (§6.2). Memoized per URL in the process.

**The dismissal cadence** applies to the banner only, and lives in a signed, httponly, permanent cookie (`install_banner` → `{count, show_after}`), not a column:

| ✕ | comes back |
|---|---|
| 1st | after 7 days |
| 2nd | after 14 days |
| 3rd | never on that browser |

Three asks and then silence. A cookie is per-browser, which is right here: a second desktop deserves its own three chances, and a cleared cookie jar is not something to punish anyone for. An unreadable cookie is read as "never dismissed" — a garbled cookie should not silence a prompt for good. The settings section is unaffected by all of this, so the way onto a phone is never fully lost.

**The kill switch** is the one at the top: a signed-in pocket device, checked server-side on render, cookie or no cookie. It is not the passkey count (see above), and not "how many `devices` rows" either — that is one row per sign-in (§3.2b), and Safari plus the home-screen app on the same phone are already two of them.

**Add another phone.** Once a phone has signed in, both surfaces are gone and the way onto a *second* phone would be too. So the Devices section (§8.8) carries an **Add another phone** pill, beside *Sign out my other devices*, that opens the same dialog and QR. It is always there, at every width: the profile section goes when a phone signs in, and a device Diaberry cannot name (*This device*) does not count as one, so tying the pill to the section left people looking at a list with no way to add anything. Its dialog is passed a `scope` so its radios get ids of their own beside the section's (the switch's CSS matches on the id's ending). It is not under `.install-prompt`, so the under-860px rule that hides the banner and the section does not hide it. The banner's own rules are unchanged. The QR is still only the server's address: the new phone has to sign in with a passkey it can reach, which a synced passkey (iCloud Keychain, Google Password Manager) is and a passkey held by one laptop is not — the same limit the banner has for the first phone.

Because the banner is drawn by the layout, it rides on pages that answer with an ETag — and the cookie would not otherwise move one. It is in the ETag on diary, patterns and the daily view (§11.6); without that, dismissing it is answered with a 304 and the browser paints the page that still had the banner in it.

---

### 7.6 The time zone card

**One situation only:** the device in your hand is on another clock than Diaberry expects, and no trip covers now. *"Your device is on New York time."* / *"Travelling? Tell Diaberry, so your days line up with New York clocks."* with **Change time zone** (the window, §8.8, with New York already chosen) and **Not now**. A safety net, not the way in: someone who never opens Diaberry while away adds the trip in Profile afterwards. There is no "back home" card — the return date already ends a trip, and a laptop left at home would wrongly say you were back.

- **Decided in the browser, per device** (D8). The server cannot know the device's clock, so `shared/_time_zone_card` is rendered hidden with the zone Diaberry expects (`users.timezone`), on signed-in screens past setup, never while a trip covers now and never with the window open (`TimeZoneCardHelper`). `time-zone-card` compares that zone's offset **now** with the device zone's (`Intl`), never the names: Oslo and Berlin are one clock and nobody is asked about it. It fetches nothing; offsets are worked out in the browser so a page answered from its ETag after a clock change is not wrong by an hour.
- **Not now** writes a `tz_card` cookie holding the device's zone, so the card stays away on this device until its zone changes again; **Change time zone** writes it too.
- **In the install banner's corner, in its shell, and on phones too** (D9), full width under 700px. It is rendered before the banner, and while it shows the banner waits (`.tz-card:not([hidden]) ~ .install-banner`). Never alarm-coloured: a clock glyph showing the device's time, and the two buttons.

### 7.7 Taking something away

Every list that lets you remove a row uses the same control and one of a few confirmations. The look was ten different ✕s (typed and drawn, three sizes, two hover colours) and the confirmation five styles; this is the one set.

**The ✕** is `.x-button` around `shared/cross`, drawn, never typed: U+2715 is outside Figtree's unicode-range and came from whichever font the device fell back to (§8.2). Ink-400 at rest, coral on hover *and on press* — the app has no tap highlight, so on a phone a control without `:active` answers only when the server does. The box is 20px and the tap area 40px (a pseudo-element, so a row is no taller for it). The old classes (`share-row__remove`, `archive-row__remove`, …) stay beside it as layout hooks and carry no look of their own. Tag chips keep their own 11px box with the same 40px tap area and a neutral hover: taking a tag off a day is not a delete.

**Hidden until pointed at** (`.x-reveal`: a Therapy change, an archived experiment; the diary's tag ✕ and +) applies only under `(hover: hover) and (pointer: fine)`. Everything else — a phone, an iPad whose main input is a finger — shows it always. The Therapy change's ✕ used to be hidden for good on touch: it had the hover reveal and no fallback.

**The question** is one of:

| What is going | Asks how |
|---|---|
| A tag on a day, a question, a schedule step | Nothing — cheap and undone by adding it back |
| A kept visit, a made report, a library tag, a signed-in device | *Press twice* (`confirm-twice`): the row's own slot turns into the question, and the second press does it |
| A share link, a Therapy change or preset, a trip or move, an archived experiment | *Inline question*: a coral `pill--sm` (`pill--xs` in a caption row that must not grow), and **Cancel as `link-button`** in every one of them |
| A passkey | A fresh passkey assertion (§6.1) |
| The account | The typed word and a passkey (§6.1) |

Words: **Remove** takes something out of a list; **Delete** is for the account, a visit and a report; **Turn off** for a share link, since that is what it does; **Sign out** for another device (it said *Revoke*). Dismissing a dialog or the install banner is the same drawn cross at 12px and is not a delete.

## 8. Screens & features

### 8.0 Routes

```ruby
# config/routes.rb
root "diary#show"

resource  :onboarding, only: [:show, :update], controller: "onboarding"   # ?step=name|photo|dob|type|units|target|nightscout|passkey|done
resource  :session,    only: [:new, :create, :destroy] do
  post :options, on: :collection                                          # WebAuthn get() options
end
resources :passkeys,   only: [:create, :update, :destroy] do
  post :options, on: :collection                                          # WebAuthn create() options
end

resource  :diary, only: :show                        # calendar; params: length, start
resources :days,  only: :show, param: :date          # /days/2026-08-19 — daily view
resources :day_tags, only: [:create] do
  delete "", on: :collection, action: :destroy       # keyed by (day, tag_id); supports batch days[] for paint mode
end

resource  :patterns, only: :show                     # params: length, start, hide[]=Sick, dows[]=1..7, mode=usual|full

resource  :therapy, only: :show do                   # the hand-kept settings sheet (§8.11).
  post :start                                        # params: section=algo (one open),
end                                                  # fold=algo/additionals (one open group),
                                                     # open=<key>, edit=reason|date|delete-<id>,
                                                     # add=pick|<kind>, cal=<iso month>.
                                                     # Redirects to the diary when aid_app is nil.
namespace :therapy do
  patch "settings/*key" => "settings#update"         # a key carries a slash: "algo/dia",
                                                     # "preset:7/pct" (§8.11.3)
  get    "calendar"     => "calendar#show"           # the month grid, in its own frame (§8.11.3)
  resources :changes, only: [:update, :destroy]      # reason, date, remove (§8.11.4).
                                                     # No :create — an entry is written by
                                                     # saving a setting, never by hand
  resources :presets, only: [:create, :destroy]      # the user's own preset groups (§8.11.5).
                                                     # No :update — its rows are settings
  post "sections/:id/keep_defaults" => "sections#keep_defaults"   # a whole section in one tap
end

resource  :appointment_desk, only: :show, controller: "appointment_desk" # the "next visit" screen
resources :questions,    only: [:create, :update, :destroy] { patch :move, on: :member }
resources :appointments, only: [:create, :show, :destroy]  # create = Keep this visit;
                                                          # no :update, a kept visit is frozen

resources :reports, only: [:index, :new, :create, :show, :destroy]        # new = builder state via params
resource  :profile, only: [:show, :update]
resource  :nightscout_connection, only: [:update] { post :refresh }
resource  :export, only: [] do
  post :csv; post :json                                                  # each carries a fresh passkey assertion (§6.1)
end
resource  :account, only: [:destroy]
resources :tags, only: [:create, :destroy]
```

Window params are shared by diary/patterns/reports-builder: `length` ∈ {14,30,90} (default 14) and optional `start=YYYY-MM-DD`; absent `start` means "ending today". A `WindowParams` concern resolves them into a `Window` value object (`start_date, end_date, days, label, previous`) with the labeling rules ("Last 2 weeks" / "Last month" / "Last 3 months" when ending today; "4 – 17 Aug" style otherwise; year appended when not current).

### 8.1 Onboarding

Single controller, step machine, state accumulated in `session[:onboarding]` until the **account** step creates everything in one transaction, and a **setup** screen that belongs to the first session rather than to the wizard. Card-centred layout, berry above with a progress ring, animated line-by-line intro. **The ring travels only when the step does**: it is told where it is coming from by the last step the wizard actually drew (`session[:onboarding_drawn]`), not by `previous_step`, which assumed every render was an arrival — so anything that answered in place walked the ring backwards and filled it again for nothing (a user report). How it travels is `ring` (§7.3). **No hairline above the footer**: the card's own gap already reads as one, and on the steps whose footer is empty — the three that advance on the pick itself — the line sat over nothing at all (user report: "its useless in onboarding").

**Seventeen steps; a person sees eleven to fifteen.** `Onboarding::State#visible_steps` is the path, and `next_step`/`previous_step` walk it, so Back retraces what was actually taken. **No step count is ever shown** — "six quick questions" was never true, because how many you get depends on the path.

```
welcome  [berry]  intro  treatment  [mdi]  aid  connect  [nsq]  [import]
name  photo  dob  diagnosed  units  target  account  setup
```

1. **Welcome** — big berry, two lines: *"Type 1 Diabetes."* / *"Made simple."*, *Set up Diaberry*, and under it a quiet link, ***Import from backup***, for someone moving house (§8.12). Most people have no file, so it is a text link and not a second button; it does not say `.berry`, which nobody knows the meaning of.

1b. **Backup** *(`berry`, only by that link)* — *"Choose your backup file."* A pill that **is** the upload, as the photo's is (`auto-submit`), with **no `accept`** on the field: an extension with no registered type can grey the file out on an iPhone (to be tried on a real one, plan T16), so the check is what refuses a wrong file, in words. **The file is read end to end before it is kept** (`Berry::Check`, §8.12.5): one that is refused, *"That is not a Diaberry backup file."*, *"This backup was made by a newer Diaberry…"*, *"…something Diaberry cannot use in it (treatment, line 4211)."*, renders in place like a refused photo, never lands on the disk, and leaves an earlier choice where it was. One that passes is kept as an unattached blob (as a photo is before an account exists, swept after a day), and the wizard holds **its signed id and a small summary (under 3 KB) and nothing else**, because the session is a cookie. **The step then becomes a receipt**, *"Your backup is ready."*: whose it is (the name in it, so the wrong person's file is seen before it is used), *"Readings from 1 Sep 2026 to 29 Sep 2026."*, *"202 readings, 1 treatment, 1 visit, 1 report, 1 experiment and 1 Therapy change."*, when it was made, and **Choose another** (a second file replaces the first and lets it go) beside **Use this file**. Upload is rate limited at 6 a minute, in a bucket of its own so that choosing a photo does not use up its tries.

    **With a file the wizard skips what the file answers:** `intro`, `name`, `photo`, `dob`, `diagnosed`, `units`, `target`, and `nsq` and `import` (`Onboarding::State::ANSWERED_BY_A_BACKUP`) — the last two because the file is the history, and Nightscout's older data has nothing to add to it. The file's answers **prefill the state** (`State#stage_berry`), so `Completion#create_user` is unchanged: name, both dates, units, clock, range, and the home (the profile's time zone, which wins over the browser's like the units screen's answer does). **It never answers `treatment`, the app, `connect`, or anything about the mode or a Nightscout** (B7): they describe this server's doors and not the diary, and are asked exactly as without a file — so the path is `welcome berry treatment aid connect account setup`. Sidecar's connect step shows no history chips, because the depth of the walk is the restore's to decide (below). **Back** from the receipt is the welcome screen, and going back is not starting over; **the big button on the welcome screen is**, and forgets the file and every answer it gave (asked of the address and not of the step, because the Create button posts to `step=done`, which the controller reads as the welcome). A file the nightly sweep has taken is forgotten on the next request, and the wizard is as if none had been chosen.

    **The account step is unchanged but for two things.** It does **not** start its own history walk (`start_the_import`): the restore asks for the walk itself when it has finished, reaching back to the file's last reading, and two walks would race (T12). And after the account transaction commits it asks for the restore (`Berry::Restore.enqueue`), which writes the progress as running *before* any worker has the job, so the setup screen never describes something else in the seconds between. The staged file's signed id is kept in the session (**after** `sign_in`, which starts the session afresh) for **Try again**. The wizard's own default tags are replaced by the file's, in the restore.
2. **Intro** — three timed lines (*"Diaberry helps you understand your diabetes"* · *"And makes it easy to share with the people who care about you"* · *"Let's set it up. It shouldn't take more than 5 minutes."*), each holding the stage for a moment inside one 5.1s window, staggered 1.7s apart. It **auto-advances to `next_step("intro")`, never to a named step** — pointing it at `name` skipped every question the path hangs off and left Back walking through steps that were never asked. Reduced motion skips straight through, and Skip goes to the same place the timer does.
3. **Treatment** — *"How do you take your insulin?" / "This decides whether Diaberry can be any use to you."* Two cards: **A looping app runs my insulin** · **I inject with pens**. Picking advances; there is no Back, because this is the question everything else hangs off.
4. **MDI** *(pens only)* — *"Diaberry cannot help you yet."* A dead end, said plainly rather than letting someone finish a setup that will never fill. One link to an external waitlist form (`DIABERRY_PENS_WAITLIST_URL`), so Diaberry needs no mail server and stores no address; and a way back for someone who picked wrong. The link is a plain primary pill **in a row of its own** — a pill is `inline-flex` and a flex column stretches what is in it, which made this the one button on the app four times wider than its own words. **Everything after this step is unreachable.**
5. **AID** — *"Which AID app you use right now?"* Three cards. Trio sets **Default** mode and advances. **The apps in `Onboarding::UNVERIFIED_APPS` are greyed** — none today, and the list is kept for the next app. Loop was greyed from 2026-09-10 ("we need to gather testers first") to 2026-09-12, when its whole upload path was re-read against NightscoutKit and NightscoutService at source (`BEACON-DATA.md`, "Loop, re-read 2026-09-12"); AndroidAPS from 2026-09-01 to the same day, after its master and dev trees were re-read against the v3 door and the one bug found was fixed ("AndroidAPS, re-read 2026-09-12"). The decision behind both: the first users of each app are onboarded one-to-one, in person — which is the phone test, run with the user rather than before them. Nobody is invited through an unverified door, and the card, `apply_aid` and `State#connectable_aid_app` still read the one list. One list, read by the card, by `apply_aid` *and* by `State#connectable_aid_app` — greying a card while still putting the person into Default mode, or while still offering that app's own setup instructions two steps later, is a screen that says one thing and does another. The tap is remembered (the infobox names it, and the account records what the person told us they use), but **connect never names an unverified app**: it says *"Connect your AID app."* instead. Reachable without tapping anything today, because the wizard's state outlives a `dev:reset` in the browser's session cookie. Each unlocks when its `BEACON-DATA.md` items are ticked, and not before; a test pins today's membership so taking an app off is deliberate. Below, *Give Diaberry a test drive first, via Nightscout* → **Sidecar**, which is their way forward until then.
6. **Connect** — the one step whose words depend on the path (`Onboarding.copy_for`). **Default:** *"Connect Trio."* with that app's settings path, the **Address** and **Password** to paste, *Set it up from another device* (a QR or a `/s/` link, both carrying the same reveal-once URL, §8.10), and a polled frame that says *"Waiting for the first reading."* until an upload lands and then *"Your first reading is in."* Continue is always live — there is nothing to fill in.

    **The other-device panel is shut until it is asked for, and when it opens it takes the credentials' place** rather than stacking under them (`qrClosed` in the 2.0 onboarding design): the panel *is* the address and the password, in a form the other device can read. It was permanently open, because the reveal link was minted on every view of the step and the view drew the panel whenever a link existed — so the toggle that opens it was never rendered at all, and nothing was ever left to press (a user report). The link is minted when the panel is asked for, not before.

    **A credential is a `.connect-field`:** the label above, the value and its **Copy inside** the tint block, the value on one line and ellipsised so a long address cannot push the button about. Not `.source-field`, whose 74px label column belongs to the profile's card, and not `.share-field`, which puts its Copy outside the block. Both Copys are the plain pill: neither is the thing to press. Inside the panel, **two tabs in a white pill**, the chosen one filled with the panel's own tint rather than the app's green — a green pill there reads as the action, and neither tab is one. The code is centred under them at 188px on white; the link is a full-width field that reads from the left. **The toggle sits in the top right**, beside the Address label and flush with the field's right edge — the design has it under the fields, but the footer now carries *I already use Nightscout…* and down there the two read as a pair of alternatives, which they are not: one is another way to do this step, the other leaves it (a user report). *Hide this* takes the same corner while the panel is open.

    **Five steps answer with a press rather than a field** — connect, nsq, units, target, photo — and each carries a form with nothing in it so Continue has something to post. All five are `display:contents`: as ordinary flex children they were zero-height boxes taking the step's 26px gap on *each* side of nothing. Where the form sat in the middle of the step that doubled the space under the blurb to 52 (connect, nsq); where it sat at the end it piled the same 26 above the footer instead (units, target, photo). The maintainer caught both ends. **Sidecar:** *"Where is your Nightscout?"*, address and password, probed on Continue so a wrong one is answered here rather than left to the poll to discover quietly — and under them the history chips, `2w | 3m | all`, lit by CSS off the radio so a tap re-renders nothing. They sit on this step rather than one of their own because this Nightscout *is* the source, and because a new step would move the progress ring for both modes. There is no *none*: a Nightscout that will be read every five minutes is not one to start fresh from. Nothing tapped means two weeks. The chip decides the backfill's `target_days:` (§5.4) exactly as the Default import step's does; without it Sidecar was fixed at fourteen days for good, since neither the poll nor the sweep reaches further back and the profile's re-save starts a default-sized walk. An account already past this step has the same two choices in Profile → Manage (§8.8.4).

    **No Back on this step, in either mode — the step's own way out takes its slot.** *Connect AID straight to Diaberry instead* on Sidecar, *I already use Nightscout and want to try Diaberry alongside it* on Default (`onboarding/_mode_switch`, drawn by the footer on the row with Continue). Two ways backwards on one screen is one too many (a user report).

    The two are not symmetrical, and deliberately so. Default's **switches mode and stays** — the Nightscout form is where it was going anyway. Sidecar's **asks which app again** (`action_name: "pick_aid"` → the AID step), because switching mode in place left the person on a step that had quietly become a different one, named from whatever the session remembered ("the remembering cookie thing is just mess and hit and miss"). **What was typed for Nightscout is dropped on the way**: those answers belong to a path no longer being taken, and `Completion` builds a connection from a URL alone, so one left behind would follow somebody into an account they meant to point their AID at. On a phone the label wraps and Continue holds its place. The cost is that Default mode can no longer return to the AID picker, which is worth nothing while Trio is the only app anyone is invited through (item 5).
7. **NSQ** *(Default only)* — *"Have you used Nightscout before?"* **No** stays on the step and reveals what happens instead; **Yes** goes to the import.
8. **Import** *(Default + yes)* — four pills, `2w | 3m | all | none`. Picking a range other than *none* reveals the credentials and the sentence that makes the deal explicit: *"When the import finishes we delete these two from Diaberry."* (`forget_after_import`, §3.3).
9. **Name** — required: every report carries one.
10. **Photo** — optional, skippable, replaces rather than accumulates, and stored as the 512px downscale rather than the megapixels a phone sends (§6.5).
11. **Date of birth** — optional and skippable. A report prints *Not given* where it is missing, and the profile takes it later; a required field only made people invent one (user report: "not everyone will add their data there").
12. **Diagnosed** — optional and skippable (§3.1).
13. **Units** — *"How do you read your sugar?"*, mmol/L or mg/dL, and under it a second question on the same screen, *"And the time?"*, with the same big buttons: **1:30 pm** (*12-hour clock*) and **13:30** (*24-hour clock*). One is already pressed with `Clock.guess` of the timezone the name step posted — or Nightscout's, on a Sidecar path that has only that — so most people press Continue (§4.9). **A third block, the time zone line** (built from the time zone design brief's piece 0, which has no drawn design yet): *"Your time zone: **Oslo** · Change"*, from the zone the device's own settings report (so a VPN changes nothing). **Change** swaps it for the city search of the time zone window (§8.8, `shared/_place_search`), whose picks come back in the query string, and *Keep Oslo* leaves it. **When the phone's zone and the Nightscout profile's disagree** (Sidecar; by offset now, so Oslo and Berlin do not), it is asked instead: *"Your phone says Oslo, your Nightscout says New York. Which is home?"* in the screen's own two `choice` buttons, the phone's pressed; a unit or a clock pressed meanwhile does not answer it. **Whatever the line shows when the screen is answered is stored** (`Onboarding::State#home_zone`, `#home_city`) and wins at account creation over the zone the Create button posts again, the clock's trap on the same button. The name step posts the device's zone: its hidden field had no `timezone` controller until 2026-09, so the clock guess and the line both guessed from nothing until the Create button. Each button sends only its own field, so pressing one never resets the other. The pressed button and the account's clock both come from `Onboarding::State#clock_choice`, and **the choice is stored when the screen is answered**, Continue included: the Create button posts the timezone again after this screen, and a guess worked out at the end could differ from the button the person saw pressed. · 14. **Target range** — as before.
15. **Account** — *"One last thing: a way back in."* The passkey. **No Back**: everything before it is answered, and going back from here could only lose it.
16. **Setup** — see below.

**The pre-account credential.** The `connect` step mints a **pending** `upload_credential` (§3.13) so the phone can be uploading before the last question is answered, and its plaintext lives only in `session[:upload_password]`. Restarting from **welcome** discards it *and every data row it let in* (`Beacon::PendingCredential`) — before an account exists nothing else could have written them — and so does the nightly sweep after seven days (§10), and so does **choosing Sidecar** on the aid or connect step (the plaintext leaves the session with it, so coming back to Default mints afresh). `Onboarding::Completion` claims it in Default and destroys any leftover in Sidecar. **A second browser on the connect step** — the laptop after the phone — used to mint a new credential and destroy the one the phone had just connected with; a pending row that has accepted an upload is now kept, and that session sees *"Already in Trio, and uploading."* in place of a password, with no other-device link (there is no plaintext to hand over).

**The setup screen** (`Onboarding::SetupOutcome`) runs **after** sign-in, while `users.setup_finished_at` is nil, and is the only thing allowed to set it. A polled frame, and **it never claims progress it cannot see**:

| Outcome | When | Bar | Says |
|---|---|---|---|
| `ok` | importing, or something has arrived | shown | *"Doing a little magic in the background."* with a beat per real event — hello, first reading in, bringing history across, settling |
| `waiting` | Default, nothing heard, under **10 minutes** | hidden | *"Still waiting on {AID}."* + **Enter Diaberry** |
| `refused` | Default, nothing heard, and a password was turned down since the screen started counting (`upload_credentials.last_refused_at`, §3.13) | hidden, greyed | *"The password in {AID} is not this account's."* + **Give me a new password** (`new_password`: rotates, ends the setup, lands on the profile with the plaintext shown once) · **I fixed it** (restarts the ten minutes). Checked before every import state: a phone knocking with the wrong password is the thing to fix, and the walk carries on regardless |
| `no-source` | Default, nothing heard, past 10 minutes | hidden, greyed | *"{AID} has not sent us anything yet."* + where the switches are — named per app (`Onboarding.upload_switch`: Trio has **two**, Allow Uploads and Upload Glucose, and with only the first on it sends status and treatments and never a reading; Loop has **none** — its screen is *Nightscout Login*, Site URL + API Secret + Login, and it uploads from the moment Login succeeds, so its sentence says *press Login*), **I turned it on** (restarts the ten minutes) · **Set this up later** |
| `nightscout-failed` | the import was refused | hidden, greyed | *"We could not reach your Nightscout."* + **Check the address** (re-opens the import step) · **Go in without history** (destroys the connection) |
| `import-quiet` | importing, and the job has written nothing for **1 minute** | hidden, greyed | *"Your history has not started arriving."* + **Enter Diaberry** (keeps the connection: the regular sync picks the history up from inside) |
| `restoring` | a backup is being put back (`Berry::Restore.running?`, §8.12.5) | shown, driven by the rows actually written (`done`/`total` while filing, the days added up while totalling) | *"Bringing your history across."* with a beat per phase — *Reading your backup · Putting back what you wrote · Bringing your readings across · Sorting your days by your time zones · Adding up your days · Nearly there*. The door stays shut: a diary half put back is not one to land on |
| `restore-slow` | the above, and the restore has said nothing for **1 minute** | hidden, greyed | *"Your history is taking a while."* + **Enter Diaberry** (it carries on behind you). A restore quiet for **ten** is not running at all (`STALLED_AFTER`) |
| `restore-failed` | the restore stopped | hidden, greyed | *"Your history did not come across."* with the restore's own sentence (never a value from the file) + **Try again** (`POST /onboarding/restore_again`: asks for it again from the file still staged, running at once) · **Go in without history** (`enter`, which **does not** touch a Nightscout connection: it was not the import that failed). With the staged file gone only the second is offered |
| `import-slow` | importing, running, and no new window for **1 minute** before two weeks are in | hidden, greyed | *"Your history is taking a while."* + **Enter Diaberry** (the walk carries on behind you) |

**The field behind the words** is twenty-eight blurred blobs and nine hot ones, each on its own seamless loop of five to sixteen seconds, under grain and a vignette; it is doing nothing useful, and that is the point. **The frame reloads with `refresh="morph"`.** A reload *replaces* a frame's children, and the field is inside the frame — so every three seconds every blob went back to its first keyframe and the whole thing visibly started over ("looks like something broken"). Morphing keeps the nodes that did not change, which the blobs never do, so their loops run on and only the sentence and the bar move; a stall arrives as a class on nodes that stay put, and the layers fade to grey over a second rather than cutting. **No berry on it**: green on that gradient it read as a stray, and the words are the screen. The frame, its poller and its `src` live in the partial rather than around it, so the page's first render and every reload answer with the same element.

An import that is wanted but not yet heard from is the **first second of every import**, and reads as `ok` at the first beat with the door shut — never as done. Reading it as done opened the door 130 ms after the account existed and dropped the person onto the diary's fallback panel while the walk ran behind them (a user report, 2026-09-10).

**After a restore** the clocks above start from the moment it finished, not from when the account was made: two hours on, a Sidecar account whose Nightscout walk the restore has just asked for and which has not yet written its first line would otherwise read as *"Your history has not started arriving"*. **The restore is checked before every import state**, as a refused password is: nothing else is worth saying while it runs, and when it ends the screen says what it always says (Default waits for the first upload, Sidecar watches its walk).

**The door opens** once two weeks are covered (`SetupOutcome::ENOUGH_DAYS = Nightscout::Backfill::TARGET_DAYS`), or when the backfill finishes, or when a first upload lands with nothing to import — whichever comes first. The number has been both seven and fourteen, and the reason it is fourteen is recorded so it is not moved again on one report: at seven the diary opened with the second week still blank, and since the page refreshes itself only once a minute the holes sat there (2026-09-10); the earlier complaint about waiting on a screen with nothing was a screen that read a queued import as finished and had no sentence for the wait, both fixed. **It counts days asked for, not days found** — a thin or empty Nightscout answers its two windows just as fast — and for a two-week import it is the moment the walk finishes; a longer one opens here and carries on behind you. **A walk silent for a minute** (`SLOW_FOR`, off the progress line's `updated_at`) before the door is reached becomes `import-slow`: *"Your history is taking a while."*, bar hidden, greyed, **Enter Diaberry** — offered, not opened, and the walk keeps running. The sentence is true of a slow Nightscout and a stuck one alike, because from here they look the same. Every stalled state offers a way past, because the alternative is a person stuck on a screen watching a bar that will never move.

**Closing the wizard behind you** (`refuse_once_an_account_exists`). Once the account exists the wizard is gone, but *how* it is gone depends on who is asking, because only one of the two answers is a secret. **Signed in: redirect to the diary.** Every step just answered is still in the browser's history, so Back walks into one — and there is nothing to keep from someone who already owns the account. **Signed out: 404.** Whether this deployment has an account is not a stranger's to learn (§6.1), so the answer stays "there is nothing here". The setup surfaces are the exception at both ends: they run after sign-in and stay reachable until `setup_finished_at` is set (the screen and its polled frame, `enter`, `recheck`, `new_password`, `first_reading` and `restore_again`).


### 8.2 Diary — calendar view

`DiaryController#show`. Data: `DayStat` rows + `day_tags` for the window; **no raw readings**.

**The screen keeps itself current while it is open.** A 60-second Turbo refresh, morphed in place so nothing flickers, jumps or loses its scroll position (`live-refresh`, §7.3). It runs only while the tab is visible — going hidden stops it, coming back refreshes at once — and a tick is *skipped*, never rescheduled early, while a dialog is open, a field has focus or a pointer is mid-drag: the next one tries again a minute later. While the first import is still running the panel below has its own three-second poller, so this one is not rendered at all. Nothing about the product's claim changes: the AID and Nightscout are still the live layer, and this is only the page stopping falling behind a server that is itself fresh to about five minutes (§5.5, §5.9).

1. **Period control (header):** ‹ › steps the window by its own length (forward disabled at today; **back disabled when no day with readings is older than the window** — someone two weeks into looping could otherwise walk back through a year of empty grids one fortnight at a time, and every one of them said a reading was on its way. The test is `History#anything_before?`, against the *whole* history rather than the previous page alone, so the arrow stays live across a hole and the days on the far side of one are still reachable. `Current.history` memoises the two min/max for the request, since all five windowed screens share this control), the label opens the **period dialog**: length chips (2 weeks / 1 month / 3 months), month + year dropdown menus, ‹ › month arrows, Mon-first mini-calendar where clicking picks the **first day** of the window (hover previews the span; future days disabled), preview footer ("Last 2 weeks · up to today" or "4 Aug – 17 Aug") with Cancel/Save. Save = Turbo GET with the new params. **The dialog opens on the month the window ends in** — not the month it began in, which put a fortnight over the turn of a month on the old sheet with today nowhere on it, and opened a three-month window three months back (a user report); and not on today either, because a window over last June should open on June. Only the first render decides: from then on the month rides in the URL as `cal`. **The calendar lights the window Save would build**, not the draft's own two ends — they are not the same once the draft reaches today, and the difference was visible and wrong: on a fortnight, pressing *1 month* left the fortnight lit while the chip, the preview and Save all meant the last thirty days, so the reader concluded they had to tap a first day as well (a user report; measured sixteen days short). A "Today" pill appears whenever the window doesn't end today.
2. **Desktop grid (≥700px):** Mon–Sun headers, leading filler cells, one cell per day: date label (day number; "19 Aug" form on the first cell and on the 1st of a month; today's date gets a pill ring), tag chips (truncated, removable ✕ + dashed "+" button, 18×18 — both only while hovered, and **both drawn as SVG rather than typed**: `✕` is U+2715, outside the `unicode-range` Figtree is served for, so as a character it came from whichever font the machine fell back to and sat where that font put it — the same trap as the rail's two carets (§8.6). The row is `align-items:center`, so the + keeps its own square instead of being stretched to the chip's height. `shared/_cross` is the one cross the three tag lists share), TIR% line (bold coral/violet when < 70%, colored by whichever of low/high dominates; today shows "% so far"), 3-segment stacked bar (coral/green/violet; today right-padded transparent for the unseen rest of the day, and a finished day with a gap of three hours or more (§3.7) right-padded `--warm-200` for the share of it the sensor never saw, the three colours scaled into what is left — the percentages are of the readings there *were*, so an unscaled bar would claim a coverage the day never had. The hollow says it alone: **the card carries no gap sentence**, because on a normal day there is nothing to say and on a broken one the day's own chart shows the hole to whoever opens it). Hover raises the cell (z-index) and shows the stats tooltip card: weekday title (+ "so far today" on today, and nothing on a finished day), In range/Low/High rows with dots, divider, Average glucose / Bolus / Basal rows, and a *"Click to zoom in"* pill. Click → `/days/:date`. Cells animate in with a small stagger (respect reduced motion). **A flight day carries a small ✈** after its date label (`Diary::DayCell#flight`), titled *"Flew to {City}"* or *"Flew home to {City}"*, on the date the clock before the flight showed as it left — read from the timeline (`Zones::Timeline#flights`), no readings. The phone calendar has no room for it and draws none.
3. **Tag popover (per cell):** the "+" opens *"What was going on?"* with the tag library as toggle pills (green when on) + Done. Every toggle immediately POSTs/DELETEs `/day_tags` (Turbo stream updates the cell chips).
4. **Bulk paint mode (≥700px):** the pen button toggles a panel under the tabs — **growing into place and collapsing on the way out** (`fold`'s `Panel`, §7.3): tag pills to arm (multi-select), hint (*"Pick one or more tags." → "Click or drag across days. Click again to take off."*), Done. While armed: cells show `copy` cursor, click toggles the armed tags on that day, mouse-down + drag adds them across cells (never removes mid-drag), green outline follows the hover. The Stimulus controller batches per-day requests; each completes independently.
5. **Phone calendar (<700px):** 7-column mini grid — each day: month abbr above the 1st/first cell, a 40px **TIR ring** (arc share = TIR, green ≥70%, else coral/violet by dominant side, grey for today-partial) around the day number, an orange dot when tagged. Tap selects (green ring highlight) and fills the **detail card** below: "{Weekday}, {date}" + big TIR%, stacked bar, Avg/Bolus/Basal rows, tag pills (butter style when on), and a full-width **Open this day** button. In paint mode taps apply tags instead.
6. **Right rail (§8.6 spec, no delta chips on this tab).**
7. **Empty states:** backfill still running → progress panel ("Bringing your history across.", then "{n} of {target} days so far." with a proportional bar — or, when the target is `EVERYTHING`, "{n} days so far." and **no bar**, since a bar measured against ten years sits near zero for hours and reads as broken; the source is not named, because in Default mode this same panel shows during the one-time history import). `empty_source` → centered dialog: *"There are no readings here yet. Come back after 14 days — Nightscout needs a little history before Diaberry has something to show."* with a "Check again" button (runs the probe + sync). Days without data inside a window render as muted cells with an em-dash.

   **A window paged away from today is a different silence** (`Diary::EmptyState`). The panel above is a promise that something is arriving, and over a fortnight that predates the account it promised an arrival that was never coming — the reader waits for readings that do not exist (2026-09-12). So when the window does not run up to today, the account has history somewhere, and the connection is settled (`status: "ok"`, or Default mode with no connection at all), the panel says *"Nothing in this period."* and then names where the days actually are: **before the start** → *"Your diary starts on {date} — this period is before that."* + **Go to your first day**; **after the last** → *"Your last reading was on {date} — this period is after that."* + **Go to your last day**; **a hole between the two** → *"There are readings before and after it, but none in it."* All three then end in the same green **Go to today** (`pill--primary pill--sm`, the dialog's Save size rather than the hero size, so it sits beside the outline pill instead of towering over it): the reader arrived here by paging back, and the shortest way home should not be the quieter button. Its href says `start: nil` out loud, or `default_url_options` hands it the start it is stepping away from and it points back at the empty page. Three guards keep the date honest: a window that *does* run up to today is a CGM that stopped this week, and keeps the connection's own status line and "Check again" rather than a fact about history; a failed import is not settled, because the day its walk died on is an accident of where it stopped, not the start of a diary (every failure path in `Nightscout::Backfill` writes the failure to the connection row, which outlives the six-hour progress cache); and an import still *running* owns every empty window including a paged-back one, because `DiaryController#importing?` asks only whether a walk is going and this window is empty — so the progress panel keeps polling while the walk reaches back towards it. The first day and last day come from `DayStat.with_readings` — two min/max over the aggregate table, asked only when a window is empty — and they ride in the diary's etag, since a sidecar import walks the first day backwards behind an open page.

### 8.3 Daily view (`/days/:date`)

Reads raw `glucose_readings`, `treatments`, and the basal series **for that one day only**. Header: ‹ back to diary (preserving window params), *"{Weekday}, {Month} {D}"*, right-aligned tag chips (removable) + tag-pen button opening the same tag popover. **Below 700px the head is drawn differently** — a Diary pill and a date chip in the app header, a short title with a ‹ › day pager on the title row, no tabs — and §8.3.7 describes it. The picker opens from the pen's right edge on every screen.

**It keeps itself current while it is open**, on the same 60-second morph refresh as the diary and under the same manners (§8.2, §7.3), so the trace, the now-marker and its pills follow the day rather than standing where the page was opened.

**It slides in from the calendar, and from nowhere else.** The `view-rise` the tab views carry in their own HTML (§7.2) is **not** in this page: a class in the page is replayed by the browser every time the page is rendered, so a reload of a day slid the whole view down and back for nothing. The move from the calendar into a day is what the animation is *for*, and the diary is the only page that knows one is happening — so `day-rise`, mounted on the diary, adds the class to the arriving day body at `turbo:before-render`: the last moment the diary is on screen, the first at which the day exists, and an event that does not fire on a reload or a cold load at all. Once per stay on the diary, because a day already in Turbo's cache renders twice and the second slide would move a page that is already sitting there. Nothing else grants it — the stepper's ‹ ›, the Today pill, a pattern's source row, a bookmark and a reload all arrive still.

**Today is live.** Every chart here is drawn across a whole 24 hours, so on today the right of the plot is a future that has not happened. `Charts::NowMarker` is the line between the two (`cut_minute`, nil on a finished day):

- A dashed `--ink-400` marker at the cut, on **all four** charts.
- **Pills** beside it, on today only, each a `<g class="now-pill">` of a rect and a text so no inline style is needed. **Glucose:** the value in its range colour, with the age as a qualifier — silent under 6 minutes, *"18 min ago"* from 6, and from **15** the age leads and the value greys to `--ink-400`. A reading at or above the sensor ceiling (**400 mg/dL**, where both Dexcom and Libre stop reporting a number) prints `HIGH` with *"above 22.2 mmol/L"* rather than inventing precision. The newest reading also gets a 5 px ring, so the eye finds where the day is up to. **On board:** IOB and COB in one pill (*"4.2 U | 18 g on board"*), each half only when it is above zero, and the whole pill only when the loop spoke within `GAP_MIN`. **Adjustment:** when an adjustment is running at the cut (§8.3.5, `AdjustmentLane#running_now`), a second pill **under** the glucose one names it — *"Exercise"*, the name only, the time and the numbers staying on the lane's card. Dashed in `--green-500`, the lane pill's hover look, because it is the same thing said louder: an instruction to the loop, not a measurement. Its text is ink, never a range colour, so a name beside a value never reads as a high. The two pills share a side of the marker, decided by the wider. Nothing running shows nothing: the usual settings have no name to show, and a *"Normal"* would claim a profile Diaberry cannot read. On a phone it is a second dashed chip in the heading, wrapping to a line of its own when it does not fit. **Basal:** the rate running at the cut, *"0.85 U/hr"*, no qualifier. **Bolus has no pill**: a bolus is an event, not a level, so there is nothing that is true *now* the way a rate or a value is.
- **When `Current.loop_light.stale?` every pill greys** (`now-pill--stale`) and the end circle goes `--ink-300`. The numbers are still the last ones we had; *now* is no longer a word we can stand behind.
- **On a phone the pills are not in the plot.** Below 700px the page shows the phone's own charts (§8.3.7) and the SVG pills above are drawn only in the desktop's and the tablet's tree. The same words are in the phone's reading block and headings: the glucose value is the big number, with its age and its greying; IOB and COB, the basal rate and the bolus total are in the headings of their plots; the adjustment running is the dashed chip beside *Now*. A `<text>` inside a plot stretched 2.2× tall came out a third of its width, and an HTML twin of each pill in the chart's heading was tried; both are gone.
- **The scrub stops at the cut.** `chart-scrub` takes `cut` as a value and returns no minute past it, on the pointer and on the tablet's drag alike (the phone's `day-phone` does the same, §8.3.7), so the guide never draws over a future.
- The date in the head gains a muted `today` qualifier on today (below 700px the title says *Today* itself, §8.3.7).

Up to four stacked, time-aligned SVG charts (x = the day's first moment to its last — 00:00–24:00 on an ordinary day, gridlines every 3 h, hour labels every three hours in the user's clock — 12 am…9 pm, or 00:00…21:00, §4.9; a day the clock changed on is drawn at its real length, below), plus the adjustments lane inside the first of them. They are numbered here in the order they were specified, not the order they are drawn: **on screen the order is glucose → on board → basal → bolus**, here and in the report's day-by-day rows. The on-board lane (4) sits second, where the design puts it, and basal comes before bolus because the background rate is the floor the doses read against — and on a day the loop reported nothing it is not drawn at all, leaving three. The adjustments lane (5) is not a chart of its own: it lives in the glucose block, between its tooltip and its hour labels, because it shares that plot's x scale and belongs to it.

1. **Glucose** (viewBox 1000×220): tint background, white target band between low/high — **one rectangle, the person's own range**, whatever the loop was told to aim at (item 5) — dashed guide lines + left axis labels at low/high/13.9, one dot per reading colored by bucket (r 2.6). Legend row of the 5 bucket dots ("low → high"). **A reading outside the 2.6–18 mmol/L scale is a caret at the edge, not a dot pinned to it** — `^` at the top, `v` at the bottom, in the reading's own bucket colour. A pinned dot says 18.0 when the sensor said 24, and three of them in a row would read as a plateau the day never had. The top of the scale is labelled `18+` (`324+` in mg/dL) **only on a day something went past it**, so an ordinary day's axis is the three guides it always was.
2. **Bolus** (1000×120): baseline, one bar per dose (width 7, automated 3, min height 2), axis labels max/0. The bars scale to the day's largest dose **including the automated ones** — scaling to the manual doses alone drew an SMB taller than the bar it was measured against on a day the loop did most of the work. Header note **"{units} U"**, and **"{units} U so far"** on today: one number, every unit that went in. A count of doses is a fact about the pump rather than about the day, and on an AID the automated ones make it a number nobody could act on.
3. **Basal rate** (1000×110): step path + area fill from the §5.7 segments, note "{units} U delivered". **The axis follows the day**: `ceiling` is the day's maximum rate rounded up to a half unit, never below 0.5. A fixed 2.6 drew a flat line along the floor for anyone whose basal never passes 0.4, hiding the shape the chart is there for.
4. **Insulin & carbs on board** (1000×100, drawn second): the loop's own figures (§4.8, §5.8), resampled onto a 5-minute grid across 00:00–24:00 — each grid minute takes the **nearest** sample within 15 minutes, so the value shown is one the loop actually reported rather than an interpolation between two. IOB line `--blue-500` at 2; COB line `--butter-bar` at 1.6 over a `--blob-butter` fill at 60%. Legend dots right of the title. Title and content follow `counts_carbs?` (§4.8): with it off the lane is **"Insulin on board"**, with no COB series and no COB legend dot.

   - **Not drawn at all when the day has no samples** (`Charts::OnBoardLane#any?` is false) — no chart, no legend, and no IOB/COB slots in the tablet's scrub bar, and none in the phone's headings. `data-chart-scrub-onboard-value` is `[]`.
   - **A shared zero line.** IOB scales to `[min(0, floor(trough)), max(4, ceil(peak))]` and COB to `max(60, ceil(peak/10)*10)`. The floors — **four units and sixty grams, an ordinary meal's worth** — are what keep a quiet afternoon looking quiet: without them one small correction filled the plot and every day looked like a crisis. The negative half is unchanged, so a day with a negative stretch moves the zero line up off the baseline and draws insulin debt beneath it. A day that never went negative has `bottom = 0`, the zero line back on the baseline, and geometry identical to before. COB keeps its own ceiling — `max(10, ceil(peak/10)×10)` — but grows upward from that same zero line, and its tint closes along it.
   - **Gaps break the path.** The series may hold nulls; each run of two or more consecutive grid points is its own `M … L …` subpath and a lone point draws nothing. No straight line across an hour the loop was silent.
   - Neither axis is labelled: the question the lane answers is *when* insulin and carbs overlap, not how many units one gram is worth, and the scrub gives the numbers.

5. **Adjustments lane** (`Charts::AdjustmentLane`, viewBox 1000×`rows × 15`, drawn inside the glucose block between its tooltip and its hour labels): a thin row of dashed pills, one per therapy adjustment, spanning the hours it was active. Before this the screen said nothing about when the loop had been *told* to behave differently, so a flat afternoon at 8 mmol/L looked identical whether it was an exercise target or a coincidence. Read-only, and it asks nothing of anybody — the data has been arriving all along (§5.6).

   - **Geometry.** The plot's own x scale, so a pill's edges line up with the clock. Pill height 10, `rx` 5 (fully round), rows 15 apart — one pill height and one 5 px gap each, so the last row's gap is what holds the hour labels off. Overlapping runs **stack into rows**: a pill goes in the first row whose last pill has already ended, with a 2-minute tolerance so two runs that merely touch share a row. The lane grows downward and never overlaps the plot.
   - **Style.** `fill: --tint-cool`, `stroke: --green-200`, `stroke-width: 1`, `stroke-dasharray: 2 4`. The dash is deliberate: these are *instructions to the loop*, not measured data, and dashed reads as "requested, not recorded" against the solid trace. Hover goes `fill: --surface-hover`, `stroke: --green-500`, dash kept — a step **warmer**, never darker or greyer, and no scale, no shadow, no transition. Both states are CSS, so the hover costs no JavaScript.
   - **Clipping.** A run that started before midnight is clipped to 0; one with no end time is drawn to the day's end (1440 on an ordinary day, §8.3.6), **on today too** — the now-marker already says where the day has got to, and stopping the pill there would say the adjustment stopped. A run that ended before midnight, one that has not begun yet, and one cancelled down to no minutes at all (AndroidAPS patches a temp target's duration to the minutes that actually ran, which can be none) each draw nothing rather than a pill of no width.
   - **Position.** `.adjust-lane` is `margin-top: -2px; margin-bottom: 6px` — it belongs to the graph, not to the labels. With no adjustments the element is **not rendered at all** and the hour labels tuck up under the trace; there is no "no adjustments today" message, because absence of pills is the message. `.chart-hours` keeps its 46 px left offset as its own `padding-left`, never inside a `padding` shorthand beside a value that varies: a missing value collapses the shorthand and slides the whole timeline left. `.chart-block--laned` marks a day that has a lane and is the only thing that changes the labels' `padding-top`.
   - **The target band does not follow it, and nothing else on the plot does either.** The band was drawn in runs for a while, its ceiling rising for exactly the minutes a run carrying a target was in force, with a dashed `--green-500` line along the top of each raised run: an hour spent at 9 mmol/L during a walk you set an 8.0 target for is not a drift towards high, and the band is the one thing on that chart that answers *"was I in range"*. **Built, looked at, and taken out** — on the graph it read as a notch cut out of the plot, and a step with a dashed edge across the middle of the trace was worse to read than the thing it was correcting for. What it was saying is what the lane under the plot already says, in the place where instructions to the loop belong. So the glucose chart draws **one white rectangle from the top of the person's range to the bottom**, the way Patterns, the range preview, the AGP, the profiles grid and the report's day pages all draw it, and `Charts::DayTrace` has no way to be told a target — no `targets:`, no `band_segments`, and `Charts::AdjustmentLane` hands nothing to it.

   - **Two families, and only two.** `TEMPORARY TARGET` for `temp_target`; `ADJUSTMENT` for `override` **and** `profile_switch`. The data still tells the last two apart and the UI deliberately does not — both are the loop being asked to dose differently, and a third name would be a third thing to learn.
   - **The hover card** is a new partial in the `.chart-tip` shell, so an adjustment's explanation reads as a member of the glucose tooltip's family rather than a new component. Top to bottom: the kind as a quiet uppercase eyebrow, the name as the headline, the time as a caption, a hairline, then the metric rows. **Duration lives in the metric rows**, not as a suffix on the name — it is a number like the others. Rows are conditional, because an adjustment is only as detailed as the document behind it: `Duration` unless open-ended; then `Target` and `Insulin` for a temp target, or `Insulin`, `Target` and `Time shift` for the other two; and `Ends — no end time set` in place of `Duration` when there is no end time. **No separate sensitivity or carb-ratio rows**: no app sends them, and Loop's `insulinNeedsScaleFactor` and AndroidAPS's `percentage` are both one number, which is `Insulin`.
   - **Copy** (all of it in `Charts::AdjustmentLane`, so the card, the tablet's bar and the phone's popup cannot disagree): an en-dashed range with the meridiem printed once when both ends share it, `5:20 – 6:50 pm`, and twice when they do not, `10:30 pm – 12:30 am` — on the 24-hour clock simply `17:20 – 18:50` and `22:30 – 00:30` (`Clock.span`, §4.9); `1:20 pm onwards` with no end time; `, from yesterday` appended when the run began the day before; `1h 30m` / `2h` / `45m`, never decimal hours; `70% of usual`, never a bare percentage; targets through `Glucose::Units`, a Loop range as `5.5–6.7 mmol/L` and a pair that rounds to one number as that number.
   - **What it reads.** Yesterday and today from `treatments` on the `(day, occurred_at)` index — a finite run crosses midnight — plus **one** `ORDER BY occurred_at DESC LIMIT 1` for the most recent `indefinite` run up to **30 days** back. A Loop override still `indefinite` in the database is still running, because ending one re-POSTs a finite duration, and Trio's "indefinite" is a literal thirty days. Two days of rows and one indexed lookup, so §11's rule against multi-day raw reads holds. `#etag` joins the day's `fresh_when`, because `day_stats` knows nothing about adjustments and nothing else in that key would notice one landing.
   - **Not drawn on the report's day pages** this round: the report has no hover, so a pill there would be a shape with no explanation.

Interactions: desktop ≥860px — per-chart hover tooltip + vertical guide (glucose: time + colored value; bolus: nearest bar within 26px, time + units; basal: rate + segment span; on board: both series at the pointer, **interpolated** between samples rather than snapped, since that one is a continuous curve rather than a set of events — negatives render with a typographic minus, and a pointer inside a gap gets no card at all, while a COB the loop did not report reads "—"). **A pill wins over the scrub**: entering one fills the adjustment card and suppresses the glucose crosshair and readout for as long as it is hovered, and leaving hands the scrub back; and the pointer only drives the glucose readout while it is **inside the plot**, so a y below the plot's bottom edge — the pill lane, the hour labels — clears it. Before that second rule, mousing along the pills kept scrubbing glucose behind the card. Touch uses the same y test. From 700 to 859px — the **scrub** (below 700px the phone has its own reading block, §8.3.7): touch-drag anywhere across the chart stack shows a sticky readout bar above (time · glucose colored by bucket · bolus within ±15 min · basal rate · IOB and COB where the day has them · the name of the **adjustment** running at that minute where the day has one), tap the bar to clear; hint text *"Drag across the charts to read your day."* until first use. The hover card is `display: none` under 860px — there is no room for one, and the name is the half that answers the question. Below 700px a tap on a pill opens the same words as a popup (§8.3.7).

**How tall a chart is.** An SVG that keeps its viewBox proportions is as tall as the screen is wide, which on a narrow screen made the glucose plot 71px and the basal 35px — a day squeezed into a ribbon, with no room for a finger. So each plot carries `preserveAspectRatio="none"` and CSS gives it an `aspect-ratio` where the shape of the screen calls for one:

- **Below 700px:** this tree is not shown. The phone draws its own charts at heights of their own (§8.3.7). These plots were stretched 2.2× tall there for a while, which squashed text, ovalled dots, forced the axis numbers off and made a line three times heavier where it ran flat; that is why the phone has its own drawing and not a squeezed copy.
- **Shorter than 560px (a phone on its side, still 700px wide or more):** laid down instead — glucose 1000×180, on board 1000×84, bolus 1000×100, basal 1000×92 — so the whole glucose plot is on the first screen. The axis numbers stay; a fifth of a squash is something type can wear.
- **Otherwise:** the viewBox decides, and `preserveAspectRatio` changes nothing.

The report's charts are never restretched: a document is read at the width it prints at.

Right rail: same tiles, computed for this single day ("Insulin that day").

#### 8.3.6 A day the clock changed on

A date lasts what the clock made of it (§4.4): 23 and 25 hours on the two DST days, anything from 0 to about 49 around a flight. `Zones::Day` (`Current.zones.day(date)`, a port of the time zone design's `tzDay`) is what the view draws from, and its copy lives under `zones.day` in `en.yml`.

- **Elapsed, not clock.** Every chart places things at the **elapsed** minute — minutes since the date began — across `day.length`: `Charts::DayGeometry.x(minute, length)`, the trace, the bolus bars, the basal path (`real_length: true`), the on-board lane, the adjustments lane and the now-marker. The basal schedule is still *looked up* by clock minute. On an ordinary day elapsed and clock are the same number and the page is byte-for-byte what it was; a test holds it. The report's day pages keep the nominal 24 hours (their charts are built without a `day:`).
- **Ticks.** An ordinary day keeps `days/_hour_labels`, which Patterns and the AGP share and which stay 24 fixed hours. Any other day draws `days/_day_ticks`: every 3 h up to a 30-hour day, every 4 h to 40, every 6 h beyond, each labelled with what the wall clock read there, and a `+1` / `−1` superscript (9.5 px, `--ink-600`, 600, titled *"The next date, local time"* / *"The date before, local time"*) when the clock was on another date. Gridlines follow the ticks. The strip is SVG with percentage positions and no viewBox, so it keeps its size and needs no inline style (§6.2).
- **The jump marker.** One round 28 px badge on the glucose plot's top edge where the clock changed — ✈ flight out, a landing plane for a flight home, a box for a move, a sun when summer time starts and a snowflake when it ends; one neutral treatment for all, told apart by the icon. A day with a flight and a DST change shows the flight. Hovering it draws a dashed line down the plot and opens a card in the `.chart-tip` shell: the kind (*Travel*, *Back home*, *Moved*, *Summer time*, *Winter time*), the title (*"Tokyo time from here"*, *"Summer time starts"*, *"Summer time ends"*), when (*"08:00 became 14:00"*, *"… the day before"*, *"… on 2 Jan"*, with *Midnight* for a clock that read 00:00 at the day's very end), then *Clocks* (*"forward 7 h"*, *"back 3 h 30 min"*), *This day* (*"29 hours"*), and as they apply *Before*, *Skipped*, *Next*, *Started* (*"At the jump"*) and *Date* (*"Stays 2 Jan until midnight"*). While it is open the glucose readout keeps out of the way. The badge is SVG in CSS pixels over the plot, so it stays round however the chart is stretched.
- **The scrub** reads `day.scrub` — the length, `[elapsed, wall]` segments and the other dates' labels — and writes what the wall clock said, with *"· 1 Jan"* after it while the clock was on another date (the design's `dclk`). `controllers/clock.js` is still the only formatter.
- **The zero day.** A date the clock jumped over (the date line, eastward) has no readings and no charts: *"You skipped 30 Dec"*, *"You crossed the date line, so your clock went from 29 Dec straight to 31 Dec. All your readings are there, on those two days."*, and ‹ / › buttons to those two dates. No rail: there is nothing to sum.
- **The day pill.** On a date spent wholly on a trip's clock, *"{City} time"* with a clock glyph sits beside the date, titled *"You were in {City} this day. Times are {City} time."* Not on the day of the flight, which has its marker, and not on a zero day.

#### 8.3.7 The day on a phone

Below **700px** — the line the app already calls a phone (§7.2) — the day view is drawn for a thumb: a frame around the charts, and a second drawing of the charts themselves. From 700px up nothing changes: a desktop, a tablet and a phone held sideways (wider than 700px) keep the header, the tabs and the charts of §8.3 to §8.3.6. Where the two differ the page carries both and CSS shows one, the way `days/_now_chip` has always carried the same words twice. What Turbo replaces by id is never drawn twice: `days/_tags` is one element, restyled.

- **The header.** `[Diary] [calendar  Aug 19] ........ (avatar)`. The **Diary pill** (`days/_phone_bar`) goes up to the diary keeping the window; the **date chip** is the same plain visit to `?pick=1` that the desktop stepper's label makes, so the picker, its frame and the page's etag need nothing of their own. The chip says *"Aug 19"*, and *"Aug 19, 2025"* when the year is not this one. The desktop stepper (`‹ Mon, 28 Sep ›` and the Today pill) stays in the page, hidden. Pills are the height of the diary's period pill (37px, `--pill-h`), so the header ends on the same line on both screens and a phone moving between them sees nothing shift; the finger's 44px is an invisible `::after` above and below each pill, as the avatar's is. Drawn icons and chevrons, no typed glyphs (§8.2).
- **The Diary pill wears the design's ‹**, a drawn chevron before the word, as the design has it. The title row's pager has two more, ‹ and ›, for the day before and after, and the place and the word tell them apart: one is in the header beside *Diary*, the others are round buttons beside the title. (An earlier version dropped the chevron from the Diary pill and drew a grid icon, to keep a ‹ from meaning two things; the design's pill is the one that was asked for.)
- **The tabs are not drawn.** A day is not a section, and the Diary pill is the way up (`.shell--day`, from `content_for :shell_class`). The desktop keeps them.
- **The title row** is a grid of the title, a **day pager** and the tag pen. The title is *Today*, *Yesterday* or the weekday (`DaysHelper#day_short_label`) — the date is in the chip beside the Diary pill — and is a link to the same picker. The pager (`days/_pager`) is two 44px round buttons, ‹ the day before and › the day after; **› goes dead on today** (`aria-disabled`, dim ink, no link), as the diary's ‹ does when there is nothing earlier. Without it a step to yesterday was a trip through the calendar. The tag button is 44px around its 15px glyph. The chips take the row below, from the left, **only when there are any**; the rows are numbered rather than named, because a named second row keeps its gap when it is empty. The word *today* and the round back button of §8.3 are not drawn here, the title and the Diary pill having taken their places. The trip pill (§8.3.6) stays under the title, on the left.
- **The picker keeps being the popup it is**, not a bottom sheet. Its arrows are drawn like the page's others (`days/_chevron_glyph`): the month steps in every calendar (`.month-step`: the two pickers, the time zone window, Therapy's two) and the caret of the month and year menus, which is the same chevron turned down. No typed ‹ › ▾ anywhere in them (§8.2). Its foot gains a full-width **Today** link, in the picked day's green, when the day shown is not today (`.dialog__today`), because the phone header no longer has the pill; the desktop stepper has it, so the link is hidden from 700px up.
- **The avatar** keeps its 28px look and its ring, and gets a 44px tap area on every page below 700px: an invisible `::after` around the 32px the button is, so the way to the profile is not a 32px target.
- **The skipped date** (§8.3.6) keeps its two buttons and draws no charts, as before; they are 44px tall here. The pager beside the title steps to the dates either side.

**The charts, drawn again.** `days/phone/_charts` is the page's second tree, built from `Charts::PhoneDay` (plain Ruby: the window, the percentages, the paths, the idle words) and shown below 700px, where the desktop's `.day-charts--wide` is hidden. The desktop's drawing is a 1000-unit viewBox stretched 2.2× tall with `preserveAspectRatio="none"`, which squashes text, ovals dots and forced the axis numbers to be dropped; this one has none of that.

- **Two kinds of SVG, and nothing else.** Anything round or written (dots, the ring, carets, guide labels, the badge, the axis) is SVG with **no viewBox**, positioned in percent, so it keeps its shape and its size at any width. Only the on-board and basal paths live in a viewBox (1000 × 100, stretched), with `vector-effect="non-scaling-stroke"`, so a line is one weight. Plot heights are pixels, the same on every phone: glucose 170, on board 84, basal 48, bolus 52. The tree shares **no class name** with the desktop's (`.phone-*`, `.day-phone*`) and has **no ids**, because tests count `.chart` and the rest on the other tree and `days/_tags` is drawn once.
- **Today is drawn "so far".** From midnight to the next three-hour mark after now, never under six hours (`min(day.length, max(360, (cut / 180 + 1) × 180))`), so the newest reading is never on the right edge; the window grows by a step at 03:00, 06:00 and so on. **A finished day is whole. So is a day the clock changed on — today included**: the badge, the `+1` / `−1` ticks and the skipped or repeated hour only make sense across the whole axis, and those days are rare. A whole day on a trip's clock has one offset end to end, so it is an ordinary day: drawn "so far", in that city's time. Every position is an **elapsed minute** on `Zones::Day` as a share of the window; clock text is written from the day's segments. Nothing is drawn to the right of the line for now: not a dot, not the loop's numbers, not the basal schedule.
- **One time axis**, under the bottom plot: the hours from `Clock` every three hours (every six when the window is over 21 hours), or on a day the clock changed on the day's own `Zones::Day#ticks` with their `+1` / `−1`. **Labels never touch**: on the narrowest phone (a plot about 296px wide) every second, third or fourth label is dropped until the rest are evenly spaced with room between them — "00:00" and "03:00" are 34px each on a 24-hour clock, and a 30-hour day has a label every 30px — and of the ways to drop them, the one that keeps the most `+1` / `−1` wins, since those say which date the clock was on. Hairlines follow the labels that stay. **One dashed cursor** runs the whole height of the stack — at the line for now on today, under the finger while one is down, absent on a finished day at rest — **unbroken** through the plots, the lane, the headings and the gaps between them, and cut only by a value. So each plot is two layers on one box: under the line, the range, the hairlines and the guides; over it, on the **glucose** plot, the dots, the ring, the badge, the lane's pills and the numbers (a heading's words sit on a ground of their own, a few pixels wider than the text). **The basal, bolus and on-board plots keep both layers under the line**, their paths and bars, so that it is seen crossing them; a value is what cuts it, and those plots have none in the drawing. A heading row is blank but for its words, so the line shows between them.
- **Glucose** on the fixed 2.6 to 18 mmol/L scale (§8.3.1) so that days stay comparable, with a little air above and below; the white band is the person's own range (§8.3.5); guides at low, high and very high, labelled at the right edge at 12px; one dot per reading, **thinned only where neighbours would sit under about 3px apart** (the finger can still land on every reading); a reading off the scale is a caret at the edge, and the top is labelled `18+` only on a day something went past it; on today a ring on the newest reading, grey when the loop has gone quiet or the reading has gone old. The badge for a clock change is the desktop's, with the glyph's path data in one partial (`days/_jump_icon`); a tap on it opens the popup below.
- **On board** is the loop's own numbers and only those (§8.3.4, AGENTS.md): no samples, no plot and no heading. Its heading is *On board*, or *Insulin on board* with carbs off, with one value. **Basal** and **bolus** are the desktop's, in this idiom (their keys the same block, in the basal and the bolus blue, and the bolus heading names the dose under a finger): the basal step line and tint on the day's own ceiling; each dose a vertical line whose stroke width is the bar's width in pixels (5 manual, 3 automated) and whose height is its share of the day's largest dose, automated included (§8.3.2).
- **The reading block** above the plots: the big number at 42px, the unit, the low-to-high legend, a line saying what the number is, the adjustment running at that moment as a dashed chip (a button on today at rest, a label while a finger reads),. There is no hint text on the phone: the tablet's bar says *"Drag across the charts to read your day."* until first use, and the phone's does not. At rest **today** says the newest reading — *Now*, then *"18 min ago"* from 6 minutes; from 15 the age leads and the number greys; a reading at the sensor's ceiling (400 mg/dL) says `HIGH` and *"above 22.2 mmol/L"* — and the adjustment running at the cut. A **finished day** says its average, labelled *Day average*, and no adjustment. The number is coloured by its range through `data-tone` (the CSP allows no inline style); a quiet loop or an old reading greys what claims to be now (`data-stale`), but not while a finger is reading the past.
- **The headings carry their own value.** *On board*: IOB and COB (each only when above zero and the loop has spoken lately, on today; the keys *IOB* / *COB* on a finished day). *Basal*: the rate now and the units so far on today, the day's total (*"22.7 U delivered"*) after. *Bolus*: *"9.0 U so far"* on today, the total after, *"no boluses"* on none. *Glucose* has the big number.
- **A finger reads the minute under it.** Pointer events with `touch-action: pan-y` (§7.3): a horizontal drag is the app's, a vertical one is the browser's and ends the read with a `pointercancel`; lifting ends it too. A mouse reads by hovering, so Safari's responsive mode behaves like a finger. The minute is the window's share under the finger, **refused past the cut** (nothing to read in a future that has not happened) and **snapped to the reading within 15 minutes of it**; with none within that, the number is `—`, the line says *"no sensor data"* and there is no ring. Everything is then read at that minute: the number and its colour, the time written as the desktop's card writes it (*"7:05 am"*, *"· 1 Jan"* while the clock was on another date), the adjustment running (the last to start wins), IOB and COB interpolated between the loop's samples with a typographic minus, the basal rate and units so far, the doses so far, and the dose nearest the finger highlighted and named **in the Bolus heading** (*◆ 5.3 U · 15.1 U so far*), the way Basal's heading names its rate: the plot carries no number of its own. Lifting puts back the words the server wrote, from `data-idle` attributes, read afresh each time because the page is patched in place every minute and the window moves at each three-hour mark. **The live refresh waits** while a pointer is down (§7.3), as everywhere.
- **The adjustments lane** (`days/phone/_lane`, `Charts::AdjustmentLane#pills_in(window:)`), under the glucose plot and **not drawn at all on a day without adjustments** — absence of pills is the message, and no strip is left behind. The same runs and the same single look as the desktop's (§8.3.5): dashed pills, fill `--tint-cool`, stroke `--green-200`, a press a step warmer. A pill is a share of the window, 14px tall in a row 30px high, in SVG with no viewBox so its ends stay round; overlapping runs stack into rows, packed again over what the window leaves (a run the window cuts off does not leave an empty row). Clipped as the desktop clips: a run from yesterday starts at 0, one that ended before midnight, has not begun, or was cancelled down to no minutes draws nothing, and **one with no end time runs to the right edge of what is drawn** — on today too, since stopping it at the line for now would say it had stopped; its popup says *no end time set*. A run narrower than 12px on the narrowest phone is drawn 12px wide, left-aligned where it began.
- **A tap opens the detail popup.** A pill, the clock change's badge, and on today the chip naming what is running each carry what the popup says (`data-detail-*`: the kind as an eyebrow, the name, the time, the rows under the rule), the very strings the desktop's hover card is built from, so the card and the popup cannot disagree. The hit area is the whole row and at least 32px wide (two transparent rects: the pill's width and a 32px one centred on it); the badge's is 44px round. One `<dialog class="dialog dialog--detail">` on the page, in the family the picker belongs to — **centred, not a bottom sheet** — empty until `day_phone#openDetail` puts the strings in as text nodes. Its close button (44px), Escape and a tap outside close it (`dialog` controller), a Turbo render closes it, and **the live refresh skips a tick while it is open** (§7.3). A press that lands on a pill or the badge is a tap and does not begin a read; a read in progress makes the chip a label, and the chip cannot be tapped on a finished day or when nothing is running.
- **The summary cards** under the charts are the rail's own tiles (`shared/_rail`), restyled below 700px and nothing else: one column, 12px apart, at least 60px tall each, time in range as the one big number among them (`--fs-42`) with its tap to open the breakdown unchanged. They keep the conditions they have always had — carbs only when counting (§4.8), automated only for a loop — which is why the prototype's always-drawn *Carbs 0 g* is not built.
- **Printing** is the desktop's drawing whatever the page area works out to (A4 less its margins is about 688px): the print stylesheet hides the phone's tree and shows the long date.
- **`controllers/day_series.js`** holds what both controllers read a day through — the interpolated on-board lookup, the adjustment running, the basal segment and units so far, the doses so far, the nearest reading, the clock on the wall and its date suffix, the range a value fell in, glucose and insulin formatting — as pure functions of a series and a minute. `chart_scrub_controller` (the desktop and the tablet's bar) and `day_phone_controller` both call it, and `controllers/clock.js` remains the only place a minute becomes text.

### 8.4 Patterns (`/patterns`)

Same window control as the diary. Reads raw readings for the window (≤ 92 days) once, plus `day_stats`.

**The card's form never leaves the frame.** Saving a *new* run used to break out with `data-turbo-frame="_top"`, because *"Experiment started"* is drawn above the card, outside the frame — so it snapped the card shut and took the page to the top with it. The line rides into the frame as a stream now (see below), and saving shuts the card the way Cancel already did: the press carries `data-accordion-closes="experiment-form"`, so the panel collapses before the swap brings the new run's row in its place. Saving an **edit** names nothing — its panel stays open and only the form inside it goes. Never `data-turbo="false"`, which switches Turbo off for **everything inside the form** — and Cancel is a link inside the form, which is why cancelling an edit once reloaded the whole page (a user report).

**The line that has to land outside the frame rides inside it.** `shared/_experiment_stream` sits at the top of every frame a run can be started from — `patterns` here, `therapy_sheet` in §8.11.3 — and on a frame request it renders a `<turbo-stream>` aimed at `#experiment_line`, a slot that is always in the layout. A `<turbo-stream>` does its work when it is connected to the document, whatever brought it there, so it arrives with the frame and lands above the card. It is rendered even when there is nothing to say, which is what clears the line an earlier save left. This is the one mechanism that lets every *"Experiment started"* door stay in its frame.

**Everything the tab answers for itself is one turbo frame** (`patterns`, inside `view-rise` rather than around it, so the card's entrance does not replay): a claim opening onto its days, *See all N days*, *Ignore*, a run, the create card, the history behind the clock, and each run's Edit/Stop/For longer/Archive. All of them were whole-page visits to a different URL, so the tab went back to the top for every press — a user report, and the same fix as §8.7, §8.9, §8.8.4 and §8.11.2. `accordion` (§7.3) grows what arrives and folds the rest.

**Four things leave the frame, each for a reason.** *Hide these days* / *Show these days* and the filter chips carry `data-turbo-frame="_top"`, because the filtered day set is what the **rail** counts and the rail is outside the frame; *Ask about this* and *On my list* are `_top` because they are meant to land on the appointment desk; a source row is `_top` because a day is another page; and filing a question from a run is a plain form (`data-turbo: false`) because it, too, is leaving for the desk. Everything else stays in — **saving an experiment** included, since §8.4.3's stream carries its status line into the frame with it.

1. **Hidden-tag filter:** "Hide these days" (see 4 below) adds `hide[]=Tag` params. Active filters render as removable chips at the top ("Sick days hidden ✕"). All sections on this screen **except** "What your tags explain" compute over the filtered day set; the rail too.
1b. **The TLDR card (§8.4.1):** the first thing on the tab, above the insights and carrying no section header of its own — it reads as the answer, not as a section.
2. **Insights list:** under the SectionRule *What's true right now*, up to 3 insights from the engine (§9), each a dot + bold claim + quiet detail, plus an **"Ask about this"** link when the insight has an `ask` template — clicking creates a `Question` (idempotent; label flips to "Added to my questions").
3. **Your day, in four parts:** Night 12 am–6 am, Morning 6–12, Afternoon 12–6, Evening 6–12. Tile per part: label, hours (written when the tile is, in the user's clock: `12 pm – 6 pm`, or `12:00 – 18:00` and `18:00 – 24:00`, §4.9), big TIR% (green ≥70, else coral/violet by dominant excursion, butter background when off-target), note "mostly in range" / "runs low" / "runs high".
4. **Your week:** 7 bars (Mon…Sun), height = TIR% for that weekday across the window, colored by the same rule; % above each bar.
5. **What your tags explain:** for every tag used in the window: chip + "{n} days", **TIR on tagged days** vs "{x}% on the other days", colored green/orange by direction, and the **Hide these days / Show these days** toggle → updates `hide[]`. Empty state: *"Tag a few days in your diary and this is where you will see what they explain."*
6. **Hour by hour:** mode pills **Usual range** (p10–90 + p25–75 + median) / **Full range** (adds p0–100 layer); Mon–Sun toggle chips filter which weekdays feed the slots (at least one always on). 48-slot layered bar chart per §4.5 with target band, axis labels at low/high/13.9 (2.2× taller and label-free on a phone, per §8.3). Hovering a slot opens the card above it: time span, median (bold green), "usually X to Y" or "lowest X, highest Y". Dragging a finger across it does the same by looking up the slot under the finger, and under 860px that card is a bar across the top of the plot rather than a floating one — laid over the plot, so the chart does not move out from under the finger reading it. **While nothing is being read, that band says how to use the chart** (*"Drag across the chart to read a time."*, `patterns.hour_by_hour.hint`) rather than sitting empty above it. **On a phone the plot runs edge to edge**: the 46 units it is inset by are for axis numbers, which a phone does not draw, so the drawing is made that much wider and pulled back by the same amount (`.hour-chart .chart`, under 700px), and the weekday chips spread across the full line — Monday's edge is the plot's left, Sunday's its right, and the readout bar above spans both. **The time labels under it start at 4.6% of the width** — the 46 units of the drawing's 1000 that the plot is inset by — so they sit under their gridlines at any width (a fixed 46px put every label 30px right of its line on a phone and ran "00:00" into "03:00"); the daily view and the report's AGP share the row. Footnote "{period} in view". **The pills and the chips are answered with this section and nothing else** — they navigate the `hour-by-hour` frame, and the controller renders that partial alone when Turbo asks for it by name (§11.6b). The whole page for one chip ran twenty-one rules, the tag explanations and the experiments to redraw a chart that takes 5 ms to build: 400 ms, 31 queries and 86 KB at ninety days, so the browser could keep 35 KB and throw the rest away. As a frame it is 20 ms, 5 queries and 35 KB. No ETag on that path: the chart a tap asks for is by definition not the one already on screen, so the key would cost the queries to build it and buy a 304 that never comes.
7. **Right rail with delta chips (§8.6):** on this tab each tile shows its ± chip vs the previous window, hover/tap opens the explainer tooltip with the recommendation text ("+4 against the 2 weeks before, when it was 68%. Better. Aim for 70% or more." etc.).

#### 8.4.1 The TLDR card

The tab used to open straight into the pattern list, which is correct and asks the reader to assemble the summary themselves. It now opens with one card that answers *how am I doing?* in three lines, with the pattern list underneath it as the detail.

Left to right: the **seal** (the Diaberry mark as a small medal, tinted by state), a one-word **pill** on its lower edge, the **headline** and **facts** line, and **three bars**. `Insights::Tldr`, rendered by `patterns/_tldr` and `patterns/_seal`.

**There is no score.** An earlier design put a number out of a hundred in a ring. A grade is a judgment about a person, it invites them to feel bad about a number they cannot directly move, and it hides which input changed. The card communicates a *direction*, and the clinical numbers appear as facts underneath rather than as ingredients of a grade.

**Inputs.** Two `day_stats` aggregates — the selected period (filtered, as every section on this tab is) and `Window#previous` — plus both windows' `hourly` columns (§3.7) for the lows. No raw readings on either side (§11.2). The card is not rendered when the period holds no readings; the tab's existing empty panel stands.

```
Δtir = A.tir − P.tir      Δlow = A.pct_low_total − P.pct_low_total      Δcv = A.cv − P.cv
```

**State**, from three thresholds rather than a composite (`Insights::Thresholds`, §9). A weighted sum can say CHANGE because the sensor was off, and nobody can explain it:

```
good = Δtir ≥ +3 || Δlow ≤ −2 || Δcv ≤ −4
bad  = Δtir ≤ −3 || Δlow ≥ +2 || Δcv ≥ +4

:cant_say    when sensor wear < 70% or fewer than 7 days with data
:no_before   when the previous window holds nothing
:change      when bad          (bad is tested before good: more lows must not be hidden
:improvement when good          by a rise in time in range)
:stable      otherwise
```

A nil CV (no readings on one side) is a delta of zero: a number that is missing has not moved.

| state | seal | pill |
|---|---|---|
| improvement | `--green-500` | IMPROVEMENT |
| stable | `--ink-400` | STABLE |
| change | `--status-amber` | CHANGE |
| cant_say | `--ink-400` | **none** |
| no_before | `--ink-400` | **none** |

Three states, none of them negative. There is deliberately no "worse" or "off track": when things move the wrong way the card says something is *changing* and points at what changed, which is also the only actionable framing. The pill is uppercased in CSS, so the model holds `Improvement`.

**The headline** is a lead plus a lows clause. The lead is whichever input **crossed** its threshold by the largest multiple of it (`|Δ| / threshold`), ties to CV, then time in range, then time low; nothing crossed reads *About the same as …*. The direction is the sign, not the goodness — a `change` whose time in range rose further than its lows did still leads with time in range, and the clause names the lows.

| lead | reads |
|---|---|
| CV down / up | *Steadier than …* / *More up and down than …* |
| TIR up / down | *More time in range than …* / *Less time in range than …* |
| low down / up | *Fewer lows than …* / *More time low than …* |
| none | *About the same as …* |

**The lows clause** reads `hourly`, both periods. A day is a low day when its vector holds a reading below range, and its **part** (§9's four parts) is the part holding most of them, ties to the earlier part. The same definition serves both periods, so *moved to* compares like with like and the previous period is never read raw. With no low days: *, with no lows at all.* With at least half the low days in one part: *, but/and your lows moved to / are still in the night.* — *but* only in `improvement`, and *moved to* unless the previous period had two or more low days in that same part. Otherwise: *, and your lows are spread through the day.*

**The facts line** is one line of real numbers: *"68% of the last 2 weeks in range, up eight on the period before."* (*about level* under one point) followed by where the lows were — *Nothing under 3.9 mmol/L.* / *The one low was between midnight and six.* / *All three lows between …* / *One of your four lows was between …* / *Four of your six lows were between …*. `cant_say` replaces both lines: *We can't say much about this period: your sensor was off 45% of the time.* and *Everything below is built on the days we could see.* `no_before` reads *Nothing to compare this period with yet.* and drops the facts line's comparison clause.

**The bars** are the three inputs, each on its own scale so a bar is readable rather than proportional to nothing:

| bar | value | track filled by | fill |
|---|---|---|---|
| Time in range | `A.tir` | the percentage itself | `--green-500` |
| Time low | `A.pct_low_total` | ten points fills it | `--coral-500` |
| Ups and downs | `A.cv` | sixty points fills it | `--blue-500` |

Widths are clamped to 2–100% and drawn as SVG attributes, like every other bar in the app (the CSP has no `unsafe-inline`). The delta reads `↑n` / `↓n`, or `—` under one point; green in the good direction, `--status-amber` against it, `--ink-300` when flat. Every delta is `—` in `no_before`, and a bar with no number reads `—`.

**Ups and downs**, not "steadiness" or "variability": *Steadiness ↑3* in amber reads backwards, and *variability* means nothing to most people. The rail keeps the clinical word and says on hover that it is the same number.

The card is fluid — headline and bars both grow with the window. Below ~1180px the bars wrap onto their own row and are indented 132px so they line up with the headline rather than with the seal.

#### 8.4.2 What's true right now

Each row was a dead statement: *"Lows on 4 days in the last 2 weeks. Most often overnight."* is true, and impossible to check. Every row is now a disclosure that opens onto the **days the claim was computed from**.

The disclosure is a link carrying `?open=<rule key>` in the URL — one open at a time, the same idiom as Therapy's sections (§8.11.2) — navigating the tab's frame, so the page does not move, and **the days grow into place and collapse on the way out** (§8.4, §7.3). Each row is `id="pattern-<rule key>"`, so the markup says which claim is which; the open row also carries `data-accordion-closes`, naming the panel it shuts, because a panel that is on its way out has to start collapsing at the press — by the time the shut tab arrives it is already gone. A rule with no days to show (*No lows in this period*) renders no chevron and does not open.

**Ignore does not reload the tab.** It is a form, and it used to be a plain one; inside the frame the row goes without the page moving (user report: "when pressing ignore you dont jump to the top"). The row still goes at once rather than folding away — the tab comes back with it already gone, and a fold with nothing left to collapse is an empty gap closing.

**A source row is one day**: weekday and date, a 112×26 sparkline of that day's trace with the in-range band drawn behind it and a dot on the moment that matters, then a short note and a metric. The whole row links to `/days/:date`. `Insights::Evidence` (lead, rows, counterweight), `Insights::SourceRow` (day, label, note, meta, focus) and `Charts::Spark`.

**Evidence is lazy.** Thirteen rules run and three survive `Insights::Engine`; only those three are ever asked for their days, and each builds them once. Nothing here queries: the rows are sliced in Ruby from the period's readings the controller already loaded (§11.2), and `Context` loads the period's treatments **once**, every kind, for the same reason.

Every time in a note — `{t}`, `{t1}`, `{early}` — is written by `Clock` in the reader's clock (§4.9): *Low at 4:30 am.* or *Low at 04:30.*

| rule | lead | one row per | note · meta | dot | order |
|---|---|---|---|---|---|
| Time-of-day highs | *Days behind this* | day where ≥ 25% of that window was above range | *{pct}% of the window above range.* · *peak {v} at {t} · {g} logged* / *nothing logged* | the peak | above share, worst first |
| Low days | *Every low in this period* | low day | *Low at {t}.* · *down to {v}* | the day's deepest reading | newest first |
| Overnight lows | *Every overnight low* | overnight **episode** | *Low at {t}.* · *down to {v}* | the nadir | newest first |
| Toughest weekday | *Every {weekday} in this period* | instance of that weekday | *{pct}% in range.* · *lows recorded* / *mostly above range* / *no lows, no highs* | — | newest first |
| Period-over-period | *Weakest days in this period* | the six lowest-TIR days | *{pct}% in range.* · *lows recorded* / *time above range* | — | lowest first |
| Dawn climb | *Mornings that climbed* | morning whose 8 am reading beat its 4 am reading by ≥ 2 mmol/L, both measured within half an hour of the mark | *{a} at {early}, {b} by {later}.* · *up {d}* | the 8 am reading | biggest climb first |
| Rebound highs | *Lows that turned into highs* | episode that rebounded | *Low at {t1}, {v2} by {t2}.* · *{gap}* | **the high** | newest first |
| Lows after big boluses | *Big boluses that ended low* | (large bolus, low) pair | *{u} at {t1}, low at {t2}.* · *{gap}* | the low | newest first |
| Weekend gap | *Every weekend day in this period* | Saturday or Sunday | *{pct}% in range.* · *Saturday* / *Sunday* | — | newest first |
| Best stretch | *The run* | day of the run | *{pct}% in range.* | — | chronological |
| Choppy days | *Days that swung* | day with CV > 40 | *Variability {cv}%.* · *{min}–{max}* | — | widest first |
| Sensor gaps | *Days with the sensor off* | day under 70% wear | *Sensor off {h} h.* · *{pct}% covered* | — | thinnest first |
| No lows | — | none | | | |

**Truncation.** Three rows show; the rest sit behind *"{n} more days like this."* with **See those too** (*1 more day like this.* / **See this too** in the singular), which is `?open=<rule>&all=1`. Earlier the count was dead text; making it the action was the point.

**The counterweight** is one grey line under the rows: a claim without its denominator is a horoscope. Per rule, in words — *Eleven days had nothing under 3.9 mmol/L.*, *Six afternoons in this period stayed in range.*, *Your other days averaged 100%.* For the day-shaped rules the count is the period's days with data minus the days the claim named; "fully covered" for the sensor rule means ≥ 95% wear, since a day with a warm-up in it never reaches 100. *Best stretch* and *No lows* carry none.

**The sparkline** (`Charts::Spark`) is drawn on the day's own scale, padded 15% past whichever of the day's extremes and the target range is wider — so a day that never left range fills the band and a day that spiked flattens against the top. Comparing two sparklines is not what they are for; checking one claim is. At most about forty points of the day are drawn (`SPARK_POINTS`, a target rather than a cap: the stride is whole readings), stretched with `preserveAspectRatio="none"` and a non-scaling stroke. The dot is the reading nearest the focus minute, ties to the earlier, coloured coral below range, violet above, green inside; no focus minute draws no dot, and a day with no readings draws the band alone.

**Low episodes.** A low is an episode, not a reading: a run of readings under range is one event, and two runs within `EPISODE_GAP_MIN` (30 minutes) of each other are the same event still going. Crossing midnight does not close one. `Context#low_episodes` records where it bottomed out (ties to the earlier reading), which part of the day that was, when it came back into range within three hours, and whether a reading went above range between its end and two hours from its start — the rebound, and which reading did it.

**Actions**, on their own line under a hairline:

- **Ask my clinic** posts the rule's own question (`Question.add_unless_present`, idempotent) with `after=appointments`, and the redirect lands on the desk with the new row flashing (§8.5). Once it is filed the control reads *On your appointment list* and becomes a plain link to the desk — it navigates rather than filing a second copy. Every `ask` template is under the same forbidden-word test as the rest of `patterns.*`, which is why none of them says *should*.
- **Ignore** is a `POST /pattern_mutes` carrying the rule, its subject and the whole view state, so the row goes and the period, the hidden tags and the chart's filters stay where they were (§3.22). Candidates are dropped **before deduplication**, so ignoring *Lows on four days* lets *Your lows happen while you sleep* have its turn rather than silencing the group.
- **Try an experiment** opens the create card (§8.4.3) below with **this pattern's own part of the day already chosen**, and the browser's own anchor scroll puts it in view — before, the form opened below the fold and the tap looked like it had done nothing. The run keeps `source: "pattern"` and the rule it came from in `pattern_rule`, so the two can be read together later. An edit carries neither: a run cannot change which door it came in by.

| rule | window the door pre-selects |
|---|---|
| Low days | the part of the day most of its lows fell in (§8.4.1) |
| Overnight lows | nights |
| Time-of-day highs | the part it is about |
| Dawn climb | mornings |
| everything else | the whole day |

`PatternMute.maximum(:updated_at)` is in the tab's ETag: an ignored row must not come back from a cache (§11.6).

#### 8.4.3 What I'm trying

The section between the patterns and *Your day, in four parts*: one deliberate change, watched for a fixed run, and an honest answer about what it did. The thing you cannot do in any other diabetes app.

**Four fields are the whole model** (§3.21): free text (*what do you want to test?*), a window to watch (whole day / mornings / afternoons / evenings / nights), a run length (1 week / 2 weeks / 1 month / 3 months) and an optional *what made you try this?*. The create card's hint cycles a **seventeen-idea library** every 2.8 s behind the field, so nobody stares at an empty box wondering what counts as an experiment — a span laid over the input rather than a `placeholder`, because CSS cannot fade placeholder text.

**The comparison** is time in range inside the chosen window over the run, against the same number of days immediately before it started. Never the period selected at the top of the tab, and never from raw readings (§11, rule 8).

**No half-time verdicts.** While it runs the row shows the atom in a progress ring and *"Day 6 of 14 · watching your evenings until 27 August."* — nothing else. A three-day trend would be noise, and showing one would invite people to abandon a change before it could have worked.

**The section's three states.** Nothing running: the pitch — the atom, *Test a change, get an answer*, one line and the button. Something running: the rows, then a single button. The create card open: the card, above the pitch or in place of the button.

**Everything is URL-carried**, as the patterns are: `?experiment=new` opens the create card (with `window=` and `days=` from whichever door sent it) — though on Patterns itself the blank card is also drawn `hidden` beside *Try an experiment*, so that button and the card's Cancel are answered on the page (`create_card_controller.js`) and never wait a round trip; the URL form stays for the other doors and for a page without JavaScript, `?experiment=<id>` opens a row — and the row's panel is in the page `hidden` even when shut, so a press unfolds it at once instead of after the round trip (on a phone over mobile data that trip was the whole wait); the visit still happens and lands on the same panel, so the URL keeps saying which run is open — `?edit=<id>` opens its edit card. Saving an edit redirects back to `?experiment=<id>`, so the row does not collapse under the person who was reading it. The **edit card is the create card** — same field order, same chips, same buttons; an edit that looked different would read as a different thing.

**Editing** may change the text, the note, the window and the length; it may not change `source` or `pattern_rule`, which say which door the run came in by. **Stopping** closes it with `outcome: "stopped"` and the row goes.

**The card's own button reads *Start experiment*** — the design and the plan say *Start watching*, and a maintainer decision is that the noun the whole feature is named after should be the word on the button. Its size is the design's (`9px 20px`, 14.5px, semibold) rather than the app's hero pill: beside *Keep this visit* on the appointment desk, a 12/22 at 15px read as a different order of button altogether.

**The soft limit** is three running: the create card shows *"Three experiments are already running. Overlapping changes make every verdict harder to trust."* above the buttons — the design says *"Three are already running"* and a maintainer decision named the noun, because three of what is the first thing the sentence has to answer, and saving still works. It warns; it does not block. Whose changes these are was settled before the app had an opinion. An edit is never over the limit — it is not a fourth thing.

**The status line** is a flash in the design's mint bar with the atom, animated in and gone after about five seconds, with nothing to dismiss: *"Experiment started. We are watching your time in range and will give you the verdict on 27 August."* It renders wherever the run was started, and carries **See it in Patterns** only from the doors that are not Patterns (§8.11.3, §8.5).

**The seven verdicts.** Every one says both numbers. The three that only lean also say how many of a hundred replays came out ahead and which run length would settle it, because a verdict that cannot be a result still has to say something. The marks are a family — green, grey, butter — so the state is readable before the words are.

| verdict | badge | mark | line |
|---|---|---|---|
| `working` | IT WORKED | white check on `--green-500` | *Time in range in your mornings went from 71% to 84% over two weeks.* |
| `flat` | NO DIFFERENCE | equals in `--ink-300` on `--warm-100` | *…stayed at about 76% for two weeks.* |
| `other` | WENT THE OTHER WAY | down arrow in `--status-amber` on `--blob-butter` | *…went from 78% down to 67% over two weeks.* |
| `coin_toss` | A COIN TOSS | `?` in `--ink-400` | *…went from 71% to 79%, and two weeks cannot tell that from an ordinary swing: it came out ahead in 82 of 100 replays of these days; a month would.* |
| `unclear` | CAN'T TELL YET | the same `?` | *Your sensor was off too much to compare: 41% of the days covered.* / *You changed two things within a week: this and a later dinner. Neither can be judged on its own.* |

**Four verdicts, not six** (a maintainer decision, 2026-09-10). `better_so_far` and `lower_so_far` used to sit between a result and a coin toss: the run moved by three points or more, the interval still straddled zero, and at least 65 of 100 replays agreed on the direction. They are gone, and everything that was one is a coin toss.

The case for them was that a fortnight cannot prove a real change, and calling it *No difference* talks the reader out of one that is working — the planted-effect suite (§12) bears that out: at 14 days a genuine +15-point change reads IT WORKED 26 times in 50 and would have read LOOKS BETTER SO FAR 19 more. The case against them won: against a planted change of **nothing at all**, one of those two directional badges came up on three runs in five, which is a word put on noise. A direction nobody can stand behind says nothing ("so far are stupid... it tells me really nothing").

**The lean is not thrown away — it moves out of the badge and into the sentence**, as the number of replays that came out ahead, where it reads as evidence rather than as a verdict. *"…it came out ahead in 82 of 100 replays of these days; a month would."* One sentence covers the whole range, from a true 50/50 to a hard lean, and the settle clause is what **Test for longer** acts on. `CollapseLeaningVerdicts` rewrites the rows that already carry one, in the column **and** in `verdict_data`, or the badge and the sentence would disagree.

A run that bundles two or more Therapy changes made on one day (§8.11.3) adds *"You changed three settings that day, so this is about the day, not any one of them."* — the honest verdict when two settings moved together.

**Two bars** sit on a decided row, `before` and `since`, at 0.36 px per point and never under 5. Only a run that worked colours its `since` bar green; the label under it is `--green-700` on `working`, `--status-amber` on `other`, grey otherwise. A verdict with a number missing draws neither.

**Actions are about the record, not a promise.** An earlier design offered *I'll keep doing it* / *I'll go back to how it was*; the app can neither know nor enforce what you do, and asking for a pledge made the row a moral test.

- **Archive it** closes the run with `outcome: "archived"` and moves it to the history. The verdict stays on the row: what was archived is the answer.
- **Ask my clinic** — only where an outside opinion is worth something, so never on `working`, and never when a number is missing. A coin toss offers it: a run that moved and could not prove itself is exactly what a clinic is for. It files *"I tried a walk after dinner for two weeks and my evenings went from 78% to 67% in range. What do you make of that?"* and lands on the desk with the row flashing (§8.5).
- **Test for longer** steps to the next run length and clears `verdict`, `verdict_data` and `decided_on`. **`started_on` does not move**, so the row reads *Day 21 of 30* the moment it is pressed and the stretch it is compared against grows into the past by the same amount. Absent at three months — **and absent for any length the run has already outlived**, which is what `Experiment#next_length` means by "next": a fortnight's run whose answer sat unread for a month came back as *"Day 30 of 30 · until 31 August"*, a date in the past, and was `ready?` again the instant it was extended, so the job re-decided it on the data it had already judged (a user report). That run is now offered three months instead, and one older than three months is offered nothing.

**The history** is a clock-rewind icon with no label beside the button — reference, not an action — and is absent until there is something in it. Open (`?history=1`) it is a Therapy-style vertical timeline, newest `decided_on` first: a dot coloured by verdict (green for `working`, amber for `other`, grey for the rest), the date with the year under it only when it is not this one, the run, its badge, its verdict line and its reason. Each row draws its own segment of the spine so the last one does not trail into nothing.

Only **archived runs with an answer** are listed. Something stopped early has no result to report. Removing one (✕ on hover, an inline confirm in the same slot a made report's row uses) is a **soft delete**: `deleted_at` is set, because a closed run is still a change that happened and the next experiment's collision check has to see it (§3.21).

#### 8.4.4 The default period

Patterns is not a daily habit — people with type 1 have enough of those — so with no `length` in the URL the tab opens on **the stretch since the person last looked**, rounded to one of the three lengths the control offers. Somebody coming back after five weeks lands on the month they missed instead of the fortnight they happened to be shown last time. Deviation A.

`Window.nearest_length(span)` takes the offered length nearest the span, **ties to the shorter**, and never goes under a fortnight: 5 → 14, 22 → 14 (eight days from both, so the shorter), 23 → 30, 60 → 30 (thirty from both), 61 → 90, 400 → 90, never looked → 14. Nobody comes back after five days wanting five days of chart, and a period that keeps changing size is one nobody can compare against.

It is a **fallback, not an override**: `?length=` always wins, and the period control works exactly as it does everywhere else. Only Patterns passes it — the diary is a daily habit and keeps its fortnight (`WindowParams#default_length`).

`patterns_seen_at` is written **once a day**, with `update_column`. Its date is in the tab's ETag key and `users.updated_at` is in the key too, so writing it on every render would defeat every 304 there is; once a day is exactly as often as the default period can change (§11.6). One consequence worth stating: the **first** visit of a day always re-renders, and the second onwards can 304.

**`bin/rails patterns:preview LENGTH=90 [START=YYYY-MM-DD]`** prints the whole tab as text — the state word, the headline, the facts line, the three bars, each pattern with its lead, its first three source rows and its counterweight, and every experiment with its badge and line. It builds the same `Window`, `Context`, `Insights::Tldr` and `Engine` (with the same mutes) the controller builds, so what it prints is what the page would say rather than a second opinion about it. Read-only — it marks nothing as read — and refused in production, like the seed. This is how real data gets looked at before beta testers do.

### 8.5 Appointments

The screen follows the shape of the day: you write the questions before you go in, the note straight after, and the previous visit is reference material below both. Reference does not belong between the two things you came to do.

**Heading rule:** 22px page-title with no rule = a thing you act on (*What I want to ask*, *What they told me*). SectionRule = a thing you refer to (*Last time*, *Archive*).

**The desk (`/appointment`, `appointment_desk#show`)**, in order:

1. **What I want to ask** — counter reads "{n} still to ask" and is **absent at zero**. A row arriving from a pattern (`?asked=<id>`, §8.4.2) flashes: `.ask-row--flash` lights it `--green-100` and settles to the tint over 2.2 s, in CSS, with nothing to dismiss. That is the whole acknowledgement — the alternative was a banner that outlives the moment it is about. Question rows are tinted 12px blocks: checkbox (✓ strikes through, row steps back to warm grey), inline click-to-edit (Enter/blur commits, Esc cancels, empty commit destroys), ↑ reorder — **the row slides to its new place** (`slide`, §7.3: each row carries `id="question-<id>"`, the controller reads where they all were before the stream render and animates the difference away), because a stream replaces every row and a list that simply appears in a new order does not read as anything having moved — ✕ remove with no confirmation — an unasked question is cheap to retype. Under the last row, once there is one: *"You'll find these in your clinic report too."* — the print user's affordance, since the questions travel onto the clinic report (§8.7) and without saying so they get copied out by hand. Add row: a field shaped like a question row (12px, tint) + **Add**, stacking under 480px with **Add** left-aligned beneath. **Enter adds, and the cursor stays in the field** (`refocus`, §7.3): Enter always submitted, but adding replaces the whole `#questions` block by stream and the field is inside it, so the caret landed on `body` and the next question was typed into nothing — which reads exactly like Enter doing nothing, and is how it was reported. The list is now writable straight down, one line after another, with no click in between. Its hint is a span laid over the field, not a `placeholder` attribute, because the wording shortens to *"Something to ask"* when the field is too narrow for the long form and CSS cannot rewrite placeholder text. The swap is a **container query on the row**, not a media query: the rail arrives at 860px and takes 258–320px out of the column, so a 900px window leaves the field tighter than a 640px one. The attribute is a single space so `:placeholder-shown` still reports whether the field is empty; the field is named for screen readers by its `aria-label`. **Its colour is `--hint`**, which is `color-mix(in oklab, var(--ink-800) 54%, transparent)` — Chrome's own placeholder recipe, written down on `:root` and applied to `::placeholder` app-wide. Every real placeholder had been left to the browser while this span used `--ink-400`: the same lightness, warmer, and a browser that mixes its default from the field's own text colour draws the two visibly apart, which is how it was reported against the note field beneath it.
2. **What they told me** — one freeform textarea (*"What did they change, and what do you want to remember they said?"*). What a nurse tells you does not decompose into a form.
   **Test what they told me** (§8.4.3) sits beside *Keep this visit* and closes the loop: their advice becomes a measured change, with a verdict before the next visit. It appears only once the note has something in it — the same sibling-selector idiom the Keep button uses, and for the same reason (§8.5's note on `:has()`). It is a **submit on the keep form**, not a link: the note is 🔒 and must never travel in a URL. Pressing it does **not** keep the visit; the controller bounces straight back to the desk with `?experiment=new`, carrying the note and its first sentence in the flash, and the create card renders **inline under the note** — closing the loop should not cost a navigation away from the thing you are still reading. The note is still in the textarea when it opens, and **the card scrolls itself onto the screen** (`into-view`, §7.3), because a submit's answer is a whole-page visit and that visit lands on the tabs with the card somewhere below the fold. An anchor on the redirect cannot do it and it is worth writing down why: a fragment is never sent to the server, and fetch strips it from `response.url` — so Turbo, which follows the redirect through fetch, never learns there was one. Measured: the redirect carried `#experiment-form`, the browser arrived with no hash at all. `scroll-margin-top` on the card keeps the last line of the note and the buttons above it in sight, so it arrives with the thing it came from still readable. **The note survives the card**: it rides in the card's own body as a hidden field — the body, not the URL, because it is 🔒 — and comes back through the flash on every way out, saved, refused or cancelled. Every one of those used to return an empty box, so the sentence that had just become an experiment was the one thing that disappeared. Cancel is a submit rather than a link on this door for the same reason: a link cannot carry it. A refused save also comes back **here** rather than to Patterns. The prefill is the note's first sentence (split on `.` or a newline), cut at 70 characters with an ellipsis once it passes 72. The run is `source: "appointment"`, the whole day, **a month** — long enough that an answer is likely before the next visit — with the note *"My clinic suggested this."* `appointment_id` stays nil in this release: the door opens from the desk, where no visit has been kept yet. Saving lands back on the desk with the status line and *See it in Patterns*.
3. **Keep this visit** — three states, **no JavaScript**. Inert by default; **available** when a question exists; **ready** (green, the app's standard primary fill) when every question is ticked off **or** anything at all is in the note. The server renders the persisted half as `is-available`/`is-ready`; the live half is a sibling selector on `:placeholder-shown`, which is why the button's row must stay a following sibling of the textarea. The button is **never `disabled`** — CSS cannot undo that attribute, so the inert look is cosmetic and the controller rejects an empty submit with a flash. The green is advice, not a gate.
4. **Last time** — the most recent kept visit only, **collapsed by default**: "Saved {date}" · *See what I noted* / *Hide* (`disclosure`, folding both ways — §7.3) · ✕ confirm-twice delete. Expanded, behind a hairline: the note as paragraphs, the questions as bullets each with **Ask again** (re-adds to the open list; label flips to "On my list"), and *"See the whole visit, with the numbers I brought"*. "Saved", not "you saw them on": the stamp is the day it was written up, and the other wording is a false statement in a clinical record if that was two days later.
5. **Archive** — everything **older** than *Last time*, so it renders only at two or more kept visits. Rows: date · the frozen **date range** · "{tir}% in range", click to open, ✕ confirm-twice. Armed, the row's detail gives way to a coral **"Really delete?"** at its right end and the ✕ turns coral — the same slot, in the same place, as a made report's row (§8.7).

**Keeping a visit** = `POST /appointments`. Freezes `visited_on = today`, the window's real `window_start`/`window_end`, its `period_label`, the v2 `stats_snapshot` (§3.10), `questions_text` (all of them, ticked or not) and `agreed_text`; then clears the questions list. **One visit per calendar day:** a second keep on the same day appends its questions and note to today's record and leaves the frozen numbers and date alone — re-freezing after a sync would move numbers the record promises will not move.

**A kept visit (`/appointments/:id`)** — frozen; nothing on it is editable and there is no PATCH route to reach.

- Header: the 30px circular ‹ the daily view uses, the date alone at 22px, and a pill top-right reading **"Snapshot {start} – {end}"** from the stored dates. A span relative to today is wrong on a record about the past.
- **Words above numbers:** *What I asked* (bulleted) then *What they told me* (paragraphs), then the statistics. Opening a past visit you want the human record; the numbers are the evidence under it. Empty sections say so in `--ink-300` — *"No questions this time."*, *"Nothing written down this time."* — because a blank gap reads as a bug.
- Statistics: a **Time in range** card (big green percent + the distribution bar) then white cards matching the rail — label 15px, value 24px semibold, small grey unit, the rail's colour coding, and variability green or orange against `Glucose::Aggregate::GOOD_CV`.
- **Insulin follows the carbs preference** (§4.8): counting carbs gives a carbs card and a compact insulin card; not counting gives no carbs card and insulin as a **wide card** with the basal/bolus split bar, taking the space carbs would have had. Its legend groups left — spread across the full width the labels land nowhere near their segments.
- **The grid fills its rows:** column count derived from card count (6 → 3 across, 5 → 3 with the last spanning two, 4 → 2×2, 1 → full width), collapsing to 2 columns under 860px and 1 under 560px.
- A visit kept before Appointments 2.0 degrades: no range card, no split, no colour coding, the pill falls back to `period_label`, and every metric it holds is rendered — in v1 data an absent metric and a zero are indistinguishable, so dropping the zeros would delete legitimate ones.

### 8.6 The right rail (shared component)

Rendered on Diary (window), Daily (single day), Patterns (filtered window + delta chips). Tiles top-to-bottom:

**A stat label says what the number is, not what it is per.** *"Insulin a day"* over a fortnight is an average and reads like a total, so the multi-day labels are **Average insulin**, **Average carbs**, **Average bolus**, **Average basal** — matching *Average glucose*, which was right all along. A single day has no average, so the daily view passes the bare noun (**Insulin**, **Carbs**). The same strings are used wherever the number appears: the rail, the appointment snapshot (§8.5) and the report's headline metrics (§8.7). Frozen visits keep the words they were filed with — a filed visit is frozen, labels included — and `Appointments::FrozenSnapshot` matches on `key`, never on the label, so nothing depends on the rename.

1. **Time in range** — tappable. Collapsed: big TIR% + "% in target", 5-segment stacked bar, caret. Expanded: five rows (range label, proportional bar, bold % in the bucket's text color) + "mmol/L · target 3.9–10.0" footer. **The caret is the page's one chevron, turned over when open** — the same glyph the therapy sheet's sections and the pattern rows use, never a ▾/▴ pair, which render at two different sizes in the vendored font and change the tile's weight as well as its direction. **Opening folds between the two heights**: the face leaving goes out of the flow and fades where it stood, **inside `--dur-fast` and alone** — the face arriving is held at nothing until it has gone, because two faces of one tile at half opacity each read as double vision, a big 76% ghosted across the bands that say the same thing — then the arriving face fades in and deals its bands out on the app's own rise, and the wrapper's height is animated between the two — measured in the controller, because only the browser knows how tall the other face is. **At rest exactly one face is in the flow and the other is `hidden`**, and the wrapper is `flex:none` and centred: the rail stretches this tile past its content, and anything inside it that can absorb that slack puts the big number at the top of a card of white. Folding the two faces as `1fr`/`0fr` grid rows is the CSS-only way to write this and is the trap — `fr` divides the container's height, so where the stretch reaches the wrapper the visible row takes all of it.
2. **Average glucose** — value + unit.
3. **Average insulin / Insulin** — total U, basal/bolus split bar, legend "Basal {x} U · Bolus {y} U".
3b. **Average carbs / Carbs** — grams, rounded, in `--carb-orange`; between the insulin tile and the next one. Shown only when `counts_carbs?` (§4.8). **No delta chip**, unlike every other tile: eating fewer carbs is not better than eating more, so there is no direction to give one.
4. **Time in automated** — hidden when `auto_pct` is NULL across the window (§4.7).
5. **Variability** — CV%, green ≤36 else orange.
6. **Sensor wear** — %, orange < 85 with the note *"These numbers cover only part of the period."*

Delta chips (Patterns only): ±value pill, green/butter/grey by better/worse/neutral, tooltip with previous value + recommendation line. Directions: TIR up = good, CV up = bad, sensor up = good, auto up = good, avg/insulin = neutral. Carbs has no chip at all.

### 8.7 Reports

**Builder (`/reports`, the "What do you need?" screen):**

- Two preset cards: **For my clinic** — *"My details up front, only the graphs clinicians actually ask for, and my questions from Appointments."* → sections {ident ✓, agp ✓, trends ✓, visit ✓, basics ✗, daily ✗}. **For me** — *"Every chart, plus each day on its own page. Just the numbers."* → {ident ✗, agp ✓, trends ✓, basics ✓, daily ✓, visit ✗}. A card highlights when the toggles exactly match it.
- *"Select what is included"* → six toggle rows (title + note): My details / Glucose profile / Diary / Daily charts / Patterns / My questions. The list **grows into place and collapses on the way out** (`accordion`, the same expansion as the Therapy sheet — §8.11.2). It is `hidden` rather than absent when shut, so the controller is pointed at `.disclosure__body:not([hidden])`.
- **The builder is a `turbo_frame_tag "report_builder"`**, and its whole state — the window, the sections, and whether the list is open — is in the frame's URL. Every one of its links used to be a whole-page visit to a different URL, so choosing a preset or flicking one toggle threw the page to the top (a user report; the same fix as §8.9, §8.8.4 and §8.8.6). Two links leave the frame with `_top`, because both answer with a page of their own: **Make report** and opening a made report.
- **Whether the list is open is a `?open=` rather than a piece of JavaScript state.** It was `@preset == "custom"`, inferred: so flicking a section back until the set matched a preset again closed the panel under the hand that was using it. The param is explicit both ways (`1`/`0`) and only falls back to the preset when nothing says — which is how someone arriving from Appointments, with the visit section already on, still finds it open.
- Window control reuses the shared period params. **Guardrail: the "Daily charts" section is only offered for windows ≤ 31 days** (toggle disabled with a note otherwise).
- **The switches do not animate, and that is a decision** (`toggle--static`). A frame render replaces its children, so a pressed toggle arrives already at its destination, and three attempts to give it a travel each measured clean in a headless browser and doubled back in the maintainer's: flipping the class under the press and winding an animation forward on the arriving element; FLIP started from the awaited render; FLIP started from a mutation observer, whose callback is a microtask and therefore the earliest moment there is. Two real faults were found and fixed on the way — a paint slipping in before the travel began, and a hidden element measuring 0,0 so every knob flew in from six hundred pixels to the left — and after both the artefact was still there on his machine and still invisible on CI's. **A switch that lands where it should beats one that sometimes goes A to B to A to B**, so this one changes state instantly. The carbs toggle in the profile keeps its transition, because that one morphs in place and has always worked. A test samples every knob while the list opens and a switch is pressed, and fails if one is ever drawn anywhere but at one end or the other.
- **A hidden element measures nothing, and nothing is not a position.** Found while chasing the above, and it is why `slide` (§7.3, which still runs the appointment desk's question rows) skips an element with no box either side of a render and refuses a travel longer than 200px: two measurements that far apart cannot be of the same thing in the same state. The switches sat in the DOM while the list was shut, where `getBoundingClientRect()` is all zeros, so opening the list flew every knob in from six hundred pixels to the left — and a switch pressed during that was skipped as already-moving and then yanked back by it.
- **Make report** (disabled at zero sections) → creates the `Report` (title by preset match: "Clinic visit summary" / "My full record" / joined section titles; freezes `questions_snapshot`) → redirects to the viewer.
- **Days on another clock** (D17): when the window holds days whose clock at midday was not home's — a trip, or the old home before a move — a line under **Make report** says so (`Zones::Footnote`, copy under `zones.footnote`): *"7 of these days are in New York time."*, or *"9 of these days are in another time zone."* with more than one place. Nothing for a period lived at home; a date the clock jumped over is not counted.
- **Reports I have made** — list rows (title, "{period} · made {date}") with Open + confirm-twice delete, armed exactly as a filed visit's row is (§8.5). The delete carries the builder's own params, so removing an old report leaves the one being built exactly as it was rather than resetting it to the clinic preset, and it says nothing afterwards: the row is gone, which is the answer (§8.8.3's ruling).

**Viewer (`/reports/:id`):** full-width page (rail hidden). Sections in order, each behind its toggle:

1. Header: ‹ back, title, "Made on {date}" + "Data for the last {n} days", **Save as PDF** and **Print** buttons (both call `window.print()` — the print stylesheet is the PDF), berry logo in print only.
   - The same line about days on another clock opens the report body, **printed too** (`report__zone-note`): a clinician reading breakfast at 03:00 needs it to read the times by. **The day-by-day pages keep a 24-hour axis at clock time** (their charts are built without a `day:`, §8.3.6): they carry no hour labels, so a trip day reads as the local day it was, and the day view is where a day's real length is drawn.
2. **My details** (`ident`): Name, Date of birth, Period ("4 Aug to 17 Aug (14 days)"), Sensor wear, Target range.
3. **Time in ranges:** vertical 5-band color column + per-band rows (label, range, goal, bold %).
4. **Glucose metrics:** four goal tiles — Average glucose (goal < 8.6 mmol), GMI (< 7%), Variability (≤ 36%), Sensor active (≥ 70%) — value green when met, orange when not.
5. **Insulin:** Insulin a day / Bolus a day / Basal a day / Time in automated (hidden if unknown).
6. **What stands out:** the insights list for the period (no "ask" links — paper mode).
7. **Ambulatory glucose profile** (`agp`): the smooth-band AGP chart (§4.5) with explainer line.
8. **Daily glucose profiles** (`agp` or `basics`): weekday-columned mini day traces (Mon–Sun headers ≥ 680px; 7/4/2 columns responsive), each 150×88 SVG polyline colored by bucket segments, date + TIR% above.
9. **Day by day** (`daily`): one row per day, newest first — stat column (title, In target %, Below 3.0 %, Time in automated, Avg, Insulin, Bolus/basal split, tag chips) + the three time-aligned mini charts (glucose dots 1000×150, bolus bars 1000×60, basal 1000×58). `break-inside: avoid` per day.
10. **What I want to ask** (`visit`): the questions frozen at report-creation time, each with a tick box — **filled for a question already ticked off in the app**, so someone holding the paper in the room can see what they have covered instead of being invited to ask it again. The text is never struck through: on paper you still want to read it. `questions_snapshot` freezes text *and* tick state as JSON; reports made before that stored one bare line per question and read back as nothing ticked, which is what those reports showed.
11. Footer: "Generated by Diaberry · {date}" + title.

**Print CSS:** the `data-print` attribute scheme — `@page margin 14mm`, white background, hide app chrome (`[data-print=hide]`), unbox the card (`[data-print=page]`), show print-only logo (`[data-print=only]`), `[data-print=break]` page-break avoidance, no animations.

### 8.8 Profile

Sections top to bottom (all inline-editable, Turbo-submitting): identity → *Diaberry on your phone* → who's looking out for me → target range → tags → where my data comes from → units → clock → time zone → carbohydrates → passkeys → devices → export → danger → about.

**The page morphs rather than being replaced.** Every section answers a press by redirecting back to this same address, which Turbo reads as a page refresh, so `show` carries the same two metas as the onboarding steps and the live screens (`turbo-refresh-method: morph`, `turbo-refresh-scroll: preserve`, §7.3). Without them the whole document was replaced each time and the page went back to the top: adding four tags meant scrolling down four times. The morph keeps the scroll position **and** the flash line, which a frame around each section would not have. One consequence worth knowing: **a morph rewrites a persisted element's attributes from the server's HTML**, so anything a controller adds to the DOM is undone by it — which is why `confirm-twice` keeps its armed state *in* the `is-armed` class rather than in a flag beside it. A flag would have survived the morph on a row that no longer looked armed, and deleted on one click.

1. **Identity header:** avatar or initials; name (double-click / "Edit your details" hint mode → inline input); chips: "{age} years old" → dob popover (day/month/year pickers), "diagnosed 12 Aug 2025" → the same three-field popover, reading **Add when you were diagnosed** while it is empty (§3.1). **No rule above a popover's button** (`.popover__foot`): 236 px of one question does not need dividing into two panels — a maintainer decision, and it applies to the tag popover's *Done* as well. Right: **Edit your details** toggle + **Log out**, on the **chips' own line** — level with the whole avatar block it sat against the name, a line above anything it could line up with, so the identity column takes the rest of the row (`.profile__identity`) and the button ends where the card does, like every other right-hand button down the page.

   - **The circle offers one thing at a time, and hovering says which.** With a photo it is the way off it (*Remove photo*, a `button_to` carrying `user[remove_avatar]`, §6.5); with none it is the way to one (*Add photo*, a `<label>` over the file input, instant preview, saved on change). **Swapping is therefore remove, then add** — a maintainer decision: two half-labels for one 72px circle is what the old arrangement was, an *Edit* overlay with a *Remove photo* link stacked under it. There is never a file field and a remove button at once, so the click can only ever do the thing the words promised. A finger cannot hover, so under `(hover:none)` the same words sit **under** the circle instead of over the photo (`.avatar-field__hint`) — the day cell's idiom is to reveal its hover controls permanently on touch, which here would mean a dark band across your own face.
2. **My target range:** Above [select] and below [select] (0.1-mmol steps within §8.1 bounds) + *Reset to default*, **on the left, under the preview** + the recoloring preview strip (**the wizard's own seeded curve, not real readings** — what a real day showed was *one* day sampled down to forty dots, picked by a rule nobody on screen could see, so a good day flattered the range and a rough one condemned it, and either read as a summary of control rather than the picture of a threshold it is. The curve fills the box and recolours under the steppers just as well, it matches what §8.1 step 8 drew while the range was being chosen, and it cannot depend on how much data the reader holds — a yesterday of six readings once drew six dots in a huddle at the left edge, because the dot spacing and `POINTS` together are the width of the strip). **Picking a value is the save** — both selects are `auto-submit`, like every other setting on this page — and the request that writes the range enqueues `RecomputeDayStatsJob`. **No Save button**: it was a second way to do what choosing had already done. The two date popovers keep theirs, because a half-typed date is not a date. **And no "most clinics start at…" line** — the wizard says it once while the range is being chosen (§8.1); under a range you have already set it is advice about a decision you have made.
3. **My tags:** chip list with ✕ (confirm-twice; warns it removes the tag from every day) + add input. **Neither adding nor removing says anything** — no flash line either way: the chip arriving or leaving is the answer, on the screen you did it from, and the page does not move for it (the morph, §8.8). A notice at the top of a long page about something that happened at the bottom of it was a line nobody read. The removal's old *"…and off 3 days"* went with it; the section's standing sentence, *"Removing a tag takes it off every day it was on."*, is what warns instead. An **error** still speaks, in place, beside the field.
4. **Where my data comes from:** one line, and everything else behind **Manage**. **The section is a `turbo_frame_tag "source"`** (§8.9's fix, §8.8.6's): a new password, the AID chips, saving a Nightscout, *Refresh now* and either mode switch each answered with a whole-page visit to a different URL, which threw the page to the top **and shut the panel** — so the way back to what you were doing was to scroll down and press *Manage* again (a user report). Every one of them now redirects to `profile_path(manage: 1)` inside the frame, which moves nothing and comes back open; the frame carries the `#source` id, so a link from elsewhere still lands here. What each of them used to say in a page-level flash it says **in the panel** instead (`flash[:source_note]`, rendered at the top of it) — a frame render discards everything outside its frame, so those sentences were being written to a part of the page the client throws away (the tag library's precedent, §8.8.3). **What Manage opens grows into place and collapses on the way out** (`disclosure`'s `fold`, §7.3). **Manage is green while its panel is open** (`[aria-expanded="true"]`, above `.pill:hover` so a hover cannot take it back off), and there is **no hairline between the button and the panel**: the line above already ends in the control that opened it, and a rule between the two made the panel read as a different section. The line is `Beacon::SourceState.for(user)`: a state icon (green tick *Arriving* / amber clock *Waiting* / coral ✕ *Nothing arriving*, from the loop light §7.2), then the name — the AID in Default mode, `Following Nightscout` in Sidecar — and a sub-line when the light is not green (*"Nothing new for a few minutes. Give it up to 10."* / *"No data for 10m+"*). **In Sidecar, a Nightscout that actually refused us says which instead** — *"Nightscout said the secret is wrong."*, *"That address didn't answer."* — because that sentence tells a person what to do where a freshness one only sends them looking. Only ever a refusal: a working connection's timestamp is not a status, and the line stays quiet. **No address, no password and no timestamp on this line**: a credential is not a status, and the line is what a visitor reads over your shoulder. The same shape in both modes, because the question it answers is the same one.
   - **Manage, Default mode:** the **Address** an AID uploads to (`UploadCredential.address`, the instance origin) with **Copy**; the **Password** as twelve bullets, with a **Give me a new password** rotation (`PATCH /upload_credential`, rate limited 5/minute; the ↻ steps aside for **"Replace it?" · Replace · Cancel**, the shape a share row asks in — §8.9 — because rotating stops every upload until the new password is pasted into the app. It was `confirm-twice` on a bare glyph, which writes its question into a `label` target that a glyph does not declare: the first press armed the button silently and read as a button that did not work, the maintainer's "you dont show any UI element saying click again") and, *only in the response that minted or rotated it*, an eye that unmasks for six seconds **and a Copy** — that response is the one moment there is anything to copy, and it is the moment you want to paste it into your app. The plaintext is not stored (§6.6), so a later page has nothing to reveal and the eye is not rendered; rotating warns in place: *"This is a new password. Nothing uploads until it is in your app."* **Set it up from another device**, beside the Address's Copy: the wizard's other-device panel (§8.1 item 6, `shared/_setup_link_panel`), here for the person who already has an AID connected and has changed phones — who otherwise had to message the address and the password to themselves (2026-09-11). It opens with `?self=qr|link` inside the frame and **takes the place of the two fields** while open, with *Hide this* in the same corner. What it shows depends on what there is to hand over: a live `upload_setup` link — unopened, within its week — is printed again from the token on its row; failing that, a link is minted from the plaintext the response that rotated the password carried; and with neither, **the panel asks instead of showing a code** — *"Your password isn't kept here, so this makes a new one and puts it in the code. The phone that has the old one stops uploading until the new password is in it — fine if that phone is the one you're replacing."* with **Make a new password** (`PATCH /upload_credential?self=qr`, which comes back with the panel open and the new password in the code, and *"This carries a new password. Nothing uploads until it is in your app."* under it). **Rotating retires every `upload_setup` link**, from either surface: a setup link is the password in another form, and one minted for the password that is going would hand a phone a dead key. Sidecar draws none of this — there is no phone to set up. Then the AID picker (Trio · Loop · AndroidAPS) with one help sentence naming where the setting lives in that app, and behind a hairline the mode switch, *Read from a Nightscout instead*.
   - **Manage, Sidecar mode:** **Address** and **Token** fields with **Save/Connect** (re-runs probe §5.3), **Refresh now** → `POST /nightscout_connection/refresh` (enqueues sync; the button shows "Refreshing…" via Turbo until the job bumps `last_synced_at`), **Bring older history across** — *Last 3 months* / *Everything I have* → `POST /nightscout_connection/history?range=3m|all`, the same `BackfillJob` and the same targets as onboarding's chip (§8.1 item 6, §5.4), refused with a sentence while a walk is already running and hidden behind the progress line meanwhile — because nothing else after onboarding reaches further back than the first walk did, and an account that answered two weeks, or was set up before the question existed, had no way to the years behind it; the sentence that states the five-minute cadence (§5.5), what is stored, and behind a hairline the mode switch, *Connect {AID} directly to Diaberry*.
5. **My passkeys:** list (nickname, added date, last used) + rename, remove (blocked at one remaining), **Add a passkey** — encourages a second device. **A refused removal is said under its own row**, on a line of its own above the row's rule, in the same small coral `field-error` line the rest of the profile uses, not in the page flash at the top: `PasskeysController#refuse_removal` redirects to `profile_path(anchor: "passkeys")` with a section-scoped flash (`passkey_error`, and `passkey_error_for`, the id of the row pressed). It says *"This is your only passkey. Add another one first."*, or, for a passkey the account never registered, *"That passkey is not registered here. Use the one you signed in with."*, or otherwise *"That needs your passkey. Try it again and confirm with your device."* The row's one slot (`data-webauthn-target="error"`) carries the browser's own *"That was cancelled"* too, and a new attempt hides whatever was there.
5b. **Devices signed in:** one row per session (§3.2b, §6.1) — device name, `· this device` on the current one, and beneath it *"{browser} · {address} · Active {when}"*. **Sign out** (confirm-twice) on every row but this one, and **Sign out my other devices** below the list when there is more than one. Deliberately no city: turning an address into a place needs either a request to somebody else's server or a geo database in the repo, and this app ships neither (§2, §7.4) — on a tailnet or a home LAN the address is the more useful half anyway. Revoking is `DELETE /devices/:id`; the whole list but you is `DELETE /devices`.
6. **Export my data:** span chips (2 weeks / 1 month / 3 months / 6 months / 12 months / Everything); **Download CSV files** (a zip, `diaberry-<span>-<date>.zip`, streamed one deflated entry at a time by `zip_kit`, so never buffered: a `README.txt`, then four spreadsheets, oldest first, each written by `Export::*` (`app/models/export/`) with `find_each` on `(day, time, id)`. **`readings.csv`** is one glucose reading a row: `date,time,glucose,unit,timezone,utc`, the first five exactly the file this download always was, in display units, so a sheet built on them keeps working (D16); `utc` goes after them. **`treatments.csv`** is the complete log, every treatment row of any kind: `date,time,kind,label,insulin,carbs,rate,duration_min,automatic,percentage,target_low,target_high,unit,timeshift_min,indefinite,timezone,utc`, the targets in display units with `unit` saying which (an absent target is an empty cell). **`insulin.csv`** is doses and temp basals as events, not daily totals (those are derived, §5.7): `date,time,type,units,rate_u_per_h,duration_min,automatic,timezone,utc`, `type` being `bolus`, `smb` or `temp_basal`, and `smb` and `automatic` being **Diaberry's reading, not always the app's word**: Loop and AndroidAPS say which boluses were automatic and are believed, Trio does not (no `isSMB`, no `automatic`, every SMB a plain `Correction Bolus`), so a carb-free bolus of `Nightscout::Mapper::MAX_AUTOMATED_BOLUS_UNITS` or less from a loop app is read as an SMB (§5.6), which the `README.txt` says in plain words, including that a person's own small correction through the loop can read as one; a `bolus`/`smb` row is here when its `insulin` is above zero and carries `units`, a `temp_basal` always is and carries the rate and duration, and the other column is blank, so summing `units` is the bolus total and nothing else. **`carbs.csv`** is every treatment that carries grams: `date,time,grams,kind,timezone,utc`, `kind` being `carbs` or `bolus`. It has **no `label`**, and neither has `insulin.csv`: a carb entry has no name of its own, so the label kept is the app's event type (`Carb Correction` on every carb row Trio sends, NIGHTSCOUT-DATA), and on a dose from Trio it is `Correction Bolus` or `Temp Basal`, which `kind` and `type` already say; the "Breakfast" and "Lunch" a demo seed shows are not in real data. `treatments.csv` is the only file with a label, where a preset's name (`Sleep`, `Walk`) is real. That is the Diary's own rule (`DayStat.recompute` sums `carbs` over all of a day's treatments, §3.7), so the two totals agree, and a test holds them to it. A meal bolus is two facts and lands in `insulin.csv` (the units) and `carbs.csv` (the grams) and once in `treatments.csv`; inside one file nothing repeats. `profile_basal` is a kind nothing writes (§3.5), so it is in `treatments.csv` only. Not in any file: `raw` and `source_uid`. **Every file shares the rules of the first**: `date` and `time` are the wall clock in force when it happened, the time always `HH:MM` 24-hour whatever the clock setting (§4.9), `timezone` names that clock by its IANA identifier, and `utc` is the instant as ISO-8601 (`2026-09-30T07:30:12Z`), because the one repeated hour when clocks go back makes `01:30` ambiguous and a bolus and an SMB share a minute. New columns go last. **Text is never trusted**: a cell that begins `=`, `+`, `-`, `@`, a tab or a carriage return gets an apostrophe in front so a spreadsheet does not run it as a formula (a label comes from the AID or from a note in someone's Nightscout), numbers, negative ones too, are not text and are left alone, and a cell with a comma, a quote or a line break is quoted; **a label is plain text**: the picture a preset's name may carry (§5.6) is left out of the export by `Export::Label`, the words stay, and accents and other alphabets are kept, while the app keeps the name as the AID sent it; `Export::Row` does this by hand, since Ruby 3.4 no longer ships the `csv` gem, and a test judges it with a real parser. UTF-8, no byte order mark, `\n` line ends. The `README.txt` says all of this in plain words, in the reader's unit) and, beside it in the same row where the JSON download stood, **Download a full backup** (the `.berry`, §8.12): everything the person wrote, set or logged as one gzip file of JSON lines, `diaberry-<date>.berry`, always everything, streamed; it replaces the JSON download, which held half a record. **The button does not say `.berry`:** nobody knows what that is, and the page does not try to teach it; it says *backup*, which people know (and §8.12 says how it differs from the nightly one). The chips are the CSV files' alone, and the full backup's form carries `span` only so a refused download comes back to the chip that was picked; the file never reads it. Both are POSTs carrying a fresh passkey assertion (§6.1) — the device asks before either one downloads, and the page does not say so: it is what a passkey prompt looks like anyway (`profile/_download`, which the delete dialog's offer of a copy uses too, item 9). **No range sentence either** (*"From 12 Jun to 5 Sep."*): the chips say the length, and a line restating it earned nothing. **The section is a `turbo_frame_tag "export"`**, like Patterns' hour-by-hour (§8.4.6) and for the same reason: a span changes nothing outside this section, and a whole-page visit for one threw the page back to the top — this section is at the bottom of a long one. **There is no sentence under the buttons** unless a download was refused: they say what they are, and the `README.txt` inside the zip explains the files. (One stood there once, and read as a wall of text even split a sentence a line. Another, explaining the full backup and what it leaves out, was taken out again: the button's name says it, and the README says the rest.) **A refused download is said under the buttons**, in the small coral `field-error` line the rest of the profile uses, not in the page flash at the top, which is a long scroll from a button this far down: `ExportController` overrides `FreshPasskey#refuse_without_passkey` to redirect to `profile_path(span:, anchor: "export")` with a section-scoped flash, `export_error`, the way the source panel speaks through `source_note`. A passkey this account never registered (the wrong one from the list the browser offers) reads *"That passkey is not registered here. Use the one you signed in with."*, sign-in's own words for it; anything else reads *"That needs your passkey. Try it again and confirm with your device."* The page still reloads, because the buttons are plain form posts so the browser can take the file; it lands on the section, not at the top. Removing a passkey and erasing the account keep the flash at the top, with the same two sentences. — no em dash, and no mention of a Nightscout secret, which only a Sidecar install has at all.
6b. **Import from backup** *(`BerryImportController`, `berry_import/*`, `profile/_import`, §8.12.5)*: the counterpart of the export above it. The profile section is **one sentence and one control**: *"Replaces what you have written here with the backup's."* and **Choose a backup file**, which is the upload (`auto-submit`), with no `accept` on the field for the iPhone reason of §8.1 item 1b. It does not say `.berry`. **It replaces what the person wrote, so it has Delete's gravity and the same two proofs, and the file is read before either is asked for** (B18): a backup that cannot be used is refused where it was chosen, under the control, in the check's own sentence (§8.12.5), never lands on the disk, leaves an earlier choice where it was, and costs no passkey tap. One that passes is kept as an unattached blob, and the session holds **its signed id and the small summary (under 3 KB) and whether it has been agreed to, and nothing else**; it is rate limited at 6 a minute, in a bucket of its own. **`/berry_import` is one address with four states**, read from that and from `Berry::Restore.progress`, so leaving the page and coming back finds it where it was: nothing chosen and nothing running is the profile; **the receipt and the two proofs** for a file chosen and not agreed to; **progress** while a restore runs; and **done** or **stopped** after.

    **The receipt** says whose backup it is (the name in it, so the wrong person's file is seen before it is used), *"Readings from 28 Sep 2026 to 29 Sep 2026. 202 readings, 1 treatment, 1 visit, 1 report, 1 experiment and 1 Therapy change. Made on 30 Sep 2026."*, and three sentences that add up to everything: *it replaces* your details and photo, tags, questions, visits and reports, experiments and ignored patterns, time zones and Therapy sheets with the backup's; *it keeps* every reading, treatment and loop number already here, the backup's added beside them; *it does not touch* your app, how it connects, your passkeys or your follower links. Then **the word and the device**, in the delete dialog's idiom: *"Type REPLACE to confirm, then your device will ask."*, the field, and **Replace with this backup** (`pill--danger`), wrapped in the `webauthn` controller (`kind: get`). `FreshPasskey` checks the assertion first and the word after, and a refusal of either comes back to the receipt with the sentence in the form's one error line (*"Type REPLACE to confirm."*, or the two passkey sentences of §8.8 item 5), not as a banner. **Choose another** (a second file replaces the first and lets it go) and **Cancel** (lets it go and returns to the profile) sit under it in forms of their own, because forms do not nest.

    **Agreeing is `Berry::Restore.enqueue`**, the same call the wizard makes, so the restore is running before any worker has the job. **Progress** is a frame that asks again every three seconds while it runs and stops when the answer says it is over (`data-poll-stop`; a poller on a finished restore asks for ever otherwise), in the words and the bar of `Berry::Beats`, which the setup screen reads too, so the two cannot say different things about one restore (*"Bringing your history across."*, a sentence per phase, a bar that is the rows actually written). **A minute of silence takes the bar away** (*"Your history is taking a while."*), and ten quiet minutes is a restore that stopped. **Done** is *"Your backup is in."* with **Open your diary**, shown once: the file is forgotten and the next visit is the profile. **Stopped** is *"Your history did not come across."* with the restore's own sentence and **Try again** and **Cancel**. **Try again asks for neither proof again, and only works for a file that was agreed to** (a test found that without the second condition the address started a restore of a file that had merely been chosen, stepping around both proofs). While a restore runs another file cannot be chosen, and the profile section says *"A backup is being put back."* with **See how it is going**, or *"You chose a backup and have not used it yet."* with **Open it**. What the restore leaves alone is the account's own doors (§8.12.4): the app, the mode, the connection, the passkeys, the follower links and the upload password.
7. **About this app:** two short lines, and never a request — the app has no update button and no update *check*: it never phones anywhere (§6.5). The first is the edition and the version: **"Stable version 2.0.1"**, **"Edge version 2.0.1"** or **"Dev version 2.0.1"** (`VERSION` file). The second is **"Last updated on 1 January 2026, 13:20"**, in the user's own timezone (§4.4) and clock (§4.9). Both come from two files under `storage/updater`, read locally by `Updater::Status` (§13.4): `status.json`, written into the volume by the host-side updater after every run (`{checked_at, running_version, channel: stable|edge, result: up_to_date|updated_from|update_failed, detail, updated_epoch}`), and `installed.json` (`{version, at}`), stamped by the image's own entrypoint the first time a version boots on the volume. The channel has to come from the host because the image cannot know it — `:stable` is byte-for-byte the `:edge` that proved itself; the date has to come from the image so that a bare `docker run`, and an install whose host updater predates the field, still get one. No status file at all — a checkout, a bare `docker run` — is a **Dev version**; a status file without a channel was written by an older updater, which only ever followed stable, so it reads **Stable**; no `installed.json` means no second line rather than a guess. A third line appears only when the last update failed ("An update failed on 10 August — it will retry tonight. Details: docker logs diaberry"); every other outcome is already told by the two above. It used to be one long sentence per outcome ("Updated from 1.0.1 today — quietly, as intended. There is no update button, on purpose."), which the maintainer ruled too long for what it said (issue #4). A garbled file is tolerated silently.
8. **The units I use:** mmol/L ⇄ mg/dL radios; changing re-renders everything (stored data untouched) and triggers no recompute (buckets are mg/dL-canonical; only *labels* change — note: `range_*` guards in `day_stats` compare mg/dL values, so unit change alone is free).
8a. **The clock I use:** two chips, each an example of itself — **1:30 pm** and **13:30** — because an example says what it means and *12-hour* makes the reader work it out (`Clock::NAMES` is the hover title). Picking one is the save; the flash says *"Now showing 24-hour times."* / *"Now showing 12-hour times."*. Its own section rather than a switch under *Carbohydrates*, which controls what is on screen rather than how it is written (§4.9).
8a2. **My time zone** (`profile/_time_zone`, `Zones::Section`, the time zone design's Profile section; a `turbo_frame_tag "time-zone"` like Sharing's, so asking, opening and closing never throw the page to the top). Kept with units and clock, where the design's own order (after units) predates the clock section.
   - **Home:** a round clock glyph with hands set at render time, the city, and *"Your time zone · 14:05"* — *"Home · 14:05"* while a trip is running. **No Change on it** (version 1, D7): a wrong home is the operator's `bin/rails 'diaberry:timezone[…]'`, and the sign-up line is what prevents one.
   - **Trips,** grouped *Active* (the one running today, *"It's 21:05 there · back in Oslo time on 26 Aug"*, with *", tomorrow"* when that clock is already on tomorrow) and *Planned* (latest first, *"14 days in Tokyo time"*, *"Part of a day in Tokyo time"*). Each: *"Tokyo · 12–26 Aug"*, an offset chip against home (*"+7 h"*, *"−5 h 30 min"*, *"Same time"*), **Change dates**, and ✕ asking *"Remove this trip? Those days go back to Oslo time."* **Remove / Cancel** in place (`?remove_zone=id`, no client state).
   - **Change time zone** opens the window; beside it the clock-arrow toggles the **history** (`?zone_history=1`): past trips and moves, newest first, a dot per moment (green a trip, grey a move) on a line, the year under the date when it is not this one. A trip offers **Change dates** and ✕ (*"Remove? Those days go back to Oslo time."*); a move reads *"Moved to Oslo"* · *"from London"*, and only the **latest** can be undone (✕ → *"Go back to London time from here on?"* **Undo move**). The actions appear on hover, and on a touch screen they are always there (D12).
   - **While a long re-file runs** (a job, below) the section says *"Re-sorting your days. This takes a minute."*
   - **The window,** following the period dialog: a `<dialog>` whose frame (`time-zone-window`) re-renders from the draft in the query string (`tz[zone]`, `tz[city]`, `tz[kind]`, `tz[a]`, `tz[at]`, `tz[b]`, `tz[bt]`, `tz[cal_a]`, `tz[cal_b]`, `tz[mode]`, `tz[id]`), so every chip is a link and nothing needs client state. **All of its logic is `Zones::Draft`**, the design's `tzVals` word for word; copy under `zones.window` in `en.yml`. It grows as it is answered: **Where to?** — a search (*"Search for a city or country"*) over every canonical IANA zone by its last part plus `config/zone_places.yml`'s cities and countries (`Zones::Places`, ported from the design's `tz-cities.js`); an empty search lists *Recent* (earlier trip and home cities); rows show the name, its region (or *"Oslo time"* for a country), the time there now and the offset against home; *"Nothing by that name. Try the nearest big city, or your country."* The filtering is `place-search`, which reads the list off a data attribute, builds the rows as links and fetches nothing. The server keeps a picked name only if it really is a name for that zone. The choice becomes a card, *"It's 14:05 there · +7 h from Oslo"*, with **Change**. Then **"Are you travelling, or have you moved?"** — *I'm travelling* (*"Oslo stays your home."*) or *I moved* (*"Tokyo becomes your time zone from now on."*). Then the dates: *"When did you arrive?"* and *"When are you back home?"*, or *"When did you move?"*: **Today · Yesterday · Pick a date** (a month with ‹ ›, today tinted, return days before the arrival greyed), then *"Around what time?"* — *Start of the day* and the half-hour list in the account's clock (D4). The footer carries the summary (*"From 12 to 26 Aug, Diaberry will show your glucose, insulin and carbs in Tokyo time. Everything else stays in Oslo time."*; a move's *"… Earlier days stay in Oslo time."* and *" Your Tokyo trip ends that day."*) or the problem in coral (*"That's already your home time zone…"*, *"The day you're back is before the day you arrived."*, *"This overlaps your Tokyo trip, 12–26 Aug. Change that one first."*, *"You're already on Oslo time."*, *"That's before your last move, on 1 Jun."*), and **Cancel / Save**, Save disabled until the draft is ready. **Change dates** opens it at the trip's dates with the city fixed, titled *"Tokyo · change dates"*.
   - **Saving** (`ZonePeriodsController`, `Zones::Change`) writes the row with its instants resolved per §3.23 — a move writes a new home and `users.timezone` with it, and ends a trip running then — and files the days it reaches again: **inline up to 92 days, `RefileDaysJob` beyond** (D10, the same bound as §11). A draft gone stale under Save comes back with its problem. Every save touches the account, so every page's ETag turns over (§3.23).

8b. **Carbohydrates:** a single **Count carbohydrates** toggle, right after the units, showing the *effective* value (§4.8) and pinning the opposite when clicked. Same toggle visuals as the report builder's, but a `button_to` PATCH rather than a link, because this one persists.
8c. **Diaberry on your phone:** the permanent install section (§7.5) — phone icon, "Add Diaberry to your phone", **Show me how**. No dismiss. Gone once a phone has signed in, and hidden by CSS on a phone.
9. **Danger zone:** *"This removes your account and everything in it. It cannot be undone."* + **Delete your account** → dialog requiring the word DELETE typed *and* a fresh passkey (§6.1) → `Account.erase!` → redirect to onboarding welcome. **The dialog says what the erase does, and no more** (§6.5): the account, readings and treatments, tags, questions, visits and reports, the Therapy sheet and everything noted on it, experiments, the patterns ignored, time zones, *"and the backups this server made of them"*, then *"A copy you took off this server is yours to delete."* — the one thing out of its reach that a person can act on. Backups copied off the server, the host's disk and the logs are the README's to say (Backups, *"When you delete your account"*), not a dialog's. **Between the description and the instruction is the offer of a copy:** *"Want a copy first?"* and a **Download a full backup** button, the `.berry` of §8.12 that item 6 also offers, in the same `profile/_download` form (a POST carrying a fresh passkey assertion, `data-turbo="false"`), because this is the one screen someone is leaving by and the app never reminds them anywhere else (people open it rarely). It is a form of its own, not part of the delete form, since HTML has no form within a form: the dialog's body wraps the description, the offer and the delete form, and each form has its own `webauthn` controller. A download does not navigate, so the dialog stays open and the button gives itself back once the device has answered. **The offer has no error line of its own** (the dialog keeps exactly one, below), so a cancelled passkey prompt is answered by the button coming back; a refusal from the server (`ExportController#refuse_without_passkey`, told by `from=danger` in the path) comes back to this dialog, open, with the sentence in its one line, like every other refusal of the dialog, instead of sending the person to the Export section. It does not say `.berry` and has no sentence: the question and the button's name say it. The instruction, *"Type DELETE to confirm, then your device will ask."*, is its own line under the offer, at the top of the delete form. When the erase takes something else with it, the dialog and this item change in the same commit, and a test reads the dialog for the things it promises. **Copy has no dashes.** **The notice after it tells the truth.** When nothing is left it is *"Everything is gone. Diaberry is empty again."* and it is a notice. When a copy on the server would not go (`Account.erase!` returns what it could not remove, §6.5) it is an **alert** in place of the claim, in one sentence: *"Your data is gone, but 2 copies on this server could not be removed (backups/diaberry-2026-09-01.tar.age, backups/diaberry-2026-09-02.tar.age), so they are yours to delete."* Three names at most, then *"and N more"*, because thirty nightly archives would not fit in a flash. The rows are gone either way, so it says so first. **A refusal comes back as the open dialog with the sentence in it**, under the buttons and inside the dialog's padding, not as a banner at the top of a page the person is a long way down: the word was wrong (*"Type DELETE to confirm."*) or the passkey was refused (the two sentences of §8.8 item 5). `AccountController#refuse` redirects to `profile_path(anchor: "danger")` with a section-scoped flash, `danger_error`, and the partial renders the `<dialog>` with `open`. The profile refreshes by morph (§8.8), which patches `open` onto a dialog that had been closed for the render and reconnects nothing, so `dialog_controller` shows any dialog that is open but not `:modal` after every `turbo:render`; without that the dialog sat in the page, below the fold, not on top of it.

Log out → `/session/new` (passkey sign-in, single button + berry).

### 8.9 Who's looking out for me

Sits between the install section and the target range, and only in **Default** mode. Sidecar has neither door — it reads someone else's Nightscout and has nothing of its own to serve — so it shows one prompt naming what would change that, rather than an *Add* that could not work.

- **The section is a `turbo_frame_tag "sharing"`, and the share panel (§8.10) is rendered inside it.** Opening the composer (`?add=person`), cancelling it, turning a link off, opening the panel and closing it are all this section's own business, and a whole-page visit for any of them threw the page to the top — the same fix Export and Patterns carry (§8.4.6, §8.8.6). The panel used to sit at page level, so everything that answered with it broke out to `_top`: *Make a link* then redirected to `?panel=<id>`, a different URL from the composer's, which is an advance visit — and an advance visit starts at the top of the page. **A modal `<dialog>` is drawn in the browser's top layer wherever it sits in the document**, so nothing about how the panel looks depended on that position. Nothing in the section touches the address bar now; every state is reached by fetching a URL into the frame, and a URL that remembered a dialog you had closed would reopen it on the next reload. Only the Sidecar prompt's button leaves the frame, since it opens a different section.
- **Empty:** *"Nobody yet. Add someone who should be able to see your numbers."* Three claims in one block before — the state, the examples (*a partner, a parent, a display on the wall*), and the promise (*read-only, stoppable*) — of which only the first two were this screen's to make, and the third is said in full in the share panel one press later, where a link is actually about to be sent. a maintainer decision took the examples out with it: the two buttons name the two kinds, and a reader deciding whether this is for them gets one line instead of four.
- **One list, in three groups' order but with no headings over them**: working connections, then what still needs doing (waiting, then expired), then what has stopped (dormant). The labels *Still to set up* and *No longer connected* were drawn over their groups and are gone — a maintainer decision: nobody has more than about three of these, and every row already carries a dot and a sentence saying exactly where it stands, so a heading over one row explained it to itself. The order stays, because a working connection is what you came to check. A person wears their photo or their initials at 34 px; a device wears a rounded tile with its glyph.
- Each row is a dot (`live` green / `waiting` amber / `expired` coral / `dormant` grey), the name, and `Share#detail` (§3.15) — which is always about the log, never the person.
- **Nothing here announces itself.** A nameless link is refused **beside the field** (`.field-error` + `input--error`, the tag library's shape, §8.8.3) by `SharesController#create` rendering `profile/show` at `:unprocessable_entity` — the submit is disabled until the name has text, so this is the no-JavaScript path. Turning a link off says nothing at all: the row is gone, which is the answer. Both were flash lines, and a frame render discards everything outside its frame, so both were being written to a part of the page the client threw away.
- **Removal asks only when there is something to lose.** A `live` or `waiting` row's ✕ opens *"Turn this link off?"* → **Turn off** / Cancel; an `expired` or `dormant` row deletes on the first press and its button is titled *Remove {name}*, because nothing about it still works.
- **The question takes the row's buttons' place.** The action and the ✕ are one group (`.share-row__actions`, a `swap` target of `disclosure`); asking hides the group and Cancel brings it back whole. The design does the same (`removing` / `notRemoving`), and the reason is that the ✕ standing beside *"Turn this link off?"* is a second way to ask the question already on the screen. Cancel used to give the row back with a **blank cross**: `disclosure` writes its two labels onto the toggle, this toggle is a glyph and declares none, and the empty default was written over the ✕ — so the row lost its cross until the page was reloaded. The controller now swaps labels only where both are declared.
- **Composer:** one field either way, laid out as the design has it — a **hairline over the whole block with 16px either side of it**, the title with *Cancel* **beside it**, the field's label on its own line, then **one row** of circle *or the four device tiles*, field and *Make a link*, capped at 560 and stacking below 620, with the photo pill under it and the note capped at 60ch. Three of those were wrong: Cancel sat at the far right of the section behind a spacer, the device tiles had a row of their own above the label, and there was no rule over the block — so the composer read as a screen of its own instead of as the next row of the list it belongs to (user report: "all screens are broken"). The field is the design's compact rounded input (15px, 10/14, `--radius-md`), **not** the app's big tint pill: beside a 34px circle a 50px pill made the circle look like a picture that had failed to load. A person gets *Their name* and an initials preview that fills in as you type (a twenty-line JavaScript twin of `Avatar`, tested against the Ruby); the circle is the design's empty tint one **while it is `:empty`** and the palette colour once there are initials in it — painting the tint unconditionally left white letters on near-white, which is how it was reported. A device gets four icon tiles, *Call it* with a placeholder that follows the icon, and *"Anything that takes a Nightscout address."* **Make a link** is disabled until the name has text. **A chosen photo shows at once**, in the circle's place: the controller reads the file in the browser into a data: URL (already admitted by `img-src`, §6.2) and swaps the initials for an `<img>`, so nothing is fetched and nothing is saved until *Make a link*; *Remove* puts the initials back, and *Cancel* is a link away from the form, so the picture goes with it. It used to appear only after the link was made (issue #5).
- **Nothing is said about reachability.** There was a sentence under the buttons — *"Your Diaberry is private to your tailnet…"* — shown whenever `APP_ORIGIN` was not `https://` or the setup gate was off. **Removed** (with `Beacon::Reachability`, which nothing else read): those two variables cannot tell a tailnet from a laptop. The installer's tailscale mode is the https-with-the-gate-off case and read correctly, but `--mode=local` and every development box are plain http, so the app named a tailnet to people who had never installed Tailscale. Where a link can be opened from is an install question, and the README answers it.

### 8.10 The share panel

A `<dialog>` the profile renders open when `?panel=<share id>`, so closing it is a link back to the profile rather than state JavaScript holds.

- **The panel is the design's card**: 440 wide, 32 of padding (24/20 under 520), 22 between its parts, the eyebrow at 13px with .04em of tracking and the title at 24px bold. It had none of that padding, so every line in it ran to the card's own edge.
- **Every field here is a `.share-field`**: the label on its own line, a `--tint-cool` block that **wraps** its whole value (`word-break: break-all`, `--radius-md`, 11/14, 14px) and the Copy beside it. These were built out of `.source-field` — the Nightscout card's three-column grid — whose 74px label column the invite URL then had to fit inside: it ellipsised to *"localh…"* with the Copy button stranded in the `1fr` column beside it. Half an address is no use to anyone typing it into a display, which is why this shape wraps instead.
- **Person:** the `/i/` invite URL without its scheme + **Copy**, and *"Send this to {name} however you like. Opening it once gives them everything they need to start seeing your glucose. If nobody opens it within a week, the invite turns itself off."* — the panel's body copy at 16px in `--ink-700`, not a `meta` line: it was 13px grey, the same as the footer, so the one sentence that matters read as small print.
- **Device:** **Address** (`/b/<token>` without its scheme) with *"Your device may call this the Nightscout URL."*, and **Password** (the same token) with *"Often called the API secret, the token, or the URI secret."* — two fields because that is what a display's settings screen asks for.
- **Set it up from another device** (`POST setup_link`) mints or reuses the `share_setup` link (§3.16) and **replaces** the two fields with a **QR code** | **Link** switch — a `.segmented` track (two links in `--tint-cool`, the lit one white) on the same row as the way back out, which reads *Hide this*. The switch had a row of its own above the fields, built out of chips. The QR carries the `/d/` **link**, never the address and password: a code holding the credentials directly would be a working key readable by anyone who walked past, for as long as the share lived, where a `/d/` link is spent the moment it is opened. The link view offers the same URL to message to yourself.
- **This half of the panel is a `turbo_frame_tag "share_setup"`**, nested inside the section's own frame. *Set it up from another device* and the two switch links were whole-page visits: the dialog was torn down and built again, so the panel blinked, `om-pop` replayed, and nothing moved between the two states. `frame-swap` (§7.3) measures the frame either side of the swap and folds between the two heights over `FOLD_MS` while the arriving children fade in — the fold has to be measured because only the browser knows how tall the other view is.
- **Footer**, behind a hairline: what this link can and cannot do, in the words the person receiving it would want — *"{They / This device} can read your glucose, your insulin and your carbs. Your notes and tags stay yours."* and *"…cannot change anything, and nothing {they do / it does} can reach your pump. You can disconnect {this person / this device} whenever you like, and it stops working straight away."*
- The panel is `align-items: flex-start` with an auto margin rather than centred: on a phone held sideways a centred dialog puts its own close button off the screen.
- **The ✕ is a link into the section's frame** (`profile_path`), not an anchored page visit: closing the panel moves nothing, where `#sharing` re-rendered the document to arrive back where it already was. `dialog#dismiss` clicks it for Escape and the backdrop, so all three doors are the same one — and `dialog#disconnect` closes an open dialog, because a frame render can take one out of the document and a modal removed rather than closed is a top-layer entry the browser was never told about.
- **The panel takes its own focus** (`tabindex="-1" autofocus`). `showModal()` focuses the first focusable descendant, which drew a focus ring around the ✕ every time the panel opened; a screen reader still lands at the top of the dialog. The ✕ itself is **drawn, not typed** (`shared/_cross`, which now takes a `size` and scales its stroke back the other way), for the reason every other cross in the app is (§8.2).

**The look of all three link pages (`/i/`, `/s/`, `/d/`) is `Diaberry Invite.dc.html`.** The mark — the berry and the word side by side, 13px with .06em of tracking — then a **560** column of `--surface-card` cards at `--radius-page` with `clamp(24px,5vw,40px)` of padding, each arriving on `om-rise`. The headline is `clamp(24px,4.5vw,30px)` at regular weight (`clamp(26px,5vw,32px)`, balanced and held to 22ch where it is the whole page), the body copy **17px in `--ink-700`** and the notes 13px in `--ink-400`. A step is a 24px `--tint-cool` numeral beside a 17px line, with its content **indented 36px** under it. A credential is a `.link-field`: label above, a tint block that **wraps** all of its value, Copy beside it, note below. The app recommendations are a **hairline list of underlined links**, not tint pills. **Worth knowing is a card of its own**, with a 6px `--warm-300` dot against each line.

What was there was a sketch of that: one 420 card with 28px of padding, the headline at 20px, body copy in caption grey, the credentials in **`.source-field`'s 74px-label grid** — so the address ellipsised, on a page whose entire job is handing over an address — the apps as tint pills, and Worth knowing folded into the card above it under a hairline, where its four notes read as conditions on the sentence that had just said the setup worked (user report: "those ugly screens", "ugly as heck").

**The invite page — `/i/<token>`.** `Beacon::InvitesController < Beacon::PageController` (an `ActionController::Base` with a `plain` layout and **no `Authentication` concern**: nobody is signed in on the other side of it). Five states, all from `RevealLink#page_state` (§3.16):

1. `intro` — the owner's initials at 48 px (**never their photo**: an invite that leaked would otherwise carry a picture of them), *"{Name} asked you to look out for them."*, what the person would and would not be able to do, and one button, *Show me what to do*. **Nothing here is a credential**, so a preview fetch by WhatsApp, iMessage or Slack sees this page and learns nothing.
2. `ready` — the address and the password, behind **one green button at a time**: taking the address hands the green to the password, and taking the password finishes the page. Two green buttons side by side is two decisions where there is one. The sentence *"You can come back to this page on this phone for the next 15 minutes"* is true because `GRACE` makes it true, and there are tests at 14 and 16 minutes that say so.
3. `done` — rendered hidden inside `ready` and shown by the sequence controller, because everything on it is already on the page and asking the server again could only lose it. Carries **Worth knowing**: the alarms come from the follower's own app, readings are the last thing we heard rather than the present, they can only read, and the owner can turn it off at any time. **The swap puts the page back at the top and moves focus onto the heading.** The password is the last field on a long card, so it is taken from the bottom of the screen, and a sibling shown in place is not a visit — nothing moves the scroll for it. Measured on a 390px phone: the done panel arrived 68px down on `/s/`, where it is the taller of the two panels and the browser has no reason to correct anything, and 112px down on `/i/`, where it only corrects that far by accident; the berry and the green tick were above the fold either way. Focus goes with it, since it was sitting on a button that has just been hidden.
4. `used` — another browser, inside the grace. 5. `ran_out` — expired either way, and **a token that never existed reads exactly the same**, so nothing here says which tokens are real. Both closed states end with *"Nothing has gone wrong with {first}."*

The reveal is a `POST` carrying the token in the query string (the middleware only rewrites the bare link path), and it is refused unless the link is still at `intro` — a double tap must not move the fifteen minutes or unbind the browser that already has them.

**The self-link pages — `/s/<token>` and `/d/<token>`.** One controller and one design, because the job is the same: two values pasted into a settings screen. `/s/` is the app that uploads to Diaberry; `/d/` is a screen that follows it. The same five states and the same one-green-button sequence, with the crumb trail per app (`Trio → Settings → Services → Nightscout`, `Loop → …`, else `Your app → Settings → Nightscout`) and **two words swapped** on `/d/` so the sentences stay true on a follower device: the crumb reads *Your device*, and the intro says *"You are on the device that will follow you."*

- `/s/` names the AID from `User#aid_label`, falling back to the link's own `app_label` — **it works before any account exists**, which is the point: the wizard mints this link so the phone can be uploading before the last question is answered (§3.13). What it reveals is the upload password, which is stored nowhere else and lives on the link for its seven-day life.
- `/d/` names the screen the owner named, and reveals that share's `/b/` address and token.
- A link of the *other* kind reads exactly like one that never existed: an invite cannot be opened as a setup page, and opening it as one does not spend it.

### 8.11 Therapy (`/therapy`)

The user runs a DIY closed loop. The loop app keeps its settings on the phone and **Diaberry cannot read them.** So this page is not a mirror of the pump: it is a sheet the user keeps by hand of the settings their loop runs on, plus a timeline of every change they made to it.

The whole page is designed backwards from one gesture: *tap a setting row → a small sheet opens with the old value struck through → set the new value → one line of why → save → the row updates and a timeline entry is written.*

Two consequences worth stating plainly:

- **Nothing here syncs. Ever.** No pump read, no Nightscout pull, no reconciliation, and no pre-fill from an uploaded profile document — not for Trio, not for Loop, not for AndroidAPS. The value on screen is whatever the user last typed. (All three apps *do* upload a profile, and Loop's and AndroidAPS's carry their presets; a "fill this in from your phone" door could exist one day, and today it does not.)
- **The timeline is the actual product.** The sheet exists so the timeline can be written cheaply. When a user asks *"what did I change before that good week"*, the timeline answers.

**The tab exists only once an AID app is known.** `users.aid_app` nil is Sidecar mode, where Diaberry never learns what is behind the Nightscout it reads — so `shared/_tabs` skips `:therapy` and `TherapyController` redirects to the diary. There is nothing honest to put on the page.

#### 8.11.1 The tree is data

The sheet reproduces the loop app's own hierarchy, because the user's mental model is their phone's Settings screen. Names, grouping and order match each app's source exactly: `Insulin Sensitivities` not "Insulin Sensitiveness", `Skip Neutral Temps`, `Target Behavior` in US spelling, `Max UAM SMB Basal Minutes`. Read from source 2026-09-02 and written up in `docs/2.0/{trio,loop,aaps}-settings-tree.md`.

One file per app under `app/models/therapy/trees/`, read by a small DSL (`Therapy::Tree`, `Therapy::Row`). **Adding a setting to track is adding one line there, and nothing else changes**: the sheet, the editors, the seed, the first-run gate and the timeline all read the tree. A tree is built once at boot and frozen. `ships_preset :temp_target, "Hypo", tgt: 160, dur: 60` is a line of the same kind for a preset the app itself ships (§8.11.5).

```ruby
Trio = Tree.define(:trio, title: "Trio") do
  section :devices, "Devices" do
    group do
      enum :pump, "Insulin Pump", options: [ … ]          # no default → class one
      bool :smooth, "Smooth Glucose Value", default: false # default → pre-filled
    end
  end
  section :algo, "Algorithm" do
    group "Additionals", fold: true, note: "Most users do not need to adjust these." do … end
  end
  section :adjust, "Adjustments", presets: [ :adjustment, :temp_target ]
  preset_template :adjustment, caption: "Adjustment", label: "Adjustment",
                               placeholder: "Name it, like Sleep" do … end
end
```

**Row types.** `num`, `bool`, `enum`, `boolnum`, `sched`, `text`, plus `range` and `sched … range: true`. Freestyle text was the first prototype and it was wrong: the user retyped the unit, could write `7U` or `7 u` or `7`, and the diffs became unreadable. **Every setting has a type, and the unit belongs to the setting, so the unit is never typed.**

Row attributes: `unit`, `dec`, `step`, `min`, `max`, `scale`, `options`, `default`, `child: true`; per group `fold:` and `note:`; per section `note:` and `presets:`.

- **`unit: "@g"`** resolves to the user's glucose unit at format time, and `"@g/U"` to that unit per unit of insulin. It is also the marker that says *this number is a glucose value*, which is what makes its `default`, `min` and `max` **mg/dL in the tree** (§4.1) and its places and step follow the unit rather than the tree — 5.6 mmol/L is one decimal place stepping by 0.1, and 101 mg/dL is none stepping by 1. A test asserts every glucose value in every tree is a whole number of mg/dL, because a `default: 6.1` would be mmol/L that never got converted.
- **A ratio says what the phone's screen says: per cent.** Trio stores `Autosens Max` as 1.2, and its picker (`SettingInputSection`, every `factor` setting) prints it times a hundred — `120 %`. So does it for `Autosens Min`, both Adjustment Factors, `Weighted Average of TDD`, `SMB Delivery Ratio`, `Noisy CGM Target Increase` and the two safety multipliers. Those rows say **`unit: "%", scale: 100`**: the tree writes `default`, `min`, `max` and `step` the way the phone stores them (`default: 1.2, step: 0.05`), **the database keeps that number**, and only the screen and the editor's field speak in per cent (`Row#shown` / `Row#stored`; `dec` is the shown number's places). Nothing about a saved value or its history changed when the rows moved to per cent. An earlier draft showed these as bare ratios on a reading of Trio that had them so; the picker's own code and a phone in hand say otherwise.
- **Bounds and steps are Trio's own pickers** (`Models/DecimalPickerSettings.swift`, read again 2026-09-30), not a range someone thought sensible: a value the phone can hold is a value the sheet can hold. A row that is a glucose value keeps its bounds in mg/dL, so Minimum Safety Threshold reads 60–120 mg/dL, 3.3–6.7 mmol/L, in steps of 0.1.
- **Trio shows one Adjustment Factor at a time** — the Logarithmic one or the Sigmoid one, whichever curve is picked, and neither while Dynamic ISF is off — so both are rows, each named as Trio names it (`Adjustment Factor`, `Sigmoid Adjustment Factor`, default 50 %), each drawn only under its curve (`shown_when`, below). `Weighted Average of TDD` is a plain per cent: an earlier sheet gave it a switch the phone does not have, and the `ReadWeightedAverageAsANumber` migration turned every saved pair (and every log line about one) into the number under it.
- **Three row kinds beyond the first drafts.** `hour` is a whole hour of the day (0–23), drawn as a list in the reader's own clock (§4.9) — Trio's From and To for a scheduled SMB pause are hour wheels, not half-hours. `hm: true` on a `num` says the number is minutes and reads `1 h 30 m` (a length of time in Trio's own spelling; a value that an earlier version stored as words, a Duration of "Indefinite", still reads as it was written in the log). `closed: true` on an `enum` is a list that is the app's own to give and has no `Other…`.
- **Trio's units are Trio's spelling**: `hr` and `U/hr` where it says them, `%` for every ratio.
- **A row can be drawn only under a choice** — `shown_when: { smb: "Disable on Schedule" }`, or `{ smb: { not: "Disable" }, smbadv: true }`; every entry has to hold. The sibling is named by row id and compared with what is saved in it, or with its default where nothing has been written. Trio does this everywhere: the four ways of enabling SMBs short of Always disappear once Always is on, Dynamic ISF's curve, factors, weighted average and Adjust Basal wait for Dynamic ISF, the Fat and Protein rows wait for their switch, and an adjustment's pause hours, SMB minutes and duration wait for the answer above them. **A hidden row is not gone**: its value is kept, it comes back with what it held, and a link that names it opens nothing. Hidden rows do not count in a section's *"{n} to check"* or *"All {n} match"* — the reader is asked about what is on the screen — though confirming a section still confirms every shipped value in it, hidden ones included. The row appears when the choice is saved, not while it is being made: the sheet has no client-side reveal beyond a switch and its own number.
- **A switch with its number is one row** (`boolnum`, §8.11.7), as Trio draws it where it draws it that way: *Enable SMB With High Glucose* holds its High Glucose Target, *Use Custom Peak Time* its Insulin Peak Time, and Override Target, Reduced and Super Bolus and Show Carbs Required Badge the same. An earlier sheet drew the first two as a switch and a child row; the `MergeTrioTogglesAndTheirNumbers` migration folded them, filing the number's history under the merged row.
- **The order is the phone's.** Trio's Units and Limits come before its four schedules, and the limits run Max IOB, Maximum Bolus, Maximum Basal Rate, Max COB, Minimum Safety Threshold. Features carries Bolus Calculator, Meal Settings, Shortcuts and the one User Interface setting that shapes dosing (Show Carbs Required Badge, a switch and a threshold); Trio nests the first two under Treatments and the sheet has one level of caption, so they sit side by side. **The insulin curve is not a row**: Trio sets it from the insulin type picked in pump setup and never shows it.
- **A row added to a tree reaches sheets that already exist.** `Sheet.current` tops the sheet up on every visit (`Seed.top_up`: the rows the tree has and the sheet does not, and the same for every preset's template) — because a sheet is made once and a tree grows with the app, and a row with nothing behind it reads "—" and opens onto a 404. A row *removed* from a tree is left in the database, unread; its history still shows under the name it was saved with. A row that changes type is converted by a migration (`ReadWeightedAverageAsANumber`, `RebuildTrioAdjustments`), because `:stable` promises an update that needs no human.
- **The Units row is cut from all three trees.** The sheet is in the user's own unit throughout, so the row would only repeat a Profile setting. A test asserts no tree has one.
- **`range` is a real type**, not a single number drawn twice. Loop's Correction Range and AndroidAPS's Target are schedules of a low–high pair; Loop's Pre-Meal and Workout are single pairs. The designs drew single numbers; the sheet holds what the phone holds.

**Three classes of row, and the class is not declared** — it falls out of whether the app ships a default at all:

1. **No default survives the app's own onboarding.** The schedules, the delivery limits, the devices. Those values are provably the user's own, so the row is blank until they write it down, and the first run's gate counts them (§8.11.6). **Trio 12** (pump, CGM, insulin type, 4 schedules, 5 limits) · **Loop 13** (pump, CGM, insulin type, and all ten Therapy Settings rows — Loop's onboarding walks every one, so not one of them is a default anyone kept) · **AndroidAPS 13** (pump, BG source, insulin type, insulin curve, profile name, DIA, 4 schedules, patient type, max allowed bolus, max allowed carbs — the last three ship defaults and are asked anyway, because they scale everything else).
2. **Shown once during the app's onboarding, pre-filled.** Very likely still the default.
3. **Never shown until the user goes digging.** Almost certainly still the default.

2 and 3 are the same row here: a default is a default. What separates them is only how much a change to one tells you, and that is the timeline's business rather than the sheet's. A `default:` of `false`, `0` or `nil` **is** a default — Trio's Max IOB ships at 0 on purpose, which delivers no SMBs at all, so it is class one for a different reason: its own onboarding step demands a number.

**Sections.** Trio five (Devices · Therapy · Algorithm · Features · Adjustments), Loop four (Devices · Therapy Settings · Dosing and algorithm · Presets), AndroidAPS six (Devices · Profile · Loop and safety · OpenAPS SMB · Absorption · Temp Target presets). Deliberately out of scope everywhere: Notifications, User Interface, Services, watches, Shortcuts, Bolus Calculator, Wear, SMS, Protection — none of them shape glucose outcomes.

**One folded group per app**, collapsed by default with a right-aligned note saying why: Trio's *Additionals*, Loop's *Algorithm Experiments*, AndroidAPS's *Dynamic ISF*.

**Presets are not rows in the tree.** Trio's Adjustments screen lives on its home screen rather than under Settings, and its contents are objects the user built — so the preset section declares which `preset_template` kinds this app has, and the templates say what rows a new one is built with and what the add flow calls it. Trio has two kinds (Adjustment, Temporary Target), Loop one (Preset), AndroidAPS one (Temporary Target — it has no override presets at all). Every template row ships a default, so a new preset is never blank.

Three app facts the trees encode that the docs disagree about:

- **Loop has no DIA at all.** Insulin duration follows the chosen model — six hours for every rapid preset, five for Afrezza — so the user picks a model and never hours. Trio ships DIA 10 h as an editable number; AndroidAPS's is user-set with a 5 h floor and lives in the profile.
- **AndroidAPS master ships the SMB family ON** — SMB, SMB-always, with-COB, with-low-TT, after-carbs, UAM — where older documentation says off. Its source comments literally say *"change from default false"*.
- **AndroidAPS's therapy schedules are not settings.** They live in named profiles the user switches between with a percentage and a time shift, which is why a profile switch is a treatment at the Beacon door (§5.6) and why the Profile section carries a name row and says so in its note.

#### 8.11.2 The sheet

Header: the title **"How my {app} is set up right now"** and no subtitle — the section headers carry the state instead. The right rail is the same rail Reports and Appointments draw, over the same window, and the period control rides in the header with it. The page never claims to know anything about the pump: no *synced*, no *current*, no *active*.

State rides in the query string the way the calendar dialogs already do (`?section=`, `?fold=`), so a section left open survives a save, and the window rides along with it. **The sheet, the intro line and the timeline sit in one turbo frame** (`therapy_sheet`) and every one of those links navigates it: opening a section used to be a whole-page visit, which threw the reader back up to the tabs ("it all jumps content up"). A frame moves nothing — the cost is that tapping a section no longer writes `?section=` into the address bar, so a reload starts from a shut sheet. Deep links still open what they name. **Nothing leaves the frame**, saving a setting included: *"Experiment started"* is drawn above the card, outside the frame, and it rides in as a stream rather than costing the page a whole-page visit (§8.11.3, §8.4.3).

**The open and the shut are animated, and each animates the thing that is changing size** (`accordion_controller.js`, `--dur-slow`, the rail tile's curve — the maintainer asked for "a smooth expansion like you have on the right rail"). Opening: the rows that arrived grow from nothing to their own height and everything below slides down; folding the frame's own box instead holds it open while the rows inside are laid out at their final positions, which is a screenful of rows appearing at once. Closing: the rows are already gone by the time the swap lands, so the collapse starts at the press and the swap is held until it finishes. Anything else that changes the frame's height — a row opened for editing, a group folded away — folds the frame between the two heights, and **only upwards**: a frame getting shorter with nothing arriving has already re-laid its contents, so a fold there is an empty white gap closing under them. Switching straight from one section to another is deliberately one animation, not two in a row: half a second to answer a tap is worse than the section above simply being gone. The animation itself is `controllers/fold.js` (§7.3), shared with the two other things on the app that open and shut. And a fold **clips, it does not shove**: a flex column given a height shrinks its children rather than clipping them, the sheet (which clips its own rows) absorbed all of it, and everything below slid for the length of the fold — a press on the 13th of a month landed on the 6th. `flex:0 0 auto` on the frame's children while it folds; a test samples a day cell every frame and fails if it drifts more than 2px.

- **One white bordered container holds every section.** The section is the container; rows inside it are separated by hairlines, not by cards.
- **All sections are collapsed on load, and exactly one can be open** (`?section=algo`). About 55 rows on a Trio sheet, and two open sections made the page unreadable — every row is still one tap away. Tapping an open section's own header shuts it.
- **The header carries one state slot**, in this order: *"{n} to write down"* in `--green-700` while anything in the section is blank; otherwise *"{n} to check"* in `--ink-300` while anything is standing on a shipped default; otherwise *"None yet"* for a preset section with no presets — Trio's and Loop's on a fresh sheet, never AndroidAPS's, which ships three (§8.11.5); otherwise nothing at all. **Both of them name a job and both count.** The second used to read *"At {app}'s defaults"*, which is a claim about a whole section and was false wherever some rows had been written down and some had not — three devices the user had chosen sat under a header saying the lot was standard. Counting them was not enough on its own either: *"{n} still {app}'s"* reads as a complaint about the page rather than as a thing to do (2026-09-12). And the second is **a first-run nudge and nothing more**: it goes for good the moment tracking starts, because after that the sheet is a record rather than a form and a header still asking would be nagging about a job with no end. Which row is which is on the row itself, for as long as it is true.
- **A row standing on a shipped value says so, in words, after the value**: `Autosens Max · · · 1.2 [Trio's]`. A shipped value and a written one differ by one shade of ink — `--ink-400` against `--ink-700` — and that was the whole of the difference, which is a signal nobody has been told how to read and most people cannot see at all (2026-09-12: *"i cannot even recognise whats grey and whats not"*). It sits after the value, where the eye already is, rather than before the name, which would push every name out of line and stack thirty-eight of them down the left of the Algorithm section. **It is a label, not a task**: there is nothing to tick, nothing to clear, and the only thing that takes it away is the number becoming the user's. A checklist was built first and thrown away — thirty-eight boxes read as thirty-eight chores, and a box ticked by opening the section would have recorded a claim nobody made (user report: *"boooring to check all of them"*).
- **Row: 44 px tall, name 15.5 px, value right-aligned, then a `›`.** A blank value reads `—` in `--ink-200`; a shipped default reads in `--ink-400`, quieter than the user's own `--ink-700`. The ink is a hint, not the signal — the label above is the signal.
- **Child rows** — the six settings that are "a toggle, and if on, these fields apply" — are indented 22 px and drop to `--ink-600`, so the pair reads as one thing.
- **Foldable groups** render their caption as a fold header with the page's caret and a right-aligned note saying why they are folded away; one open group at a time (`?fold=algo/additionals`).
- **Every caret on the page is the same glyph** — `M1 1l4.5 4.5L10 1`, 11×7, stroke 1.2, `currentColor`, rotated 180° when open — on section headers and group folds alike. One partial, and a test asserts there is only one `d`. **It turns through the 180 rather than jumping**, over the same `--dur-slow` the panel takes: the CSS `transition` these carets have always declared never once ran, because a frame hands back a new caret already at its destination, so `accordion` animates it (§7.3). A foldable group is a panel in its own right for the same reason — `data-accordion-key`, and a caret that turns; a group that does not fold carries no key, because it arrives with its section and two panels arriving at once is not an opening.

**Hairline arbitration**, and it is a rule because it caused visible bugs. A row's top hairline is hidden when it is the first row, when it is open, when the row above it is open, when it is hovered, or when the row above it is hovered. Otherwise `var(--border-hairline)`. Without it, hover and open states cut a line through the middle of the highlighted area. All five cases are CSS — `:first-child`, `:hover`, `:hover + .th-row`, `.is-open`, `.is-open + .th-row` — so the only thing the server decides is which row is open.

#### 8.11.3 The change sheet

`?open=<key>` renders the sheet **in place of the row**, inside the section, inside the same turbo frame everything else on this page opens and shuts inside (§8.11.2). Not a modal — a modal costs a dismiss tap, and this is a thing you do twenty times a year. Exactly one of `open` and `edit` (§8.11.5) at a time: opening either closes the other.

Top to bottom: the setting's **name**, its **old value struck through** — visible for the whole edit, because it is what the user is reasoning against, and reading *"not written down"* on a row nobody has filled in — then *"{app}'s default, not yours yet"* when the row is standing on a shipped value, and *"since {date}"* when it has a history. That last one is deliberately **not** on the collapsed row: it made the row cramped, and it belongs where the user is deciding whether to touch the setting again.

Then the typed editor, one per row type: a stepper (`−` / input / `＋`) with the unit baked in beside the field and the input **sized to its content** — a full-width input made every sheet look like a form; a Toggle; pick-one chips with **the current option removed**, because you cannot pick what you already have, and *Other…* revealing a text field placeheld *"Type it as {app} calls it"*; a Toggle that reveals a stepper when on; two steppers for a range; a single line for text; and the segment editor for a schedule.

**Two separate gates, and both are needed.**

- **`valid`** is the browser's own answer. Every number field carries the row's own `step`, `min` and `max` resolved for the unit on screen, so `checkValidity()` is the whole test and the native input does the clamping and the rounding.
- **`dirty`** is the form compared against a snapshot taken when the sheet opened — `FormData`, so it needs no knowledge of what a setting means. A value put back the way it was stops being a change.

**And a grey Save says why.** A button that goes inert with nothing on screen explaining it is the one thing in this sheet that reads as broken (2026-09-12: *"shouldn't we say something somewhere? so the user wouldn't be this is broken"*), and the first-run button already has the answer: a quiet note beside it saying why it is grey (§8.11.6). So the foot of the change sheet carries `Therapy::Value.bounds` — *"Between 0.00 and 5.00 U/h, in steps of 0.05."* — shown exactly while `valid` is false. Said as **a range rather than a refusal**: it is the same sentence before you get it wrong as after, so it is also the hint standing on a row nobody has written down yet, and one line answers all three ways a number field can be refused — empty, out of bounds, off the step. The step is named only where it is coarser than the decimals already imply, and printed to its own precision: a carb ratio is written in whole grams and moves half a gram at a time, so the row's places would read *"in steps of 0"*. A bound is **already resolved for the unit on screen** by `min_for`/`max_for`, so the sentence formats it directly rather than through `format` — which would read a scalar on a `sched` row as nothing at all — or `number`, which would convert a glucose bound a second time.

Save is enabled only on both. This closes a real hole: the user could otherwise pick their current option, write a reason, and log a change that was not a change. `Because…`, the date line and the warning are gated on `dirty` too — you cannot write a reason for a change you have not made. A `bool` keeps **both** states, unlike the enum chips: a toggle stuck on one state reads as broken, and `dirty` is what stops a non-change there.

**Most of the revealing is CSS, not JavaScript.** *Other…* reveals its field, a `boolnum`'s stepper appears when its toggle is on, and a chip lights up when picked — all off `:checked` on a `visually-hidden` radio or checkbox, which also makes choosing the browser's job. What is left for `therapy_editor_controller.js` is the two gates, the stepper, the date, and the schedule's circular day. It reads data attributes and the form's own fields and submits the form; it fetches nothing.

**Schedules.** One row per segment: `from [00:00] to [06:00]`, the value, its unit, and an `×`. **The day is a circle**: editing a segment's `to` moves the *next* segment's start, and the last segment's `to` is the first segment's start — so the two rows that share a boundary always agree and the day is covered with no gaps. A `to` is therefore never stored and never submitted; it is a second way of editing one boundary. `＋ Add a step` clones a `<template>` whose fields carry no name until they are in the list, so an unused template submits nothing. The `×` is not offered on the last step: a day has to be covered.

**The times are a half-hour list, not the browser's time box.** An `<input type="time">` is drawn by the device — AM/PM on a US-style phone, 00–23 on a European one — so the one place a person types a time looked different on every phone and ignored the account's clock. Each time is a `<select>` of the 48 half hours (`Clock.options`, §4.9), **labelled in the reader's clock** (*7:30 pm* or *19:30*) and **valued as stored**, `"HH:MM"` 24-hour, so nothing the server reads or stores changes. Loop and Trio schedule in half hours and AndroidAPS by the hour, so the list offers every start they take. A last `to` is the first segment's start, so ending at midnight reads *00:00* / *12:00 am*, never *24:00*: every select in one editor has the same options, and the last one cannot have a label of its own.
- **A stored start off the half hour is kept as an option** in that editor, in its place in the day. Without it the browser would show the first option, submit it, and open the editor already dirty — and saving would change somebody's basal without their touching it. A system test opens a schedule holding *07:15* and asserts the Save stays grey and a save of another field keeps it.
- **Every select in the editor, the template's included, has identical options**, one list built once per editor. The circular day copies one select's value into another, and a value the other does not offer silently becomes nothing. Every list starts with a blank (`—`, value `""`), which is the template's *not chosen yet* for `required` and for the suggestion below.
- **A new step is suggested on the grid and never on a start that exists**: halfway between the last start and midnight, rounded to the half hour, stepping later and then earlier past anything taken. It used to suggest *23:30* again after a last start of *23:30*, a duplicate `Therapy::Input` refuses.
- The select is drawn as the same box as the value beside it, with no caret, like the Profile range pickers (§8.8). On an iPhone it opens as the system wheel.
- **A narrow box takes two lines.** A row is about 470px (570 for a range), and on a phone the editor is nested three cards deep with some 205px of its own, so the row used to scroll sideways under the box's clipping edge with the start time cut off. A container query on `.th-sched` — the box, not the screen, like the question row's (§8.5) — wraps it below 560px: the times on the first line, *"[12:00 am] to [7:15 am]"* with the word *from* dropped (the select still carries it as its label), and the values, unit and `×` on the second. The fields share their line but never shrink under the widest thing they hold, because a field that hides a digit reads as a different number; below about 360px a row wraps further rather than clip.

**The date.** Stated as text, not offered as a control — it is today almost every time. *"Saved as today's change. [It was earlier]"* opens **the app's own month calendar**, never the browser's date input, with the future out of reach. Picking a day closes the calendar and the line becomes *"Saved as 14 August 2026. [Pick another day]"*, with *"It was today after all"* inside the calendar.

The calendar is **its own turbo frame** (`GET /therapy/calendar?cal=YYYY-MM&on=YYYY-MM-DD`), for one reason: the value and the reason the user has typed live in the sheet's form, and a month-stepping navigation would take both with it — so the frame navigates and the form does not. A day is a plain `<button>` rather than a link, for the same reason: the controller writes it into a hidden field and closes the calendar without leaving the page. The frame is **eager, not lazy** — lazy was tried and is a race, because a month stepped before the first response lands is overwritten by it.

**The same-day warning.** Loop users fall into a settings doom loop: change three things, learn nothing, change three more. The page pushes back **once** and never blocks. When the day being saved already carries a real change — not the origin, not a section's defaults kept before the start (§8.11.6) — an inline notice appears above the save row: *"You changed Max IOB today. See what that does before changing more."* for one, *"You changed 2 settings today. …"* for more. **"today" only when the day being saved is today**: backdating onto a busy day is exactly the case this warning is for, and a line that said "today" about last Tuesday would be the one sentence on the page that is not true, so an earlier day is named — *"You changed Max IOB on 14 August 2026. …"*, the same format the date line beside it uses (2026-09-03). One line is rendered per day that carries something and the editor picks the one for the date being saved, so stepping the calendar costs no request. The save button then turns coral and reads **Save this change anyway** — still fully enabled. We recommend; the user decides.

One line per day that carries a change is rendered at once and the editor picks the one for the date being saved. The alternative is asking the server on every tap of the calendar, which would take the half-typed change with it; only days that carry something have a line, so this is a handful of strings even on a year-old sheet.

**`Therapy::Change.record!`** does the whole save in one transaction: read what the editor sent through `Therapy::Input`, refuse it if it is unreadable or reads the same as what is there, patch the setting (`value`, `state: "own"`, `changed_on`), and append an entry — `change` normally, `written_down` when the row was blank, and **nothing at all when the sheet has not started** (§8.11.6).

**`Therapy::Input` is `Value`'s mirror**: what an editor sent, read back into the shape the column stores. Two rules run through it. A **glucose value comes back as whole mg/dL**, the way the phone holds it and the way the trees write their defaults — it still round-trips, 7.8 mmol/L storing 141 and reading back 7.8. And **a number outside the row's bounds is refused rather than clamped**: the editor clamps as you type, so a request that arrives out of range was not made by the page. Two segments starting at the same minute, a range the wrong way round, and an enum option nobody offered are refused on the same reasoning. A toggle turned off keeps the number it was holding.

**Save stays in the frame, and the sheet shuts before the swap lands.** Two separate faults, one gesture (2026-09-12: *"when i change a setting and press save the screen jumps up… it just makes you dizzy"*, then *"when i press save it just bam pushes it back"*).

The first was `data-turbo-frame="_top"` on the form, there because saving can start an experiment and *"Experiment started"* is drawn above the card, where a frame render would have thrown it away. A whole-page visit lands at the top of the page, so writing down five settings in a row meant scrolling back down four times, past a screenful of sections each time. The line rides into the frame as a stream now (§8.4.3), so the response is a plain redirect answered as a **frame navigation** and the page does not move.

The second is that a frame swaps its children in one go, so the sheet was cut away the instant the answer landed and everything under it jumped up by a sheet's height. So the close is in two halves, the way a section's already is (§8.11.2): **the press starts it and the swap waits for it**. `therapy_editor` folds the sheet on `submit` and on Cancel — the same departure, and only one of them writes anything down — and holds Turbo's `event.detail.render` until the fold has finished. It folds to **the height of a row**, measured off the rows the sheet sits among rather than written down, because a row is what arrives in its place: folding to nothing would slide everything below up and then drop it back those 44px, which is one motion made into two. `.is-leaving` runs `om-pop` backwards over it, so the sheet retracts rather than being cut.


**Door two: watching what a change does (§8.4.3).** Once tracking has started the sheet's foot carries **two** submit buttons, not one and a toggle: *Save and monitor it* (green, `monitor=1`) and *Save without monitoring* (outline). A toggle under *Because…* added a control and two lines of explanation to a sheet that was already dense; putting the choice in the button removed both. The change is logged either way — the second button is the difference between logging it and finding out what it did.

- Both are **inert until the value really moves**, so the row never changes shape.
- In the same-day **warn** state both stay and the first turns coral and reads *Save and monitor it anyway* — we recommend, the user decides.
- **Before tracking starts** the sheet keeps its single *Save*: nothing is logged, so there is nothing to monitor (§8.11.6).
- Monitoring creates an experiment watching **the whole day for a fortnight** from the day the change is filed, `source: "therapy"`, carrying the entry's id and its reason as the note. Its text is the change itself — *Autosens Max → 1.2 → 1.4*, *Basal Rates → 3 segments changed* — and for a first write the new value alone (*Max IOB → 6 U*), because `Diff.delta` says *written down as 6 U*, which after an arrow reads oddly.
- **Two settings changed on one day cannot be told apart**, so the second joins the first: the ids are appended, the text becomes *Two settings changed on 3 September*, and the verdict adds *"You changed two settings that day, so this is about the day, not any one of them."* The button says so before it happens — it reads *Save and add to today's experiment* on a day that already carries one. A change on another day is its own experiment; a run that was stopped collects nothing.
- **Backdating gets its answer at once**: a change filed three weeks ago has already produced its verdict, so creation enqueues the job rather than waiting for two in the morning.
- The status line follows the save, with **See it in Patterns** (§7.2).
#### 8.11.4 The timeline

**The timeline is the actual product.** The sheet exists so this can be written cheaply; when the user asks *"what did I change before that good week"*, these lines answer. Heading via `shared/_section_rule`, newest first, grouped by day — and **hidden entirely until `started_on`**, because before that nothing is logged and a timeline with nothing in it is not one (§8.11.6).

- **Date column 84 px**, `13px --ink-300`, format `3 Aug` — **months always abbreviated**, so a long one cannot break the column. **The year hangs under the date** in `11.5px --ink-200` when the day belongs to a different year than the day above it; on the newest day, only when it is not this year, so a timeline never opens by stating the obvious.
- **One 9 px dot per day** on a 1 px `--warm-200` spine. **Each day draws its own segment**, from its own dot to the next day's, so the line is continuous with **no stub above the first dot or below the last** and no gap between days. The dot has no white halo — the halo was the "gap" bug. The `origin` dot is `--warm-300`: a starting point, not a change.
- **Several changes on one day share one dot and one date** and stack under it, which is the shape the same-day warning is designed to produce (§8.11.3).
- **Entry line**: the setting's **name** in `--ink-800`, then the **delta** in a lighter weight and colour. They must not read as one long title. A schedule that moved in more than one place says `3 segments changed` and then says which, one line beneath per changed segment.
- **A delta off the app's own value names the app**: `Trio's 1.2 → 1.4`, not `1.2 → 1.4`. The plain form states the old number as a fact about the user's therapy, and where the row was still standing on a value Diaberry filled in from the tree and nobody ever confirmed, it never was one — it was our guess, and a year later nothing else on the page would say so. The entry carries `from_default` for exactly this, written at the moment it was still true (§3.20). It never appears on a first write, which has no old value to claim, nor on a schedule, which has no default to move off. This is the one place the shipped/written distinction has a consequence, which is why the sheet labels it too (§8.11.2).
- **Reason** underneath in `--ink-400`; an entry without one offers **Add a reason**.
- The `origin` entry reads *"You wrote your settings down"* with the sub-line *"Anything before this exists only if you remember it."*, takes no reason, and is **always the last line of the whole timeline** — a change made the same day sits above it. On the day of the start it is the **only** line: everything settled before the start, sections' kept defaults included, is what that one line says.
- `app_switched` renders *"Switched from Trio to Loop"* and nothing else, because that is the whole of what it says. A legacy `kept_defaults` entry (§8.11.6) is not rendered at all.
- **Hover drops every other entry and every other dot to `.42`** over 160 ms, opacity only: the rest of the sheet steps back so you can read one change. All of it CSS — `:has(.th-entry:hover)` is what lets a day's own dot, date and year follow the entry the pointer is actually over, including when two entries share that day.

**Nothing here is read out of a text column.** Every delta and every per-segment line is computed at render time from the values the entry stored, through the one formatter (§8.11.7) — so a change of display unit or a fix to a piece of copy reaches an entry written a year ago, and `therapy_changes` has no `delta` column for a test to find.

**The log survives the sheet changing under it.** An entry keeps its own copy of the setting's name, so a row renamed in the tree or a preset the user has since removed still says *what* changed. A removed preset's row is still found by its id among the templates, so its numbers still format; where even that fails the entry keeps its name and simply does not claim to know how the numbers read.

**Editing in place.** Three things about a line the user already wrote can change, and each is a tap on the thing itself. `PATCH`/`DELETE therapy/changes/:id`; there is no `create` — an entry is written by saving a setting, never by hand.

- **The reason** edits inline (`inline_edit`): tap the text, Enter saves, Escape puts it back, and the underline is on the text only. An entry without one shows **Add a reason**, which is the same editor.
- **The date** opens the same in-app month calendar, anchored on the month the day already sits in rather than on this one, with **"Leave it where it was"** to close it. **Picking a day rewrites `changed_on` for every entry on that day** — several changes share one dot and one date, and anything else would split a day in two under the user's hand. A day cannot be moved into the future.
- **Removal** follows the sharing-settings pattern: the `✕` appears on hover (CSS `:hover`, plus `:focus-visible` for a keyboard), then an inline confirm — **Remove** and a Cancel link, no question: the button says what it does and the row is the change — **no dialog and no toast**. **The setting's value is untouched**: removing a line removes the history of a change, not the change, because the sheet still says what the setting is and it still is that.
- **The origin takes no reason and cannot be removed**: it is where the record begins.
- **Only one of these at a time, and opening any of them closes the change sheet.** The date and the removal confirm ride in `?edit=date-<id>` / `delete-<id>`, which is also what `Page#open_row` reads to close the sheet — so the rule is the URL's and needs no JavaScript. The reason editor is `inline_edit` and therefore client-side, so it is the one that does not close the sheet; it renders no extra chrome and competes with nothing.

#### 8.11.5 Presets

Trio's Adjustments screen lives on its home screen rather than under Settings, and its contents are **objects the user built** — so this section is not a fixed list of rows, and adding to it is adding a row to a table (§3.18).

- **Each preset is a group**, captioned with the app's own word for it: `Adjustment · Sleep`, `Temp Target · Walk`, Loop's `Preset · Cruise`. "Adjustment", not "Override" — that is what Trio's UI calls them.
- **A preset is a fold, shut until asked for**, one open at a time in `?fold=preset-<id>` — the same fold Additionals is, and for the same reason: an adjustment is eleven rows, and a sheet with a dozen presets was a page to scroll for the one wanted. The shut group says in its right-hand note what is inside it (`80% · Indefinite`, `8.0 mmol/L · 1 h`), so the list reads without opening any. The ✕ that removes one sits **beside** the fold, not inside it — a link cannot hold a link — and both it and its Cancel carry the open fold, so asking and thinking better of it leave the page as it was. A preset arrives **open** when it is added, because filling it in is the next thing.
- **A fold survives its own rows.** A row's tap, the change sheet's Cancel and its Save all carry the fold the row sits in (`Page#fold_of`), and a group that holds the open row is open whatever the URL says. Until this was so, tapping a row inside a fold shut the fold and the editor with it — nothing under Additionals could be changed.
- **`＋ Add new` → the kinds this app actually has → a name → Add it.** Three steps, each a state in `?add=` (`pick`, then the kind), so the flow survives a back button and closes the change sheet on the way in. Trio offers **Adjustment** and **Temporary Target**, Loop offers **Preset**, AndroidAPS offers **Temporary Target** and nothing else — it has no override presets at all. The name field is placeheld *"Name it, like Sleep"* or *"Name it, like Walk"*: a preset is named for what it is for.
- **A new preset arrives with its template's rows at their template defaults, all of them `own`** — the user made this object, so every value in it is theirs by construction and none is a default standing in. Trio's adjustment is the rows of its Add Adjustment form, from the top: Basal Rate Adjustment, Also Inversely Change (ISF/CR · ISF · CR · None), Override Target (a switch and a glucose), Disable SMBs (Don't Disable · Disable · Disable on Schedule) with the From and To **hours** under it, Override Max SMB Minutes with SMB and UAM minutes under it, and Enable Indefinitely with a Duration under it — eleven; its temp target two (Target Glucose, Duration); Loop's preset three; AndroidAPS's temp target two. **A row is drawn only while the choice above it says so**, as on the phone: the From and To hours only under Disable on Schedule, the SMB and UAM minutes only while Override Max SMB Minutes is on and SMBs are not disabled outright, the Duration only while Enable Indefinitely is off (`shown_when`, §8.11.1). A hidden row keeps its value. A Trio duration is a length in minutes read as Trio reads it, `1 h 30 m`, moved in steps of five; the temp target's Start Time is not a row, because it is the moment one is started and Trio will not save a preset with one in the future. Loop's preset duration stays an enum with an Indefinite chip, because Loop's is.
- **Removal** is a `✕` on the caption row → inline **Remove** and Cancel, with no question (the caption is the preset). The caption row holds a fixed height and the confirm's buttons are smaller than it, so **nothing below the caption moves** when the question appears — a system test measures the top of the rows before and after. Its settings go with it: they belong to the object, and the object is gone.
- **A preset's rows are ordinary settings**, keyed `preset:<id>/<row>` off the preset's **id** so two presets called Sleep never collide, and they edit through the same change sheet as any other row — same editors, same two gates, same timeline entry.
- **AndroidAPS ships three, and they are created with the sheet.** Eating Soon (90 mg/dL for 45 min), Activity (140 / 90 min) and Hypo (160 / 60 min) are on every AndroidAPS phone — as numbers in a settings screen rather than as objects the user built, but a sheet that opened at *"None yet"* was wrong about what that user's loop can already do (2026-09-03). They are declared in the tree (`ships_preset`, §8.11.1) and written by `Therapy::Seed.ship`, which runs **once, when the sheet is created, and never again** — `Seed.fill` is idempotent and runs on every visit to the sheet (§8.11.1), so shipping from there would resurrect a preset the user had removed. Trio and Loop ship none, because their apps ship none. Once created they are ordinary presets: editable, removable, and removed for good.
- **Neither adding nor removing a preset writes a timeline entry.** The timeline is a record of settings changing, and a preset that has never run has changed nothing. Worth revisiting: a preset is part of the behaviour the loop has available, and the timeline will never show that Sleep was created.

The definitions live here and never leave the phone in either direction. When a preset actually *runs* it arrives at the Beacon door as a treatment and the day's adjustments lane draws it (§8.3.5) — and the two are deliberately **never joined**: the lane displays what the wire carries.

#### 8.11.6 The first run

The first-run state is **the same page**, not a separate onboarding layout. And the reasoning that makes it work is this:

**An empty Therapy page is not an empty page.** The loop app ships a value for most of its settings, and on a fresh install those values are correct — so class two and three rows already hold the right thing, and only the class-one rows are genuinely unknown (§8.11.1). For Trio that is 12 rows out of 64.

- **A blank row reads `—` in `--ink-200`**; a row standing on a shipped default reads it in `--ink-400`, quieter than the user's own. The section header carries the state in its one slot, as always.
- **Filling a blank row is not a change.** There is nothing to change from, so the sheet drops `Because…`, the date line and the same-day warning, the button reads **Save**, and the struck-through old value reads *"not written down"*. Nothing is logged (§8.11.3).
- **The timeline does not exist yet.** The whole block is hidden until `started_on`.

**Keeping a section's defaults.** A section holding shipped values offers one link at its foot: **"All 38 match"**, and at one row it names the row — **"Smooth Glucose Value matches"**, because *"Keep {app}'s defaults for these 1"* is not English and left the reader asking which one. It is also the only way to say *yes, mine* about a value without changing it, since the change sheet refuses a value that reads the same as the one already there. It flips those rows to `own` and **writes nothing to the timeline**. The affordance exists only before the start, and everything settled before the start is one line there — *"You wrote your settings down"*. It used to write one `kept_defaults` entry per section, dated today: a Trio first run then opened with three of them stacked above the origin, and the same-day warning counted them, so the first real change read *"You changed 4 settings today"* (2026-09-10). Sheets started before 2026-09-11 still hold those rows; the timeline skips them and the warning does not count them.

- The rows' `changed_on` stays **nil**. They confirmed these values, they did not change them, so the sheet must not claim a date it does not have — and the change sheet's *"since {date}"* line stays quiet.
- It is a **first-run affordance only**. Once tracking has started the link is gone and the endpoint refuses: from then on a default row is changed through the change sheet like any other, and says *"{app}'s default, not yours yet"* while it does.

**The foot of the sheet, before the start.** Three lines, and **the count appears in exactly one of them** — the intro and the note both carried it once ("12 settings are yours to write down", then "12 of your 12 settings still to write down"), which read as the page repeating itself on the one screen a new user meets first (2026-09-12).

1. An intro that names what is wanted and why, and never counts: *"Your pump, your targets, your settings. Write them down so Diaberry can track them over time."*
2. The task line, the only one that counts: *"Just getting started? Fill in the blank {n} fields. Otherwise, copy your whole setup."* — *"Fill in the last blank field"* at one, because "the blank 1 fields" is not a sentence. **Both kinds of user in one sentence, and the question is rhetorical**: a fresh install really is at the app's defaults and only the blanks want anything, while a phone two years into looping is not — and its owner has to copy the lot or the sheet's starting point is a fiction the timeline will repeat forever. Nothing branches on the answer and nobody is gated behind it.
3. A note beside a grey inert **Start tracking changes**, saying only why the button is grey: *"Ready when nothing is blank."* The button is rendered rather than hidden: it is the shape of the thing the task line is counting to.

At zero the task line is gone, the note reads *"Your setup is written down. From here, Diaberry tracks what you change."* and the button turns green.

**The gate is on all of the class-one rows, deliberately** — Trio 12, Loop 13, AndroidAPS 13. The user is recording a starting point, and a starting point with holes in it is not one. `POST therapy/start` refuses too, not only the button: a hand-made request should not be able to start a sheet the page would not.

Pressing it sets `started_on` to today and writes the `origin` entry, dated today, and the timeline opens with **the origin as its only line** — one dot, whatever was confirmed or written down on the way there. After the start the foot of the sheet is one quiet line: *"Every change you make from here is tracked over time."*

#### 8.11.7 One formatter, one differ

`Therapy::Value` is **the only place a therapy setting becomes a string** — the sheet's rows, the change sheet's struck-through old value, the timeline's deltas and the lines beneath them all go through it, so a row and its own history can never disagree about how a number reads.

`Value.format(row, value, units:)`:

| type | reads |
|---|---|
| `num` | `7 U`, `0.70 U/h`, `55 min`, `20%`, `120%` — **no space before a per-cent sign, one space before every other unit.** A `scale: 100` row is stored as the phone stores it (1.2) and reads times a hundred |
| `bool` | `On` / `Off` |
| `boolnum` | `On · 55 min` / `Off` — the number is only worth showing when the toggle is on |
| `enum`, `text` | as they are, including an option the user typed under *Other…* |
| `range` | `6.7–8.3 mmol/L`, en dash; a pair whose ends round to one number reads as that number |
| `sched` | the collapsed preview: `0.70–0.90 U/h  |  6 segments`, or plainly `9 g/U` when there is one segment. Listing six values was unreadable at a glance. A range-valued schedule spans from its lowest low to its highest high |
| nothing written down | `—` |

- **Glucose resolves at format time**, so a value stored in mg/dL prints as mmol/L with nothing converted in the database (§4.1).
- **`Value.bare`** is the same value with its unit left off, for the left-hand side of a delta: `30 → 90 min` says the unit once because both halves share it.
- **`Value.same?`** is the honest test of *did this change* — the two values as the reader would see them. Two mg/dL values a hair apart are one number in mmol/L, and a change nobody can see is not a change, which is what stops a save from logging one.
- **False and zero are values.** Only `blank` means nothing has been written down.

`Therapy::Diff.delta(row, old, new, units:, first_write:)` gives the one line beside the setting's name, and `Diff.lines` the lines rendered underneath. Both are computed at render time from what the entry stored (§3.20).

- Scalars: one line, `old → new`, with the unit once at the end.
- **A schedule change is never old → new.** Its times are the stored `"HH:MM"` starts written through `Clock` in the reader's clock (§4.9) — the examples here are 24-hour; on 12-hour the first reads `7:30 am · 5.3 → 5.0 mmol/L` — while sorting and matching stay on the stored string. It is a segment's value changed (`07:30 · 5.3 → 5.0 mmol/L`), a start time moved (`07:30 → 08:00 · start moved`), a segment added (`added 12:30 · 0.80 U/h`) or one removed (`removed 12:30 · 0.80 U/h`) — or several at once, and then the delta is `3 segments changed` with each line beneath it. The most clinically important changes would otherwise be the least legible: *"0.70 · 0.85 · 0.80 · 0.90 · 0.85 · 0.75 → 0.70 · 0.85 · 0.80 · 0.90 · 0.85 · 0.80"* says nothing at all.
- **A boundary that moved is one edit, not a removal and an addition.** A segment whose value is unchanged and whose start time is not is paired up and reported as a move, which is what the user actually did; whatever is left unpaired really was added or removed.
- Lines come in the order of the times they concern.
- `first_write: true` — a blank row getting a value after tracking began — reads `written down as 7 U`, because there is no old value to point at.

#### 8.11.8 Switching AID app

The Profile chips in *Where my data comes from* are the only thing that changes `users.aid_app` after the account exists (the wizard sets the first one, and switching to Sidecar mode does not clear it). `Therapy::Sheet.switch!(from:, to:)` is called there, explicitly, because the sheet's log has to say which app was left behind and only the save site knows that.

**Nothing is migrated.** A basal rate that came off a Trio screen is not a fact about Loop, and the two apps do not even agree on which settings exist — Loop has no DIA at all. So:

- **The old sheet and its whole log stay exactly as they were**, which is what keying a sheet on `aid_app` rather than on the user is for (§3.17). Switching back finds it again, started date, values, presets and timeline intact.
- **The new app gets a fresh sheet**, filled from its own tree and unstarted, so the first run runs again for it (§8.11.6).
- **One `app_switched` line is written in the new sheet's log**, dated today, reading *"Switched from Trio to Loop"*. It is written **only when the old sheet had started** — a sheet the user never started has no history to explain. Being in the new sheet's log, it stays invisible until that sheet starts, and then sits above the origin as the first thing that happened.
- **Back and forth in one day is one line, not a stutter**: a switch to an app that already has an `app_switched` line for the same journey today writes nothing.
- Profile's notice says so out loud: *"Now set up for Loop. Your old Therapy sheet is kept."*

`aid_app` nil is Sidecar's shape: no sheet, no tab, and nothing lost — `Sheet.current` returns nil and creates nothing, and picking an app later is a first sheet rather than a switch.

### 8.12 The .berry file (`Berry::*`)

A `.berry` is **one file** that holds everything a person wrote, set or logged in Diaberry, made to be brought into a new, empty Diaberry: a new server, self-hosted to hosted or back, a new domain. **The screens call it a backup** (*Download a full backup*), because that is the word people have and what it is to them: the file to keep so everything can come back. It is not the server's nightly backup (§13.3), which is an exact copy of the disk that only opens with the old server's `SECRET_KEY_BASE`; a `.berry` is plain content that whichever server receives it seals again with its own keys. It leaves from Profile → Export (§8.8 item 6) and replaces the JSON download, which held half a record: no Therapy, no experiments, no `source_uid` on any row, so a restore followed by a live sync would have added every reading twice. **Reading a file, checking it and restoring it are built, and so are the two screens that take one in: the sign-up's (§8.1) and the profile's (§8.8 item 6b)** (§8.12.5).

**Rulings.** *One file, not a zip:* a zip of several files was tried on paper and turned down; the brand is in the file, not in its name. *The inside is plain, documented text,* which `gunzip -c` prints. That is not a lock and is not described as one: the CSV is already readings in a spreadsheet, and another instance has to be able to open the file, so a format only Diaberry could read would break *you can always leave* (and GDPR Art. 20's "structured, commonly used and machine-readable format" is exactly what this and the CSV are). *Always everything:* the span chips never reach it, because reports are recipes that redraw from the readings (§3.11) and a short span would bring them back hollow. *Followers and AID info are never in it* (§8.12.4). *No password in version one;* whoever holds the file can restore it, so it is as sensitive as the CSV, and a password can be added later without changing a record.

#### 8.12.1 The container

**A gzip stream of UTF-8 text, one JSON object per line, `\n` terminated,** written and read with Ruby's own `Zlib`, **no gem,** a batch at a time, so memory stays flat at five years (§11.3). The gzip header carries the original name `diaberry.jsonl` and the comment `Diaberry .berry file, format 1`, so `file` and `gzip -l` say what it is. The download is `application/octet-stream`, named `diaberry-<yyyy-mm-dd>.berry`, and sent `Cache-Control: no-store, no-transform` and **never a `Content-Encoding`**: the body already is gzip, and that header would make a browser undo its only layer and save readable text under a `.berry` name. (Measured 2026-09-30: `Rack::Deflater` adds a harmless second layer to a gzip body, leaves it alone under `no-transform`, and Thruster adds nothing. The one thing that breaks the file is our own code saying it is encoded.) Whoever reads it must therefore be forgiving about the wrapper, and recognise a berry by its **header record, never by its name.**

- **Line 1, the header:** `{"t":"berry","format":1,"app":"Diaberry 2.0.1","made_at":"<ISO-8601 UTC>","schema":<newest migration version>}`.
- **Then the records,** `{"t":"<type>", …columns}`, in the order of the table below: the small and hand-written ones first, the three big collections last. Authored rows go by `id`; machine rows by `(day, time, id)`, which rides each table's index and is the order the cursor walks.
- **Last line, the trailer:** `{"t":"end","counts":{"profile":1,"avatar":0,…}}`, every type, zeros included, in file order. gzip's own checksum catches a download cut short, and the counts catch a file that inflates fine but lacks records.
- **Field names are the column names.** Instants are ISO-8601 UTC **to the microsecond** (`2026-09-29T07:45:10.250000Z`), so writing the file again gives the same file; day-only fields are ISO dates; booleans are booleans; a `json` column is a real object; a text column is a string. **The Therapy `value`, `old_value` and `new_value` are text that holds JSON and travel as the exact string,** never parsed and written again (the keys would come back in another order). **Glucose is mg/dL, always** (§4.1): the file has no display unit and no `unit` field.
- **Decrypted in the file.** Values are read through the models, so the 🔒 columns (§6.3) leave as the text they are; the receiving server seals them with its own keys. That is what lets a file cross between servers with different secrets.
- **`day` is not in the file.** Nothing but `Zones::Timeline#day_of` writes it (§3.4), so the receiver files every row itself from the zone periods it has restored. A hand-edited file cannot put a row under the wrong day.
- **Versioning.** A format number newer than the reader knows is refused plainly (*"made by a newer Diaberry, update first"*); older ones always open; a record type the reader does not know is skipped and counted; a field it does not know is ignored; a field that is missing takes the column's default.

#### 8.12.2 The records

`Berry::RECORDS` (`app/models/berry.rb`) is the list, in file order, with the columns each carries and, for every other column of the table, the reason. *Mode* is what a restore does with it (§8.12.5): **replace** is hand-written and is cleared and written again with its own ids, so the links between rows (an experiment's `therapy_change_ids` and `appointment_id`, a preset's id inside `therapy_settings.key`, `day_tags.tag_id`) survive with no remapping; **add** is a machine's, inserted by its `source_uid` and never deleting anything.

| `t` | Table | Mode | Columns in the file |
|---|---|---|---|
| `profile` | `users` | fields | `name, date_of_birth, diagnosed_on, units, clock, low_mgdl, high_mgdl, timezone, count_carbs, patterns_seen_at` |
| `avatar` | Active Storage | photo | `content_type, filename, data` (base64; the photo is already downscaled to 512 px, §6.5) |
| `zone_period` | `zone_periods` | replace | `id, kind, city, zone, starts_at, start_minute, ends_at, end_minute, created_at, updated_at` |
| `tag` | `tags` | replace | `id, name, position, created_at, updated_at` |
| `day_tag` | `day_tags` | replace | `id, tag_id, day, created_at, updated_at` |
| `question` | `questions` | replace | `id, text, done, position, created_at, updated_at` |
| `appointment` | `appointments` | replace | `id, visited_on, window_start, window_end, period_label, stats_snapshot, questions_text, agreed_text, created_at, updated_at` |
| `report` | `reports` | replace | `id, title, preset, sections, period_start, period_end, questions_snapshot, created_at, updated_at` |
| `experiment` | `experiments` | replace | `id, text, note, window, days, started_on, state, outcome, verdict, verdict_data, decided_on, source, pattern_rule, therapy_change_ids, appointment_id, seen_at, deleted_at, created_at, updated_at` (the soft-deleted ones too: nothing is ever destroyed, §3.21) |
| `pattern_mute` | `pattern_mutes` | replace | `id, rule, subject, muted_until, created_at, updated_at` |
| `therapy_sheet` | `therapy_sheets` | replace | `id, aid_app, started_on, created_at, updated_at` |
| `therapy_preset` | `therapy_presets` | replace | `id, therapy_sheet_id, kind, name, position, created_at, updated_at` |
| `therapy_setting` | `therapy_settings` | replace | `id, therapy_sheet_id, therapy_preset_id, key, value, state, changed_on, created_at, updated_at` |
| `therapy_change` | `therapy_changes` | replace | `id, therapy_sheet_id, setting_key, setting_name, kind, changed_on, old_value, new_value, reason, from_default, count, created_at, updated_at` |
| `basal_profile` | `basal_profiles` | add | `source_uid, starts_at, schedule, document` |
| `treatment` | `treatments` | add | `source_uid, occurred_at, kind, insulin, carbs, rate, duration_min, automatic, label, percentage, target_low, target_high, timeshift_min, indefinite, raw` |
| `on_board_sample` | `on_board_samples` | add | `source_uid, sampled_at, iob, basal_iob, bolus_iob, cob, device` |
| `reading` | `glucose_readings` | add | `source_uid, measured_at, value_mgdl, trend, device` |

**The profile is a partial record.** Only the details the person wrote: the name, dates, units, clock, range, time zone, whether carbs are counted (`count_carbs`, nil when nobody said, §4.8) and when Patterns was last seen. Never `aid_app`, `source_mode`, `webauthn_id`, `recovery_nonce`, `authenticated_at` or `setup_finished_at`: they describe the server the file lands on, not the diary. **Machine rows carry no `id`, `day`, `created_at` or `updated_at`:** they get new ones on arrival, and nothing refers to a machine row. **Written-by-hand rows keep their `id`, `created_at` and `updated_at`,** which is the Therapy timeline's order within a day, a report's *made* date and an experiment's history.

**Two things that look like AID info do travel, because they are record rather than wiring:** the `device` text on readings, treatments and on-board samples says where each row came from, and the Therapy sheets are keyed on an app name (`therapy_sheets.aid_app`) because they are the settings the person wrote down for that app and the history of changing them (§8.11.8). The account's *current* app still comes only from the new wizard.

#### 8.12.3 What stays out

Every other table, each with its reason in `Berry::LEFT_OUT`: `day_stats` (derived, rebuilt after a restore, §3.7), `device_status_documents` (a two-hour cache, §3.14), and the keys, none of which is ever a record and none of which a file can create: `passkeys`, `devices`, `shares` (and the **names** of shares), `reveal_links`, `upload_credentials` and `nightscout_connections`. The Active Storage tables (the photo travels as the `avatar` record), the cache and queue tables and Rails' own bookkeeping are infrastructure.

#### 8.12.4 Followers and AID info are never in a file

Decided 2026-09-30. *Followers* is `shares`, `reveal_links` and anything about the read door's links; *AID info* is the account's own `aid_app` and `source_mode`, the upload password, and any Nightscout address or secret. After a restore on a new server the person picks their app and connects as on any new install, and makes follower links again; nothing in the file pre-answers or pre-fills those steps. **After moving, point Trio, Loop or AndroidAPS and any follower apps at the new address.** An unknown record type in a file is skipped, so a hand-edited file that adds one of these creates nothing.

#### 8.12.5 Taking a file in

**The reader** (`Berry::Reader`) reads a file one line at a time and trusts none of it: nothing in a file is ever used as a path, a class name or a method, and nothing is written. **It is forgiving about the wrapper and strict about the contents.** The first two bytes say what it was handed, never the name: gzip (`1f 8b`), gzip inside gzip (up to two layers; three is refused as not a berry), or JSON lines as they are, because a proxy, a browser setting or an antivirus on the way can decode a download or wrap it again (§8.12.1), and nobody should lose a diary to that. Whether it is a berry at all is the header record's to say. **Three things are capped,** each a way to hurt the server: the file as it arrived (`MAX_UPLOAD_BYTES`, 512 MB), the bytes **actually inflated** (`MAX_INFLATED_BYTES`, 4 GB), counted as they come out across every layer so that a small file inflating into a flood stops the moment it has gone too far and not at the end of it, and a line (`MAX_LINE_BYTES`, 256 KB), read with a limit so a file with no line breaks cannot fill memory. The photo's line has a cap of its own (`MAX_AVATAR_LINE_BYTES`, enough for the largest original `Avatar` keeps, 25 MB of base64), because a machine without libvips keeps the original and a file this app wrote must never be refused by this app. JSON is parsed with `max_nesting` 16 and no `NaN` or `Infinity`, and text that is not UTF-8 is refused, not guessed at. A blank line is skipped but counted, so a line number means what it does in an editor.

**The check** (`Berry::Check`) is one streaming pass that writes nothing, and refuses everything the database would turn away, because a restore writes in chunks that cannot be rolled back as a whole: **the header first,** with a format number this Diaberry knows (a newer one is *newer*, never *not a berry*); **every record of a known type** with each field cast to its type and held to the values the database's `CHECK` constraints allow, and to `NOT NULL` where the table says so (a field the file leaves out takes the column's default, one it does not know is dropped, an unknown **record** type is skipped and counted, which is why a hand-edited file cannot create a follower, a credential, an app or a connection, there being no type for them); **the profile exactly once,** judged by the model's own rules (a name, a range that makes sense, a date of birth that is not in the future) and a time zone that exists, at most one photo that is base64 of an image, and trips that return after they arrive; **for the tables that are written again whole, no two rows with one id or one unique key, and no row pointing at a record that is not there,** settled at the end because a reference can point forward; **the trailer last,** its counts equal to what was read. An instant must carry its zone, which Ruby's own parser does not insist on. It produces a `Berry::Summary`: the format, who made it and when, the count of every type, how many records it skipped, the first and last reading, the profile and the current home, small enough for the wizard's cookie.

**A refusal is a `Berry::Refused`:** a reason (*not a berry*, *newer*, *damaged*, *too large*, *invalid*), the kind of record and the line, and **never a value from the file**, in the sentence, in the detail (a column of ours, never the file's own word) or in a log. The sentences are in `config/locales/en.yml` under `berry.refusals`, for a person holding a file that does not know what is wrong with it: *"That is not a Diaberry backup file."*, *"This backup was made by a newer Diaberry. Update Diaberry first, then try again."*, *"This backup is damaged or incomplete. Download it again and try once more."*, *"This file is too large to take in."*, *"This backup has something Diaberry cannot use in it (treatment, line 4211)."* **`bin/rails berry:check FILE=path`** prints the summary or the refusal, with the reason, the kind of record and the line, and changes nothing. Measured on a file of a million readings: eight seconds, and memory flat.

**The restore** (`Berry::Restore`) takes a checked file into the account that exists, and is run by `BerryRestoreJob` (the backfill queue, one at a time, a two-hour duration so that Solid Queue does not take a long one for dead) or, over SSH, by **`bin/rails berry:restore FILE=path`**, which needs `CONFIRM=1` in production and an account to restore into. **Clean slate for what the person wrote, and never a delete for what a machine wrote** (B6). It checks the file again first, because a stale check is not to be trusted, and then:

1. **What the person wrote is replaced in one short transaction.** The profile's fields are written with `update_columns`, so the account's `follow_home` does not run and its `aid_app`, `source_mode`, `webauthn_id` and `setup_finished_at` are not touched. Every table of the hand-written records is cleared, children first, and written again with `insert_all!` in file order, which is foreign-key order, **with its own ids and instants**, so the links between rows survive with no remapping. `insert_all` fires no callbacks, which is wanted: an experiment is not decided again, tags and questions keep the positions the file gives them. SQLite raises its autoincrement counter on an explicit id, so whatever is made afterwards has an id above every restored one. The plaintext goes in and the attribute type seals it with this server's keys, once. Afterwards the home the profile names is made the current home (`ZonePeriod.follow_home!`, which also gives a file with no zone periods its first), the photo is replaced (left alone if it is the same bytes, removed if the file has none), the user is touched and `Current.zones` dropped.
2. **The machine's rows are added, in chunks of 5,000, each its own transaction,** with `insert_all` on `source_uid` so that a row already there wins: whatever arrived first stays, older than the file, newer than it or overlapping it. `day` is computed from the timeline the restored zone periods make, `created_at` and `updated_at` are the moment of arrival. A chunk that finds the database busy (an AID's upload holds the lock for a few milliseconds, and the connection already waits five seconds for it) is tried again up to three times.
3. **Rows that were already there are filed again** with `Zones::Refile` over their reach, if, and only if, the restored timeline is not the one they were filed under.
4. **The totals** of every day a restored row landed on, and of every day whose totals were made for another target range (the profile may have changed it), are rebuilt.
5. **Sidecar only,** a Nightscout walk (`BackfillJob`) reaching back to the file's last reading and two days beyond, at most `EVERYTHING`. Default mode cannot fill the gap: an AID uploads new data only.

**Progress** is a Solid Cache key (`diaberry:berry:progress`, like the backfill's): `state` (`running`, `done` or `failed`), `phase` (`checking`, `writing`, `filing`, `refiling`, `totals`, `finishing`), `done` and `total` (rows, while filing) and, when it failed, a `message`. A restore that has been quiet for ten minutes is not running (`Restore.running?`), whatever it last said: a bar must never run with nothing moving.

**It can be run again, and is meant to be.** What the person wrote is replaced, what the machine wrote is skipped where it is there, so a restore that stopped, or a job Solid Queue ran twice, is finished by running it again. The job purges the staged file only when the restore is done; a restore that stops keeps it, with the reason in the progress. **A failure says its phase and its class and nothing else,** in the log, the progress and the error: the message of a failed insert is its SQL, and the SQL is the diary. The job does not raise, so that message is not retried or kept in the failed-execution table, and what to do next (try again, or go in without history) is the person's to decide. An account erased under a restore ends it quietly, with nothing more written (§6.5).

**Measured.** Forty thousand records taken in while an AID uploaded every twenty milliseconds: three seconds, thirty-four uploads landed meanwhile and none was refused, the slowest waited 0.57 s. The database file holds none of the sealed text afterwards. **Five years of a closed loop** (1.1 million readings, treatments and on-board samples): written in 44 s, checked in 9 s, restored in 80 s (14,000 rows a second), with live objects growing by 0.3% across the restore (`PERF=1 bin/rails test test/performance/berry_restore_test.rb`; §11.3).

**The road a backup travels.** A backup is sent and read inside one request, so the front end has to stay patient for as long as that takes. Measured on 2026-09-30 with the production arrangement (Thruster in front of Puma), a real 70 MB backup of random data, 1.5 million readings: sent at full speed it was read, checked and answered in 12.5 s and the receipt showed every reading. **Sent at 12 Mbit/s, an ordinary home upload, Thruster cut the request off at exactly 30.0 s with a 502**, having taken 46 of the 73 MB: its defaults give a client 30 s to send a request and 30 s to be answered, and a five-year backup (about 30 MB) is borderline on such a line and a larger one fails. The image therefore sets `HTTP_READ_TIMEOUT` and `HTTP_WRITE_TIMEOUT` to 600 (§13.1); with them the same slow upload took 60 s and succeeded. Thruster has no cap on the body (`MAX_REQUEST_BODY` is 0) and the app's own cap is 512 MB (`Reader::MAX_UPLOAD_BYTES`). **Behind nginx the same holds twice over:** its defaults refuse any body over 1 MB and give up after 60 s, so the README's snippet sets `client_max_body_size 600m` and 600 s timeouts. Holding a connection open for ten minutes is the price of reading the file before keeping it; making the check a job would remove it, at the cost of the refusal no longer arriving where the file was chosen.

**Not tried.** Choosing a file on an iPhone. The field has no `accept`, because an extension with no registered type can grey the file out there, so the worst case is a picker that shows every file; nothing can be made unchoosable. Whoever first imports from an iPhone is the test.

#### 8.12.6 Keeping the list honest

`test/models/berry_records_test.rb` holds `RECORDS` and `LEFT_OUT` against the database: **every table is in one or the other, every column of a table in the file is carried or has a reason it is not, each column is written as the type its model reads it as, the allowed values of a column are exactly what its `CHECK` constraint allows, and the erase list (§10.5) and the file agree on what a diary is.** A table or column added without a decision here fails the suite. `test/models/berry/restore_test.rb` holds **the strongest test in this work: a diary is written, the account erased, a new account made that is nothing like it, the file taken in, and written again, and the two files are the same file, line for line**, for the small diary, for one of volume taken in in chunks, and for the synthetic seed. Around it: a reading that was there is there after (older than the file, newer and overlapping); the same file twice adds nothing; rows filed under another clock are filed again; new ids sit above the restored ones; no experiment is decided again; every sealed column is sealed on disk and reads back as it was; a restore that stops is finished by running it again and says nothing of the diary; and `restore_concurrency_test.rb` uploads through the write door while one runs. `test/integration/onboarding_backup_test.rb` and `berry_import_test.rb` hold the two screens that take a file in, each gate switched off in turn (the word, the passkey, reading the file first, the agreed-to marker) and a browser test each for the wizard and the profile. `test/models/berry/reader_test.rb` and `check_test.rb` hold the hostile files: a truncated gzip, a stream that inflates past the cap (given a small one to hit), a file with its wrapper taken off or put on twice or three times, a line past the cap, no header, a newer format, an unknown record type, an unknown field, a wrong trailer count, every value the database would refuse, `NaN`, nesting, duplicates and dangling references, and each is refused with nothing written, asserted by the count of every table. Their unique keys and references are held to the database's own indexes and foreign keys, like the allowed values. `test/models/berry/writer_test.rb` holds a golden file (`test/fixtures/files/berry/golden.jsonl`) of a small diary with a line of every type; the file is checked in because it is the format in examples.

---

## 9. Insights catalogue

`Insights::Engine.for(window, hidden_tags:)` runs every rule, collects candidates `{rank:, dot:, title:, body:, ask: (nullable)}`, returns the **top 3 by rank**. All copy is plain-words, second person, no jargon. Percent/window figures are always the *filtered* window (hidden tags excluded).

**Every string a rule says lives in `config/locales/en.yml` under `patterns.rules.<key>`** — `title`, `body`, `ask`, `counter` — and nowhere else. A string that interpolates a count has to agree with it: either it pluralises its own noun in Ruby (`%{noun}`), or it is an i18n `one:` / `other:` pair and `counterweight` passes `count:` beside the worded `%{m}`. A test asserts that of every `counter`, because *One days were fully covered.* shipped for a fortnight before a fixture happened to land on it. A string built in Ruby is a string the copy-laws test cannot read, and that test is the whole point: it walks the `patterns.*` subtree and fails on **worse, bad, poor, failure, over-correct, over-treat, fighting, took over, missed, forgot, should, compliance, control**, on an em dash anywhere, and on any rule `title` that is not exactly one sentence. Placeholders are read as written, so a variable cannot be named for a forbidden word and slip through.

Three of today's strings changed to pass it: the Period-over-period pair became *More time in range than the period before.* / *Less time in range than the period before.* (deviation I — the second was *Worse than…*, and its partner followed it for symmetry; the rewrite in §9 rule 5 later folded the pair into one title carrying both numbers), the Rebound-highs body lost *over-correction is the usual suspect*, and the Choppy-days body lost its em dash. Six `ask` templates lost *should* — *What would you change?*, *would you adjust my basal?*, *What would you look at first?*, *How do I treat a low without overshooting?*, *Would my ratios or my timing need to change?*, *What would you change about my overnight basal?* — and Toughest weekday's *worst day* became *hardest day*, which is not on the list but is still a grade.

Every candidate also carries what the tab needs around the claim: **`evidence`** (the days behind it, §8.4.2, built lazily and only for the three that survive), **`subject`** (what an Ignore applies to when a rule can fire about more than one thing — an afternoon, a Friday — and `""` otherwise) and **`window`** (the part of the day an experiment started from this pattern watches).

**Every rule tries its levers in one order: logged, then the loop, then the denominator.** What somebody typed comes first — a bolus, grams, when a meal was dosed — because it is the thing they can change. When that gate cannot be met, the low rules and the highs rule ask what the loop itself uploaded (§5.8): how much insulin it said was still working at the moment (`IOB_LEVER_UNITS`, and `IOB_LEVER_BIG_UNITS` after a large dose), and whether it had already taken the basal to zero. A sample speaks for a moment only within `IOB_MATCH_MINUTES` of it; a day with no samples contributes nothing and the gate fails honestly, which is what somebody with no loop, or with data from before they installed one, should get. Most people log carbs, some never will, and a loop gives most of its insulin without a hand on it — a tab that could only speak to the first group would be silent for half its users. When no lever fires the body **is** the counterweight, and the grey line under the rows is then not drawn twice (§8.4.2).

**Every number the tab is decided by lives in `Insights::Thresholds`** — the card's three points of time in range, two of time low and four of CV; the 70% sensor wear and seven days under which the card says it cannot tell; a verdict's three points and 90% interval; how long an ignored pattern stays ignored; and each lever's own gate (§8.4). A threshold hidden in a rule body is one nobody can find and nobody can tune, so there are none. `Insights::Words` holds what the sentences interpolate — number words nought to twelve for anything read as a sentence, digits for a readout — and its clock time and whole hour (`Words.clock`, `Words.hour`) hand straight to `Clock` (§4.9). A clock time in a Patterns string is a placeholder filled that way rather than a literal: the dawn strings take `%{early}` and `%{later}` ("at 4 am … by 8 am") and their ask `%{from}` and `%{to}` ("between 4 and 8 am"), from the rule's own `EARLY_MINUTE` and `LATER_MINUTE`. The overnight-lows ask says its hours in words instead, like its own title — *"…between midnight and six. What would you change about my overnight basal?"* — because a placeholder would have made it half words and half clock on the 24-hour setting; the experiment ideas do the same (*no snacking after nine*, *dinner before seven*). Every example time in the tables below is written 12-hour, and reads as `Clock` would write it on the 24-hour setting. `Insights::Stats` the mean, median and seeded bootstrap interval behind a verdict (§8.4.3).

The core five rules (keep the exact copy patterns):

| # | Rule | Fires when | Copy | rank |
|---|---|---|---|---|
| 1 | Time-of-day highs | any of the four day-windows (overnight 12–6, morning 6–11, afternoon 11–5, evening 5–12) has ≥ 20% readings above range, **and** at least one day of its own reached a quarter above range inside it — a window a fifth above range on every day and a quarter above on none has nothing to open | "{k} of {n} afternoons ran above range, 11 am to 5 pm." — the days the rows show, out of the days with readings in that window. **Lever:** the median pre-bolus of the meals **inside the window** on the days that ran high, against the median on the days that did not. **Gate:** ≥ 3 dosed meals on each side and ≥ 10 minutes between the medians. → "On the afternoons that ran above range, meals were dosed 5 minutes after eating; on the six that stayed in range, 15 minutes before eating." **Fallback:** the counterweight. + ask | `above%` |
| 2 | Low days | ≥ 2 days in the window contain a reading < low | "{n} nights {period} you went under {low} between {from} and {to}." — the hours drop out of the title when the lows are spread through the day. **Lever:** the last real bolus in the three hours before each low, classed *meal* or *correction* by the grams logged around it, or an exercise adjustment that started in the same window. **Gate:** ≥ 3 lows and at least half of them sharing one cause. → "{j} of them followed a correction bolus after {h}." **Fallback:** the counterweight. + ask | `60 + n` |
| 3 | No lows | zero readings < low | "No lows in this period." / "Nothing under {low} {unit}." | `5` |
| 4 | Toughest weekday | the hardest weekday's TIR is ≥ 8 pts under the average of the others (weekday needs ≥ 2 days of data) | "Mondays ran 0% in range against 100% on your other days." — the two numbers move out of the body, and the title stops grading the day. **Lever:** of that weekday's instances, how many had a low and how many ran above range in the evening (17:00–24:00, ≥ 25% of it); the larger side wins, and a day can be on both. **Gate:** ≥ 3 instances and the winner on at least half of them. → "Four of the four Mondays had a low, around 1 pm." or "…ran above range in the evening." **Fallback:** the counterweight. + ask | `40 + gap` |
| 5 | Period-over-period | \|ΔTIR\| ≥ 5 vs previous window | "Less time in range than the 2 weeks before, 100% to 75%." — one title carrying the direction and both numbers. **Lever:** each part of the day pooled out of `day_stats.hourly` on **both** sides (never the readings table, SPEC §11.2); a part's contribution is its share of the period's readings times how far its TIR moved. The winner is the part that moved the way the period moved, furthest. **Gate:** ≥ 7 days behind carrying `hourly`, and the winner carrying at least half the whole move. → "The afternoons account for most of it: 100% above range against 0% before." — below range instead when that side moved further. **Fallback:** the counterweight. + ask when it dropped | `30 + |Δ|` |

Eight further rules, same shape:

| # | Rule | Fires when | Copy | rank |
|---|---|---|---|---|
| 6 | Dawn climb | median glucose at 08:00 slot exceeds the 04:00 slot by ≥ 36 mg/dL (2.0 mmol), **and** at least one morning was measured within half an hour of both four and eight | "Your glucose climbs from {a} at 4 am to {b} by 8 am, most mornings." — or "…on {k} of {n} mornings." when fewer than half of the measured mornings climbed. The medians are pooled over the period, the count is mornings measured at both ends, so the two can come apart. **Lever:** climbing mornings with no carb entry and no hand-given bolus between 03:00 and 08:00. **Gate:** ≥ 5 climbing mornings and at least half of them clean. → "{k} of {n}. It happens with nothing eaten and no insulin given." **Fallback:** the counterweight — which is the honest answer when breakfast is inside the window. + ask | `25 + rise_mmol×5` |
| 7 | Rebound highs | ≥ 3 low **episodes** are followed by a reading > high within 2 h of the episode starting | "{k} of your {n} lows turned into a high within two hours." — the same episodes the rows show, counted once each. **Lever:** the grams logged in the half hour from the moment each low bottomed out, median to the nearest 5 g. **Gate:** ≥ 4 lows with grams logged and ≥ 2 on each side. → "The lows that turned into a high were treated with about 30 g; the two that stayed in range with about 15 g." **Fallback:** the counterweight. Group `:rebound`, shared with Recovery after a low. + ask | `35 + n×3` |
| 8 | Lows after big boluses | ≥ 3 **large boluses** are followed by a low episode starting within 3 h. Large is ≥ 1.5× the median of the period's **hand-given** boluses of at least `BOLUS_MIN_UNITS` — never the loop's own SMBs, which on a looping pump put the median at a quarter of a unit and would make "large" mean 0.4 U | "{k} of your {n} boluses over {u} ended in a low within three hours." — the pairs the rows are; the old title counted low *readings* over rows that counted boluses and said 18 above three of them. **Lever:** `carbs_near` each large bolus, median to the nearest 5 g. **Gate:** ≥ 3 covered boluses on each side. → "The three that ended low covered meals of about 30 g; the three that did not, about 80 g." **Fallback:** the counterweight. + ask | `35 + n×3` |
| 9 | Weekend gap | \|weekend TIR − weekday TIR\| ≥ 8 pts (each side ≥ 2 days) | "Weekends ran 100 points lower in range than weekdays." — the gap in the title, not two percentages in the body. **Lever:** the day's first carb entry of ≥ `FIRST_MEAL_GRAMS` (10 g — a slow Saturday often starts with a coffee and a pastry), its median minute and its median pre-bolus, each side. **Gate:** ≥ 4 weekend days and ≥ 4 weekdays with a first meal. → "The first meal came about three hours later on weekends and was dosed with the meal, against 15 minutes before eating on weekdays." — or, when the two start within `MEAL_SHIFT_MINUTES`, only the dosing half. **Fallback:** the counterweight. + ask | `20 + gap` |
| 10 | Best stretch | longest run of consecutive days ≥ 70% TIR is ≥ 4 days | "Your best stretch: {n} days in a row." / "From {date} to {date}, all above 70%." (no ask — celebrate) | `10 + n` |
| 11 | Choppy days | ≥ 3 days with day-CV > 40% | "Five days swung more than 40% around their average." — the count and what swinging means, in the title. **Lever:** a big day's carbs for **this** person — the 75th percentile of `carbs_g` over the days they logged anything on, to the nearest 10 g — and how many of the choppy days cleared it. **Gate:** ≥ 3 steady days with carbs logged, and at least half the choppy days over the threshold. Note the threshold only rises above the ordinary days when the choppy ones are more than a quarter of the logged ones, which is the honest shape of a quantile. → "Five of them were days you logged 140 g or more." **Fallback:** the counterweight — which is also what a person who logs nothing gets, rather than a guess. + ask | `15 + n×2` |
| 12 | Sensor gaps | window sensor wear < 70% | "We could see 67% of this period." — what we saw, not what was lost, and no sentence explaining that missing data is bad. **Lever:** readings each part of the day should have held and did not (`expected_count / 24` an hour, floored at zero), summed over the period — readings, not days, because a night missing four hours and a night missing ten are not the same gap. **Gate:** one part holding at least half of everything missing. → "The gaps were mostly between midnight and six, on 14 nights." counting the days that part was thin on, not the days the whole of which were. **Fallback:** the counterweight. No ask | `50` (data-quality warnings float up) |
| 13 | Overnight lows | ≥ 60% of all low **readings** fall between 12 am–6 am, **and** at least one low **episode** bottoms out there — a dip that begins before six and reaches its lowest after it is a morning low, and has no night to show | "{k} of your {n} lows were between midnight and six." — episodes, which is what the rows below it show; a period holding one low says "Your only low {period} was between midnight and six." **Lever:** the loop had the basal at zero for at least 60 of the 120 minutes before the nadir. **Gate:** ≥ 3 overnight episodes and at least one of them cut. → "On {j} of those nights the loop had already cut your basal for over an hour before the low." **Fallback:** the counterweight. + ask, quoting the same share the title says | `45` |

**Wave one**, new in this release, same shape:

| # | Rule | Fires when | Copy | rank |
|---|---|---|---|---|
| 14 | Recovery after a low | ≥ 5 low episodes came back into range, **and** at least one of them went above range within 2 h of coming back — with none, the first clause alone is good news wearing a warning's colours | "After a low you are back in range in about 30 minutes, and above range within two hours on three of the six." **Lever:** the grams logged in the half hour from each overshooting low's nadir, median to 5 g. **Gate:** ≥ 3 of them with grams. → "You logged about 30 g for them." **Fallback:** the counterweight. Group `:rebound`, shared with rule 7. + ask | `30 + K×3` |

| 15 | Meal response by slot | the user logs carbs (§4.8), and two meal slots each hold ≥ 6 meals of ≥ 20 g that moved something, with ≥ 36 mg/dL between their median rises per 50 g | "Breakfast rises about twice as much as lunch for the same carbs: 5.8 against 2.9 mmol/L per 50 g." — *about three times* over 2.75×, *about twice* over 1.75×, *more than* otherwise. **Lever:** what one of those meals looks like. **Gate:** a bolus found for ≥ 4 of them. → "A breakfast here is about 49 g and 4.6 U of insulin." **Fallback:** the counterweight. + ask | `25 + gap_mmol×5` |

| 16 | Dosing before a meal | the user logs carbs, and one slot holds ≥ 4 meals dosed ≥ 10 min early and ≥ 4 dosed with the meal or after, both with a rise, and ≥ 27 mg/dL between the two median rises | "Lunches you dosed ten minutes early peaked 2.4 mmol/L lower than the ones dosed with the meal, 56 against 28." **Lever:** the counts themselves; there is no second gate. The body **is** the counterweight: "The 28 dosed with the meal peaked at about 15.3 mmol/L." Both groups are shown as sources, early ones first. + ask | `25 + d_mmol×5` |

| 17 | Overnight insulin trend | ≥ 4 nights of ≥ 70% coverage in the first third of the period and ≥ 4 in the last, ≥ 15% between their median overnight insulin, **and** the nights did not move the way the insulin did (± 9 mg/dL) | "Your nights are taking 15% more insulin than at the start of this period, for the same numbers." The two medians are the whole claim, so the body **is** the counterweight: "The first 29 nights averaged 12.5 U of insulin; the last 29, 14.4 U." Both sides come out of `day_stats.hourly` and the treatments already loaded. Ask only when it climbed — less insulin for the same numbers is an answer, not a question. Window `nights` | `30 + |p|/2` |

| 18 | Exercise afterglow | ≥ 4 exercise sessions (one an hour at most), ≥ 2 of them followed by a low episode within 8 h, and that happening ≥ 2× as often as in the same eight clock hours on the period's days with no session at all | "In the eight hours after exercise you went low on four of six sessions, about three times as often as on other days." — *about twice* under 2.75×; *and hardly ever on the days without one* above ten, where the multiple stops being a number anyone can hold; *and never* when the quiet days held none. **Lever:** when it arrives. **Gate:** ≥ 3 hits. → "The low came about six hours after the start." **Fallback:** the counterweight. Group `:presets` | `35 + K×3` |

| 19 | Presets that end low | a preset label with ≥ 6 uses, and the one with the largest share ending in a low ≥ 0.5. A low counts from `PRESET_LEAD_MINUTES` after the preset began to two hours after it ended (an open-ended one is given eight hours) — **not** in the first half hour, or the commonest preset anybody has, "Low treatment" set on the way down, is the one this rule accuses | "Your Cruise preset ended in a low on five of ten uses." **Lever:** what the preset sets, off the row the app uploaded — a target, a percentage, or both. **Gate:** a use carrying either. → "It aims at 5.5 mmol/L." **Fallback:** the counterweight, which is also what a Trio `Exercise` gets: it uploads a name and a duration and nothing else. Group `:presets`, subject the label | `35 + K×3` |

| 20 | Site age outcome | ≥ 6 site changes in the period (one a day at most), buckets 1 / 2 / 3 / 4+ each holding ≥ 3 days, time in range falling or level from day one through day three, and ≥ 8 points between day one and the lowest bucket | "Day four or later on a site is your lowest: 63% in range against 78% on day one, over 18 sites." Days before the first change in the period belong to a site whose start is out of view and are skipped. The gap is the whole claim, so the body **is** the counterweight: "Two sites held up on day four or later." — counted as **sites**, since the last bucket holds two days of each. Needs the kit kinds (§5.6) | `30 + gap` |

| 21 | Sensor first day | ≥ 6 sensor starts with half a day of readings on the new sensor (≥ 36) **and** three whole days of `hourly` behind it, a median difference of ≥ 18 mg/dL against the same twelve clock hours on those three days, and ≥ 70% of the starts sharing its sign | "Your sensors read low for their first twelve hours, six of seven times." The size of it is the whole claim, so the body **is** the counterweight: "About 1.0 mmol/L under the days before; One sensor read about the same." Needs the kit kinds (§5.6) | `40 + K×2` |

Wave two is designed and not built; §14 lists what was deliberately left out.

Rules 1–3 and 13 are mutually deduplicated (never show both "lows on N days" and "overnight lows" — keep the higher rank). Each `ask` template is a first-person question ready for the clinic, e.g. rule 6: *"My glucose climbs from {a} to {b} between 4 and 8 am. Is this dawn phenomenon, and would you adjust my basal?"*. "Ask about this" creates a `Question` with that text (skip if an identical question exists).

Unit-test every rule against hand-built reading fixtures (§12).

---

## 10. Background jobs & scheduling

| Job | Queue | Trigger | Work |
|---|---|---|---|
| `BackfillJob` | `backfill` (concurrency 1) | onboarding completes; "Check again" on empty source | §5.4 walk, progress in Solid Cache |
| `BerryRestoreJob` | `backfill` (concurrency 1, `key: "berry"`, duration 2 hours) | a `.berry` file is taken in (§8.12.5) | `Berry::Restore`: the check, what the person wrote, the machine's rows in chunks of 5,000, refiling, day totals, and for Sidecar a walk back to the file's last reading; progress in Solid Cache; **purges the staged file only when done** and never raises, so a failure is not retried or kept with a backtrace |
| `SyncNightscoutJob` | `default` | recurring: a fast poll every 5 min and a deep sweep every 6 h (`args: [ deep ]`), plus manual Refresh (deep), plus the **chase** (`args: [ chase ]`): one fast run the previous successful run booked for the moment the next reading is due, retried a minute later at most twice; skipped if a backfill is running, and the fast poll alone stands down after 3 failed checks | §5.5 |
| `RecomputeDayStatsJob` | `low` | target-range save; timezone change task | batch-recompute stale `day_stats` |
| `RefileDaysJob` | `low` | a trip, move or undo reaching more than 92 days (§8.8) | files that stretch's rows again and rebuilds its days (`Zones::Refile`); Profile says *"Re-sorting your days"* until it ends |
| `ExperimentVerdictJob` | `low` | recurring daily at 2am; and once on the spot when a backdated experiment is created | decide every kept, running experiment that is `ready?` and has no verdict yet (§8.4.3). **Written once**: an experiment that already carries a verdict is skipped, so a run's answer cannot change under the person after they have read it — which is also what makes the job idempotent. One `day_stats` query and a 2,000-resample bootstrap per run, well under a second for ten of them |
| `CleanupJob` | `low` | recurring daily | prune Solid Queue finished jobs, Active Storage orphans, expired device sessions; **null the `secret` on spent `upload_setup` links** (§3.16); **delete reveal links 30 days past expiry** (an expired link is what a share row reads to say *ran out 20 Aug*, so it outlives its own expiry); **discard an abandoned pending credential and everything it let in** (`Beacon::PendingCredential`, §3.13); prune the devicestatus ring buffer belt-and-braces (§3.14) |

Both Nightscout jobs share one concurrency semaphore (`key: "nightscout"`, `duration: 15.minutes`). The duration is what a semaphore left behind by a killed process costs, and it only has to outlast the slowest real run — a deep sweep or a backfill, both minutes, even paging years of history. At the five-minute poll it deliberately outlasts the interval instead: a quarter of an hour of standing still is three missed polls, where the two hours this used to be would have been twenty-four.

**The loop light's staleness is computed on read, never swept** (§7.2), and so is a share's state (§3.15). Nothing about "has this gone quiet" is a row a job could fail to update: a nightly sweep that died would leave a live address behind or a green light over a dead loop, and both are worse failures than the job itself.

Solid Queue runs inside Puma (`plugin :solid_queue` / `SOLID_QUEUE_IN_PUMA=true`) — one process on the VPS, no separate worker.

**10.5 Development seeds.** A day-archetype generator (steady/high/lows/rocky/tight/verylow kinds, seeded RNG, meals→boluses, temp-basal segments) lives in `lib/diaberry/synthetic_day.rb`, driven by `lib/tasks/dev_seed.rake` (`bin/rails dev:seed_synthetic DAYS=120`). It writes real `glucose_readings`/`treatments`/`basal_profiles`/`on_board_samples` rows and recomputes `day_stats`, so every screen is developable and system-testable without Nightscout. Never available in production.

`lib/diaberry/synthetic_therapy.rb` fills the Therapy tab beside it (§8.11), because a hand-kept sheet has no wire to arrive from. The default seed writes a **started** sheet holding the values and the timeline the design pages demo, with dates relative to today — the origin entry sits 400 days back, so the timeline always spans over a year and always crosses a year boundary whatever today's date is (§8.11.4). `THERAPY=fresh` seeds the first-run state instead: an unstarted sheet, no presets, no timeline, and the app's class-one rows still blank (§8.11.6). `AID=loop` / `AID=androidaps` seeds the user and the sheet for that app rather than Trio. The sheet is rebuilt from nothing on each run; `dev:reset` clears it with the account, and `dev:clear_data` deliberately leaves it alone — it is the one thing in the database nothing can refetch.

**`dev:reset` has to empty *everything*, and the list is `Account::ERASED_IN_ORDER`** — the same one `Account.erase!` reads in production (§6.5, §8.8 item 9), with `Diaberry::DevReset::MODELS` as another name for it. There was a second list once, and it drifted: the production erase missed seven tables (the Therapy sheet, its presets, settings and change log, every experiment, every ignored pattern, every home and trip) while the screen said *"Everything is gone."* It is out of the rake file so a test can hold it against every model there is, and that one test now guards both doors. Only the list is shared: `dev:reset` does not purge files, vacuum or delete the copies on the volume, which is what leaving does. The order is load-bearing (foreign keys are enforced, so children go before parents and the user goes last), which is why it is a list rather than "every descendant". A table it forgets is a table the wizard trips over rather than a cosmetic leftover: a **claimed `UploadCredential` outlives the account it belonged to**, and `mint!` then refuses on the connect step — *"Diaberry holds one upload password"* — so a reset meant to make onboarding reachable left a database onboarding could not run in (the maintainer hit this on a real reset). The coverage test found two more the day it was written, `Share` and `DeviceStatusDocument`.

`SyntheticDay.new(date, day_number:)` drifts the **overnight** basal and SMBs by `OVERNIGHT_TREND_PER_DAY` per day of the run, so a 90-day seed climbs about 15% for unchanged nights and §9 rule 17 has something to see. The keyword is optional and only the seed task passes it: a bare `SyntheticDay.new(date)` generates byte-for-byte what it always did. Its `SyntheticDay#on_board` emits what a loop would have uploaded — decaying bumps after each dose, a **negative** stretch where the loop zero-temps, and one twenty-minute silence on a "rocky" day so the lane's gap rendering is exercised rather than assumed. The temp basals beside it agree with that stretch: a segment overlapping the two hours in front of a seeded dip carries a rate of **zero**, because a loop in front of a low stops delivering, and a rule that asks whether the basal had already been cut (§9 rule 13) has to be able to fire on seeded data. **This is a fixture generator in `lib/`, not app code.** Nothing under `app/` computes insulin or carbs on board; the shape of a seeded curve is a stand-in for a loop, and reading it as the formula returning would be a mistake.

---

## 11. Performance guardrails ("months or years of data must not crash it")

1. **Bounded windows everywhere.** Max window = 92 days. No screen ever iterates all readings.
2. **`day_stats` is the read model** for calendar, rail, deltas, weekly bars, tags-explain day shares. Raw-reading queries happen only for: one day (daily view), one window ≤ 92 days (patterns percentiles, AGP, report charts) — both index-served by the `day` column. One more raw read joins that list: **one day of `on_board_samples`** for the daily view's fourth chart, plus the last fifteen minutes of the day before, which is ~1100 rows served by the `(day, sampled_at)` index (§3.6b). The one multi-day read of that table is a rules lever (§9): when a pattern's logged lever cannot fire it asks what the loop said was on board, `(sampled_at, iob)` for **the days the rule is already showing** — at most a handful of days, never the whole period — served by the same `(day, sampled_at)` index. It is one query for a pattern that needs it and none for one that does not. And two header lookups (§7.2): the loop light asks `MAX(measured_at)` on `glucose_readings`, and the status line fetches the newest reading (`ORDER BY measured_at DESC LIMIT 1`), the second only on a green light. Both are served by the `measured_at` index and stop after one row, so they cost the same at five years as at five days — the PERF budgets in §12 are what hold that. That is the whole exception, and the tests that guard this rule exclude those two queries by name and nothing else. Experiments (§8.4.3) reach further back than any window — 180 days for a 90-day run — and read `day_stats.hourly` for it (§3.7), never raw readings.
2b. **Experiments read `day_stats.hourly` and nothing else** (§3.7, §8.4.3). A 90-day run compares 90 days against the 90 before it — 180 days, twice what any screen may read — and the day vector answers time in range over the watched hours exactly, in one `day_stats` query per run. A test asserts `decide!` issues no query against `glucose_readings` at all.
3. **Exports stream.** The `.berry` uses an `Enumerator` body over a `Zlib::GzipWriter` (§8.12) and the CSV zip goes through `zip_kit`, one deflated entry at a time, both with `find_each(batch_size: 5000)`; memory stays flat exporting 5 years. Both are sent `Cache-Control: no-store, no-transform`, the second word because `Rack::Deflater` would otherwise gzip them again, and both ride in the header's `extras`, since Rails prints a hand-set `no-store` as `private` when the response also carries a cache-control hash (`never_store_health_data` puts one on every response).
4. **SQLite settings** (Rails 8 defaults + explicit): WAL, `synchronous = NORMAL`, `mmap_size` sized, busy timeout 5 s. Backfill upserts in batches of 500.
5. **Report "Daily charts" capped at 31 days**; the profiles grid caps at 92 mini-SVGs (small, server-rendered — fine).
6. **HTTP caching:** ETags on diary/patterns HTML with `Cache-Control: private, no-cache, must-revalidate` — the browser revalidates every visit (a stored max-age could paint a signed-out person's health data from cache) and an unchanged page comes back as a 304 instead of a re-render (a poll changes at most one day's rows, and most polls change none). **The diary and the daily view revalidate on a 60 s timer while they are open** (§8.2, §8.3), which is precisely what the 304 path was built to absorb: a tick that lands on nothing new is two indexed one-row queries and no render at all. One caveat, and it belongs to the header rather than to the timer — the loop light's etag carries its age in whole minutes (§7.2), so a quiet minute turns the key over anyway and that tick re-renders. Nothing in the refresh adds a clock of its own and nothing may: a `Time.current` in either key would defeat every 304 there is, including the ones that answer an ordinary revisit. Anything the page renders that is **not** a row those etags already watch has to be in the key too, or a 304 answers with the version before it changed: today that is the effective carbs preference (§4.8), the install banner's cookie-and-passkey state (§7.5), and — on the daily view — the on-board samples the day holds (`count` + newest `sampled_at`), since no `day_stats` row moves when a sync lands them. Deliberately not `maximum(:updated_at)` on that last one: the paging overlap (§5.8) re-upserts the boundary documents on every sync and would bump it every time. **Every timestamp in a key goes in at full precision** (`cache_stamp`, i.e. `to_fs(:usec)`): Rails builds the key from `to_s`, which rounds a time to the whole second, so two changes inside one second produce the same key. That is not a theoretical window — opening an experiment's row and saving an edit half a second later lands on a URL the browser fetched one click earlier, and the 304 would answer with the version from before the edit.
6b. **A frame is answered with the frame.** A Turbo frame link fetches the URL it points at, and Rails will render the whole page for it and let the browser keep one section — which is the right default, and the wrong one where a frame's own controls are the only thing that changes it. There the action renders that partial alone: Patterns' hour-by-hour pills and chips (§8.4.6) are 400 ms, 31 queries and 86 KB as a whole page and 20 ms, 5 queries and 35 KB as a frame. `turbo_frame_request_id` names which frame asked, so the branch is per-frame and a different frame on the same page still gets the page. The frame path recomputes the view state its own links carry forward — window, hidden tags, mode, weekdays — because a link that drops one is a second tap that loses the first.
7. **Perf test in CI** (§12): seed 5 years synthetic (~525k readings), assert diary + patterns + report render under a budget (< 500 ms each in the test env) and under 50 SQL queries. **Patterns is measured at every window it offers**, and the three-month one has a budget of its own (900 ms) because the period's readings alone are ~200 ms at ninety days. The fortnight and the month — which is what the period defaults to — are held to the general 500 ms and are a fraction of it. The on-board samples the loop levers read are plucked as **epoch integers**, not timestamps: casting twenty-six thousand strings into `TimeWithZone` was seventy per cent of that read, and nothing about a fifteen-minute tolerance needs a zone or a sub-second. **The hour-by-hour slots are read the same way**, and for the same reason: ninety days is 26,000 rows, where SQLite's own work is 8 ms and casting them into `Time` is 110 — paid for a number only an hour and a minute are wanted from. The local minute is arithmetic on the epoch, and the zone offset is carried forward from one row to the next and asked for again only when the clocks change, so the spring-forward day is exact rather than nearly right. The seed logs three meals a day and carries on-board samples across the window **on purpose**: without either, a third of the rules return on their first line and the budget measures a page that is not the one that ships. That hole hid two rules that took thirty seconds each.

---

## 12. Testing

Rails defaults: Minitest, fixtures, parallel tests.

- **Unit:** `Glucose::Units` conversions/formatting (both units, edge values); `Glucose::Buckets` boundaries (54/low/high/250 exactly); `Glucose::Stats` (avg/sd/cv/gmi vs hand-computed values); quantile interpolation; `Window` labeling (all the "Last 2 weeks"/"4 – 17 Aug"/year-suffix cases); every insight rule (fixture readings that fire it, and near-misses that must not); treatment field mapping table (§5.6, one test per row); basal series assembly (profile + overlapping temps); the `devicestatus` mapping table (§5.8, one test per row, plus the array-form `openaps.iob`, the unverified `loop.*` shape, a pump-only document skipped rather than stored as zero, and a negative net IOB surviving the round trip); the on-board lane's resampling — nearest sample within 15 minutes, null beyond it, negatives below a moved zero line, geometry unchanged on a day with no negatives, paths split at gaps, the COB tint closing on the shared zero line, the day-before tail feeding minute 0, and `any?` false drawing nothing; the three states of `counts_carbs?` — derived, pinned on after the carbs stop, pinned off after they appear (§4.8); the install banner's 7 → 14 → never cadence and a garbled cookie (§7.5).
- **Nightscout client:** WebMock — auth scheme detection + 401 fallback, paging, empty source, timeouts, malformed JSON; the `devicestatus` window leaving as a `Z`-suffixed ISO on both bounds, and the paging overlap storing every `_id` exactly once when three identical timestamps straddle a page boundary (§5.8).
- **Jobs:** backfill window-walking + early stop; one `devicestatus` request per window, whose emptiness does not affect that early stop; sync idempotency (run twice, row counts identical, samples included); a 404 or a timeout on `devicestatus` still ending `status: "ok"` with the readings imported; day_stats recompute correctness; range-change staleness.
- **Controllers/integration:** auth gate (no user → onboarding; no session → login; onboarding 404s once user exists); WebAuthn ceremonies using `WebAuthn::FakeClient`; day_tags batch create/destroy; export streaming headers, and the `.berry` read back with `Zlib` alone (§8.12.6); account erase leaves zero rows; a day with no samples drawing three charts and no IOB slot in the bar (§8.3.4); the ETags that would otherwise answer 304 with a stale rail, a dismissed banner still on it, or the version from before the loop's first samples landed (§11.6).
- **System (Capybara + headless Chrome):** onboarding happy path (fake client for the passkey); diary calendar navigation + period dialog; tagging a day + paint mode; daily scrub renders; patterns hide-days flow; the appointment round trip, questions to kept to reopened; report build → open → sections match toggles; profile range change updates diary colors; the carbs toggle taking the tile and the COB series with it, the on-board readout tracking the pointer, and a hover over a stretch of insulin debt reading out below zero; the install banner in its corner, its platform tabs switching with no JavaScript, both surfaces going when a phone signs in and staying when a second passkey does.
- **Perf test** per §11.7 (tagged `slow`, runs in CI nightly if too heavy for every push). Under `PERF=1` it also budgets the **verdict job**: ten runs of mixed lengths decided in under a second, and its queries counted per **run** rather than per **day** of one — a per-day read is what would hide there.
- **The planted-effect suite** (`test/performance/planted_effects_test.rb`, `PERF=1`). A verdict has to find a change that is really there and refuse to invent one that is not, and neither can be asserted on hand-built fixtures. `Diaberry::SyntheticDay::Scenario` plants a share of nights that run high and lowers it on a chosen day; three named scenarios — `night_fix` (≈ +15 points), `night_nudge` (≈ +7) and `night_null` (nothing) — run 50 fixed seeds × 180 days each through `DayStat.hourly_from` and `Insights::Verdict.compute`, with no database. It prints the table and asserts: `night_null` reads *it worked* at most 5 times in 50 at every run length (the false-positive rate); `night_fix` reads it at least 40 times at 90 days and 25 at 30; `night_nudge` over a week is **not** a verdict at least 30 times, and what it leans towards is the direction the change went. Seeds are fixed, so a failure names a number that moved. `bin/rails dev:seed_synthetic SCENARIO=night_fix DAYS=180` seeds the same plant with one real 30-day run over it, so `ExperimentVerdictJob` produces a verdict from data rather than from a fixture.
- **The time zone timeline** (§4.4). `test/models/zones/timeline_test.rb` runs the design's scenarios — flights both ways, 29-, 41- and 48-hour days, a date skipped at the date line, a move, both Oslo clock changes, a midnight one in Santiago — against values worked out by hand, and a property sweep: every instant lies inside the bounds of the date it is filed under, and the dates tile time. `test/models/zones/characterization_test.rb` pinned, before the timeline existed, the digest of everything a person who never travels sees — filing, `day_stats`, day lengths, the day charts, the percentile slots, the rules that fire, the Patterns text, the report's numbers — for Oslo and New York across both of their clock changes, and the timeline reproduces them byte for byte. Its chart digests come in two halves, because the clock-change days draw at their real 23 and 25 hours once the day view learns elapsed time (§8.3).
- `bin/rails dev:seed_synthetic TRIP=Tokyo:2026-08-12..2026-08-26` lays those days out on Tokyo's clock. It changes only where each generated day starts and ends; a test holds that a whole day away is the same values in the same order as the day at home.
- **The generator itself is pinned** (`test/models/synthetic_day_test.rb`): three dates by checksum, because `SyntheticDay` draws from one RNG stream in a fixed order and a draw added, removed or moved changes every reading after it. A scenario draws from its own stream and a test asserts the day underneath one is unchanged.

CI (GitHub Actions, the Rails 8 generated workflow extended): rubocop-rails-omakase, brakeman, bundler-audit, importmap audit, test, system test — on pull requests and on pushes to `main` and `edge`; `dev` is the scratch branch below them and runs nothing. Two more workflows hang off it: `docker.yml` builds the official image after every CI-green push to edge, and `promote.yml` is the manually-dispatched release (§13.4).

---

## 13. Deployment & operations

### 13.1 Primary path — the install script

`script/install`, one command and two questions: it checks the machine, asks how the install will be reached, starts one container from the official image (§13.4) with the data volume at `/rails/storage`, prints the setup link, and installs the daily updater and nightly backup timers. Three modes:

- **Public domain** — ports 80+443, `TLS_DOMAIN` set, and Thruster gets the Let's Encrypt certificate itself: one container, no proxy in front.
- **Tailscale** — the container binds to loopback only and `tailscale serve` terminates TLS with a real certificate for the machine's MagicDNS name (needs MagicDNS + HTTPS certificates enabled for the tailnet; the serve syntax drifted around v1.60 and the script says so when it fails). Nothing listens publicly, there is no CT-log entry, and the setup gate is switched off (`DIABERRY_GATED_SETUP=false`, §6.1). A server with no public address cannot use the Let's Encrypt path — the challenge needs port 443 reachable from the internet — and going without TLS is no alternative, because the passkey API is refused outside a secure context.
- **Localhost** — plain http on a loopback port, for trying it out; passkeys work because browsers treat localhost as a secure context, and the explicit `http://` origin turns `force_ssl`/`assume_ssl` off (§6.2).

Everything the install is lives in three places: the container (disposable), the env file (`/etc/diaberry/env`, mode 0600 — the secret), and the Docker volume `diaberry_storage` (the data). Recreation from those is deterministic, which is what makes the updater's stop-and-recreate safe. Kamal was removed once the official image and installer existed: no persona needed it, and its deploy files' hard-won lessons (loopback binding, serve syntax drift, MagicDNS certificates) live on in the script and README. The `kamal` gem stays in the Gemfile untouched because it is a Rails default and `app:update` must stay trivial; nothing references it.

**Timeouts for large bodies.** Thruster gives a client 30 s to send a request and 30 s to be answered, which cuts off a backup sent over a slow line (§8.12.5). The image sets `HTTP_READ_TIMEOUT` and `HTTP_WRITE_TIMEOUT` to 600 in its `ENV`, so the install script, which starts the image, inherits them and an update brings them to an existing install; a non-Docker install sets them in the unit file or on the command line, and nginx needs its own `client_max_body_size` and timeouts (README, *Without Docker*). `bin/thrust` is left as Rails ships it, so `bin/rails app:update` stays trivial.

### 13.2 Documented alternative — bare systemd

For users who won't run Docker: README section with a systemd unit (`bin/thrust bin/rails server`), Ruby via mise/rbenv, and a caddy/nginx snippet. Keep it a doc, not code.

### 13.3 Backups

`bin/backup` script (called by cron/systemd-timer nightly):

```sh
sqlite3 storage/production.sqlite3 ".backup /tmp/diaberry.bak"
tar c /tmp/diaberry.bak storage/files | age -r $BACKUP_PUBKEY > backups/diaberry-$(date +%F).tar.age
# then rclone/scp off-box; keep 30 days
```

`age` is installed in the runtime image, and the host-side `diaberry-backup` wrapper (installed with a nightly timer by `script/install`) passes `BACKUP_PUBKEY` into `docker exec` — it is a public key, so there is nothing there to hide. The wrapper generates the age keypair on its first interactive run, prints the private key exactly once, and refuses to do that anywhere but a real terminal: a recovery key in a timer's journal would be stored on the very server it protects.

**`bin/backup` refuses to write a plaintext archive.** With no `BACKUP_PUBKEY` it exits non-zero and prints the two commands that fix it; `BACKUP_ALLOW_PLAINTEXT=1` is the deliberate, loud escape hatch. A backup script whose failure mode is a silent readable copy of every reading is the one failure mode it must not have. If `age` fails mid-pipe the partial `.age` file is removed, because a truncated archive that looks like a backup is worse than no backup.

The image also carries **`/hooks/pre-backup` and `/hooks/post-restore`** for hosts that back up the data volume by copying it. (ONCE calls them by contract — verified against its source: it mounts the app volume at both `/storage` and `/rails/storage` and executes the hooks inside the container, so no path shims are needed.) `pre-backup` writes consistent `sqlite3 .backup` snapshots of every database into `storage/snapshots/`, so a volume copy always contains a database guaranteed to open even if the live file was mid-write; `post-restore` runs `db:prepare`. The Dockerfile also declares a `HEALTHCHECK` against `/up`, so a plain `docker run` reports healthy/unhealthy with no orchestrator involved.

**An erase takes these copies with it** (§6.5). `Account.erase!` deletes every `*.sqlite3` in `storage/snapshots/` and the `diaberry-*.tar.age` archives (and the `.tar` of a plaintext one) in `BACKUP_DIR`, or `storage/backups/` when it is not set: regular files only, found by name, never below the directory and never through a symlink, and a directory that is itself a symlink is left alone and reported. A delete that leaves a full copy of every reading behind is not one. Copies taken off the server, by `docker cp`, `rclone` or the host's own volume snapshots, are not visible from the container and are the person's own to delete. The test environment points both directories at `tmp/copies/` (`config/environments/test.rb`), because its databases live in the same `storage/` as a developer's own backups.

README covers: restoring, storing the boot secret (`SECRET_KEY_BASE`; `master.key` on legacy installs) + the age private key somewhere that isn't the server.

### 13.4 Updating (the future-proofing contract)

- `VERSION` file displayed in Profile → About, behind the edition — Stable, Edge or Dev — that the updater's status file names through its `channel` field, and above the date the image's entrypoint stamps into `storage/updater/installed.json` the first time a version boots on a volume (§8.8 item 7).
- **Official image + channels.** Three branches, one rule: each moves forward only to a commit from the one below it, by fast-forward — `dev` (scratch, no CI) → `edge` (CI, the image) → `main` (shipped). Every CI-green push to `edge` builds `ghcr.io/diaberry/diaberry:edge`, so the image mirrors the branch (linux/amd64 + linux/arm64, pushed with `GITHUB_TOKEN`, the source commit stamped into the `org.opencontainers.image.revision` label). Releasing is the manually-dispatched Promote workflow: it refuses unless `:edge` was built from edge HEAD (which also proves CI was green for it), tags `v<VERSION>`, **fast-forwards** main to that commit — never a merge commit, never a cherry-pick, so main is always an ancestor of edge — retags the same digest as `:<version>` (immutable) and `:stable`, and publishes the GitHub Release for the tag with generated notes. `docker.yml` is a `workflow_run` workflow, and GitHub evaluates those from the default branch — a change to its branch filter takes effect only once Promote has landed it on main. Never a rebuild: stable is byte-for-byte the image that ran on edge. `VERSION` is bumped as the last commit on edge before promoting, and Promote refuses to ship one version from two different commits.
- **`:stable` means safe to apply unattended**: migrations forward-only, idempotent, never needing a manual step — a release that needs a human is not a release this project ships.
- README "Updating" section: the daily `diaberry-update` timer (script/update — pull the channel tag, consistent pre-update snapshot *first*, recreate, health-check, roll back on failure, write the status file, channel included); migrations run automatically via the Docker entrypoint, and the auto-update contract is that they stay forward-only, idempotent and free of manual steps. **The helpers keep themselves current too:** every run copies `/rails/script/*` out of the container over the installed `diaberry-*` files when they differ, because the installer writes them once and nothing else ever did — an install older than a field kept a helper that never wrote it, and 2.0.1's `channel` is the case that proved it (About read "Stable version" on an edge machine). Only files already present are replaced, never added; the swap is a rename, because bash reads a script as it runs it; the previous copy is kept as `.bak`; and a bin directory that cannot be written is said out loud and never fails the update.
- Dependabot security updates on bundler + GitHub Actions (version updates off — see §6.5); CI must be green before deploying.
- Stay on Rails defaults so `bin/rails app:update` stays trivial at each upgrade; no monkey-patches, no private-API use — this is a standing rule for all future code.

---

## 14. Explicitly out of scope

- **Multi-user anything** — one account, by design and by guard. Sharing (§8.9) adds no accounts: a share is a credential, not a person who can sign in.
- **In-app update button** ("Version 2.5.0 is ready") — replaced by deploy-based updates.
- **Synthetic data in production** — the generator lives only in the dev seed task.
- **Wave two of the rules** (§9) — designed and not built. The twenty-one that ship are the ones whose evidence a diary already holds.
- **Writing anything back to Nightscout** — Diaberry is strictly read-only toward Nightscout, and always will be. Law 4: the server never initiates. It answers what is asked of it and reaches out to nothing.
- **Alarms/notifications** — **alarms belong to the follower's app.** Diaberry serves the data and raises none, which is what `status.json` says with every alarm flag false (§4.6), and what the invite page promises the person receiving it.
- **The sharing-failure status line** — *"Something is wrong on Diaberry's side…"* with a *Contact support* button. Deferred 2026-08-29: the server cannot see its own unreachability honestly, and there is no support destination to send anyone to (§7.2).
- **Dark mode** — the design is a deliberate single (light, paper-warm) theme.
- **True E2EE** — see §6.4; the README states the actual guarantees.
- **AndroidAPS's running modes in the adjustments lane** (§8.3.5) — pump disconnected, suspended, open loop, LGS. They arrive as `OpenAPS Offline` treatments and stay `other`: they are a fact about the pump, not an instruction to the loop.
- **Joining a lane pill to a Therapy preset**, or to the preset list inside an uploaded profile document (§8.3.5). Trio's overrides show the name and the duration the wire carries and nothing more.
- **Before/after payoff lines under a Therapy timeline entry** ("time in range went from 61% to 68% in the fortnight after") — sketched and dropped for now.
- **The adjustments lane on the printed report's day pages** (§8.7) — the report has no hover, so a pill there would be a shape with no explanation.

**No longer out of scope**, as of 2.0: Diaberry **accepts uploads** (Default mode, §5.10) and **serves followers** (Default mode, §5.11). Both are read-only in the direction that matters — the write door takes what an AID sends and the read door hands it on, and neither ever reaches out to anything.

---

*End of specification.*
