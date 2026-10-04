# What Diaberry can actually get out of Nightscout

Field-level reference for anyone — human or agent — implementing against a
Nightscout API. Written from a live probe of one real instance on
**2026-08-25**; every number here was measured, not read off documentation.

`SPEC.md` §5 is the contract Diaberry implements. **This document is evidence**,
including evidence that parts of §5 do not hold against every server calling
itself Nightscout. Where the two disagree, this file is the observation and
SPEC is the intent.

## Read this first

| If you are… | Go to |
|---|---|
| adding IOB/COB from the loop | [§4 devicestatus](#4-devicestatus--the-loops-own-state), [§7 what this means for Diaberry](#7-what-this-means-for-diaberry) |
| touching backfill or incremental sync | [§2 query semantics](#2-query-semantics--the-dangerous-part) — read before changing `Client#entries` |
| adding a new collection | [§2](#2-query-semantics--the-dangerous-part), then the relevant §3–§6 |
| wondering if Trio's SMBs are handled | [§5](#5-treatments--insulin-carbs-everything-else) — yes, verified |
| debugging "why is there no history" | [§2](#2-query-semantics--the-dangerous-part), [§8 retention](#8-volume-and-retention) |
| working on Diaberry's **own** two doors | **`BEACON-DATA.md`** — the mirror of this file. This one records what a real Nightscout gave us; that one records what real phones send *us*, and what they do with what we answer. |

**The three findings that matter most:**

1. **Not every "Nightscout" is `cgm-remote-monitor`.** The probed instance runs
   **Nocturne.API** (a .NET reimplementation, `apiCompatibility: "Nightscout v15.0"`).
   Same URLs, materially different behaviour.
2. **Date filters on `entries` and `treatments` are silently ignored** by that
   server. It returns the newest `count` documents and a `200`. Walking a window
   backwards is impossible there. **Diaberry already handles this** —
   `Nightscout::Capabilities` probes for it and `Importer` switches to one page
   of the newest documents, sized to the window it was asked for and sliced in
   Ruby. See §2 and §7.
3. **`devicestatus` carries the loop's real IOB/COB**, split into basal and
   bolus components, and **net IOB is negative 27% of the time** — something
   Diaberry's local reconstruction (SPEC §4.8) cannot represent at all.

---

## 1. Identifying the server

```
GET /api/v1/status.json          # no auth needed on a default-readable instance
GET /api/v3/version
```

| Field | cgm-remote-monitor | Probed instance |
|---|---|---|
| `/api/v3/version` → `name` | absent | `"Nocturne.API"` |
| `version` | e.g. `"15.0.2"` | `"0.0.0.0"` |
| `apiCompatibility` | absent | `"Nightscout v15.0"` |
| `settings.authDefaultRoles` | `"readable"` (default) | `"readable"` |

**Detect before trusting query semantics.** `/api/v3/version` returning a `name`
of `Nocturne.API` is the cheapest signal. `version: "0.0.0.0"` is a second hint.

Probed instance `settings.enable` included: `careportal basal iob cob bwp cage
sage iage bage pump openaps loop treatmentnotify bgnow delta direction timeago
devicestatus upbat errorcodes profile bolus dbsize runtimestate`.

### Auth

Reads were open (`authDefaultRoles: readable`) — no token required for any
collection. Where a token *is* required, Nocturne uses `?token=<subject token>`.

✅ **Fixed 2026-08-25.** `Nightscout::Client::TOKEN_SHAPE` expected only the
cgm-remote-monitor `subject-1a2b3c4d5e6f7a8b` shape, so a `noc_<random>` token —
no hyphen, no hex tail — was guessed as an API secret and sent SHA1'd in an
`api-secret` header. On a *locked* instance the 401 fallback in `try_status`
recovers; on a **readable** one the wrong guess sticks silently and only
surfaces later, when the owner locks the instance down and every sync starts
failing. The pattern now admits both shapes.

---

## 2. Query semantics — the dangerous part

Every request below returned **HTTP 200**. Failure here is silent and looks like
success.

### Measured on the probed (Nocturne) instance

| Collection | Filter sent | Honoured? |
|---|---|---|
| `devicestatus` | `find[created_at][$gte]=<ISO **Z**>` | ✅ yes |
| `devicestatus` | `find[created_at][$gte]` + `find[created_at][$lt]` | ✅ yes |
| `devicestatus` | `find[created_at][$lte]=<ISO Z>` | ✅ yes |
| `devicestatus` | `find[created_at][$gte]=<ISO **+00:00**>` | ❌ **ignored** |
| `devicestatus` | `find[mills][$gte]` / `find[date][$gte]` (epoch ms) | ❌ **ignored** |
| `entries` | `find[date][$gte]` / `$lt` (epoch ms) — **what Diaberry sends** | ❌ **ignored** |
| `entries` | `find[dateString][$lte]` (ISO Z) | ❌ **ignored** |
| `treatments` | `find[created_at][$gte]` / `$lt` (ISO Z) — **what Diaberry sends** | ❌ **ignored** |

Proof that it is ignored rather than merely truncated: a window of
**now−365d … now−335d**, for which the instance holds no data at all, returned
1000 documents dated *today*.

```
entries    now-30d .. now       -> 1000 docs, 2026-08-21 .. 2026-08-25
entries    now-60d .. now-30d   -> 1000 docs, 2026-08-21 .. 2026-08-25   (identical)
entries    now-365d .. now-335d -> 1000 docs, 2026-08-21 .. 2026-08-25   (identical)
```

⚠️ **ISO format is load-bearing.** `2026-08-25T08:28:39Z` was honoured;
`2026-08-25T08:28:39+00:00` was ignored. Ruby's `Time#utc.iso8601` produces the
`Z` form — correct by luck, and worth a comment so nobody "tidies" it.

### API v3

`/api/v3/{entries,treatments,devicestatus}` all answer `200` and return
documents carrying `identifier`, `srvCreated`, `srvModified` — the fields
designed for delta sync. **But every filter, sort, skip and `lastModified`
parameter tried was ignored**; each returned exactly `limit` newest documents.
v3 offers no working incremental primitive on this server.

### The workaround that does work

`count` is honoured, including very large values, and the server will return the
whole collection:

```
GET /api/v1/entries.json?find[type]=sgv&count=100000   -> 7390 docs (everything)
```

So: **fetch wide, filter in Ruby.** Viable only because these collections are
small (§8). `Client::MAX_BODY_BYTES` (20 MB) already exists as the guard for
exactly this and must stay.

---

## 3. `entries` — glucose

`GET /api/v1/entries.json?find[type]=sgv&count=N`

```json
{
  "_id": "0123456789abcdef01234567",
  "date": 1787668029116,
  "mills": 1787668029116,
  "dateString": "2026-08-25T14:27:09.116Z",
  "sysTime": "2026-08-25T14:27:09.116Z",
  "mgdl": 120, "sgv": 120, "mmol": 6.65993273467938,
  "direction": "Flat", "trend": 4,
  "type": "sgv", "utcOffset": 0, "isValid": true
}
```

| Field | Notes |
|---|---|
| `sgv` / `mgdl` | mg/dL integer. Both present; identical. Diaberry stores this. |
| `mmol` | Precomputed. **Ignore it** — SPEC §4.1 makes mg/dL canonical and converts at the edge. |
| `date` / `mills` | epoch ms, identical |
| `dateString` / `sysTime` | ISO 8601 **Z** |
| `direction` | `Flat` `FortyFiveUp` `FortyFiveDown` `SingleUp` (seen); also `DoubleUp`, `SingleDown`, `DoubleDown`, `NOT COMPUTABLE` |
| `trend` | integer form of `direction` |
| `isValid` | Nocturne addition, absent on cgm-remote-monitor. `Mapper.reading` now skips a document only on an explicit `false`, so a missing field still imports. |
| `device` | **absent** on this instance (present upstream) |

Cadence **5 min**, 383/400 gaps exactly 5 min, 16 gaps of 10 min (single missed
reads). ≈**278/day**. Range seen 78–259 mg/dL.

---

## 4. `devicestatus` — the loop's own state

`GET /api/v1/devicestatus.json?count=N[&find[created_at][$gte]=<ISO Z>]`

The richest collection, and — since this probe — the source of the on-board
chart's numbers (SPEC §5.8). Uploader:
`"Trio"` (OpenAPS-derived). **Filtering works here** (§2).

### Where IOB and COB live

| Path | Coverage | Range observed | Meaning |
|---|---|---|---|
| `openaps.iob.iob` | 3000/3000 | **−1.181 … 7.535** | **net IOB — use this** |
| `openaps.iob.basaliob` | 3000/3000 | −1.210 … 1.024 | temp-basal deviation from schedule |
| `openaps.iob.bolusiob` | 3000/3000 | 0.000 … 6.786 | boluses + SMBs |
| `openaps.suggested.IOB` | 3000/3000 | −1.18 … 7.54 | IOB at the moment of the *proposal* |
| `openaps.suggested.COB` | 3000/3000 | 0 … 10 g | **COB — use this** |
| `openaps.enacted.IOB` | 3000/3000 | −1.18 … 7.24 | IOB at the moment of the *action* |
| `openaps.enacted.COB` | 3000/3000 | 0 … 7 g | |
| `openaps.cob` | present | int | top-level duplicate |
| `loop.iob.iob`, `loop.cob.cob` | ❌ absent | | the **Loop** (iOS) shape — check for it too |
| `pump.iob.bolusiob` | ❌ absent | | the pump-reported shape |

⚠️ **`suggested` ≠ `enacted`.** They disagree on IOB in **43%** of documents.
`suggested` is what the algorithm proposed; `enacted` is what it did. For a
retrospective chart, `openaps.iob.iob` is the honest series — it is the state,
not a decision.

### Why this beat the local reconstruction

```
|basaliob|  mean 0.36 U, max 1.21    -> 17% of IOB magnitude
|bolusiob|  mean 1.74 U, max 6.79
net IOB negative in 829/3000 samples  (27% of the time)
```

These three lines are why Diaberry now syncs this collection (§7). The
reconstruction they were measured against summed boluses and SMBs only, over a
fixed 240-minute curve, and **could not produce a negative value at all** — so
for roughly a quarter of the day it was structurally wrong, not approximately
right: a zero-temp stretch read as smooth decay where the loop showed insulin
debt. It has since been deleted.

### Everything else in the document

```
_id, identifier, created_at, createdAt, date, mills, utcOffset, device
uploader.battery, uploader.isCharging, uploaderBattery, isCharging
pump.battery.percent, pump.reservoir, pump.clock,
pump.status.{status,bolusing,suspended}
openaps.version
openaps.{suggested,enacted}.
    timestamp, bg, eventualBG, insulinReq, deliverAt, duration, rate,
    sensitivityRatio,            # autosens ratio
    reason,                      # human-readable string, see below
    predBGs.{IOB,COB,UAM,ZT}[]   # 40–47 point BG forecasts, 5-min steps
```

`reason` is a dense free-text line worth mining rather than displaying:

> `Autosens ratio: 1.79, ISF: 2.6→1.4, COB: 7, Dev: 0.7, BGI: -0.3, CR: 20,
> Target: 4.6, minPredBG: 5.7, … TDD: 45.1 U, Dynamic ISF: On, Sigmoid
> function, AF: 0.85, Basal ratio: 1.03; …`

It carries **TDD, ISF, CR, target and autosens** — which is the only place a
profile-less instance (§6) exposes them at all. Parsing free text is fragile;
`sensitivityRatio` is a real field and should be preferred where it overlaps.

### Cadence

~**551 documents/day** — roughly 2 per 5-minute loop cycle, uploaded in bursts
a few seconds apart, so **timestamps are not unique**. 85 sub-second gaps per
600 documents; 2 timestamps carried genuinely distinct `_id`s with identical
values. **Deduplicate on `_id`/`identifier`, and never assume one row per
timestamp.** Largest observed gap 15 min.

---

## 5. `treatments` — insulin, carbs, everything else

`GET /api/v1/treatments.json?count=N`

Over 5.1 days, 1000 documents:

| `eventType` | Count | Notes |
|---|---|---|
| `Temp Basal` | 717 | `rate`, `absolute`, `relative`, `duration`, `temp: "absolute"`, `basalOrigin` |
| `Correction Bolus` | 259 | **all SMBs from the loop**, `enteredBy: "Trio"` |
| `Exercise` | 18 | `duration`, `notes` |
| `Note` | 4 | `notes`, `isAnnouncement` |
| `Carb Correction` | **1** | the only carb entry in 5 days |
| `Site Change` | 1 | |

```json
// bolus  — note eventType is "Correction Bolus" even for loop SMBs
{"eventType":"Correction Bolus","insulin":0.65,"carbs":null,
 "created_at":"2026-08-25T13:57:26.827Z","enteredBy":"Trio","duration":0}

// temp basal — a zero-temp
{"eventType":"Temp Basal","rate":0,"absolute":0,"relative":0,"duration":90,
 "temp":"absolute","basalOrigin":"Manual","enteredBy":"Trio","insulin":0}

// carbs
{"eventType":"Carb Correction","carbs":10,"duration":0,"enteredBy":"Trio"}
```

Fields seen across the set: `_id identifier srvCreated srvModified eventType
carbs insulin mills created_at duration absolute enteredBy utcOffset rate
relative temp basalOrigin device notes isAnnouncement`.

⚠️ **No `isSMB` flag, and no `automatic` field.** Every loop micro-bolus arrives
as a plain `Correction Bolus` with `enteredBy: "Trio"` — 259 in 5 days ≈ **51/day**,
indistinguishable from a person correcting by hand except by who entered it.
This is exactly what `Nightscout::Mapper#unflagged_micro_bolus?` exists for.

✅ **Verified against real data.** 1200 live documents were run through the
actual mapper:

```
mapped 1200 of 1200        (nothing dropped)
temp_basal  860  — automatic: 860/860        -> auto_pct computes, tile shows
smb         311  — 186.4 U                   -> reclassified from "Correction Bolus"
bolus         0  —   0.0 U                   -> correctly, none of it was manual
carbs         1  —    10 g
other        22  — Exercise x20, Site Change x2
note          6
```

`AUTOMATED_UPLOADERS = /openaps|loop|aaps|androidaps|trio/i` already matches, and
`MAX_AUTOMATED_BOLUS_UNITS` (3.0 U) is above every SMB seen. **No change needed.**

Note for §7: since all 186.4 U of bolus insulin is SMB and `Treatment::BOLUS_KINDS`
includes `smb`, the reconstruction that once drew the on-board chart was already
capturing the whole of `bolusiob`. Its gap against the loop was *only* the basal
component — and that gap alone was enough to make it wrong 27% of the time.

⚠️ **`basalOrigin: "Manual"`** appears on loop-set temp basals. Do not read it
as "the user did this".

### Carbs, for this user

**10 g in 5.1 days** — ~2 g/day. Trio is running closed-loop on UAM without carb
entry. `User#counts_carbs?` (SPEC §4.8) therefore derives **off**, and the tile
and COB series correctly stay hidden. Consistent with `openaps.suggested.COB`
being non-zero in only **6 of 3000** samples. Good validation of the derive-from-
data default; also means the carbs feature is invisible for this account by
design, not by fault.

---

## 6. `profile` — empty

```
GET /api/v1/profile.json          -> 200 []
GET /api/v1/profile/current.json  -> 200 []
GET /api/v3/profile               -> 200 {"result": []}
```

⚠️ **No profile is stored at all.** Consequences for Diaberry (SPEC §5.7):
`BasalProfile.active_on` returns nil → `Charts::BasalPath#scheduled_rate` returns
`0.0` → the basal series is *entirely* temp basals, and `basal_units` counts only
what temping delivered. Trio sets absolute temp basals continuously so the shape
survives, but there is no scheduled baseline to deviate from, and DIA / CR / ISF
are unavailable except by parsing `openaps.*.reason` (§4).

**Do not assume a profile exists.**

---

## 7. What this means for Diaberry

### Ignored date filters — already handled

⚠️ An earlier draft of this document claimed the backfill was broken here. **It
is not.** The mechanism was built before this probe and it does the right thing:

1. `Nightscout::Capabilities#detect` asks each collection for a window 35–42 days
   back. Any document returned outside that window means the filter was ignored,
   so `entry_dates_filtered?` / `treatment_dates_filtered?` go false. An empty
   answer counts as *filtered*, since it is no evidence either way. The result is
   cached on `nightscout_connections.capabilities` and cleared when the URL or
   secret changes.
2. `Nightscout::Importer` then takes the other path: `bulk_entries(from)` /
   `bulk_treatments(from)` fetch **one** page of the newest documents, and
   every window is `slice`d out of it in Ruby.

   How large that page is is decided by the window, not by the caller — the
   backfill and the incremental sync call the same two methods and neither
   passes a flag. The first fetch asks for a sync-sized page (1,500 entries,
   500 treatments: five days at the spacings in §8, far more than any
   scheduled run's window plus its six-hour overlap). If that page's oldest
   document is still newer than the window's start, it is fetched again at the
   bulk size (30k entries, 20k treatments) and every later window reuses that.
   There is no third size.

   **A page shorter than the `count` asked for is the end of the collection**,
   whatever the window wanted — this server honours `count` and hands over
   everything it has when that is fewer (§2, §8). It is not re-fetched larger,
   because the answer would be the same documents.

   So a routine sync against this server costs one request of a few hundred KB
   rather than the whole ~28-day collection, and a backfill still reaches
   everything in two requests per collection.
3. `Client::MAX_BODY_BYTES` (20 MB) caps the damage if a server ignores `count`
   as well.

Regression tests: `test/models/nightscout/awkward_instance_test.rb` (an instance
that ignores filters *and* caps `/entries/sgv.json` at ten documents) and
`nocturne_instance_test.rb` (the shapes in this document, end to end).

The probe is robust in both directions here: a Nocturne instance with *more*
than 42 days of data still answers with documents dated today, which is still
outside the window; and a genuine cgm-remote-monitor holding *less* than 35 days
answers with nothing, which is correctly read as "filtered".

**Do not remove the date filters from `Client`.** Against real
cgm-remote-monitor they are the documented, working interface, and dropping them
would turn every sync into a full-collection download.

### IOB and COB — what was built

The original question was whether to *hybridise*: the loop's uploaded figures
where they exist, a local reconstruction where they do not. The answer was no.

| | uploaded (`devicestatus`) | the local reconstruction |
|---|---|---|
| accuracy | the loop's own number | no basal component |
| negative IOB | yes, 27% of samples | impossible |
| availability | **~28 days only** | any day with treatments |
| non-loop users | nothing | works |
| volume | ~551 docs/day | free |

Read as a fallback, that last column looks like a reason to keep it. Read as a
*number on a chart*, it is not: two lines that mean different things, drawn the
same way, with only a flag to tell them apart. The reconstruction is wrong in a
direction it can never signal — it cannot go below zero, so a quarter of every
day silently reads as smooth decay. Falling back to it past the retention edge
would have made the chart's meaning depend on the date.

**What was built instead** (SPEC §5.8, §3.6b): sync `devicestatus`, store one
narrow row per document, draw the lane from those rows, and on a day with none
draw **no lane at all**. Retention is accepted rather than papered over —
Diaberry keeps every sample it has ever fetched, so from install day onward the
history is complete, and only the first backfill is limited by what the server
still holds.

The storage sketch this section used to carry is now the real table. Two things
it got wrong, worth recording: the timestamp is **not** a usable key (§4 — the
loop uploads in bursts and identical timestamps carry distinct `_id`s), and
5-minute downsampling at import was dropped, because it makes the overlapping
re-sync non-deterministic for no saving worth having. The one thing it got right
stands: do **not** store `predBGs`.

---

## 8. Volume and retention

Measured with `count=100000`, unfiltered:

| Collection | Documents | Oldest | Newest | Span | Rate |
|---|---|---|---|---|---|
| `entries` | 7,390 | 2026-07-29 | 2026-08-25 | 27 d | 278/day |
| `treatments` | 5,494 | 2026-07-08 | 2026-08-25 | 48 d | ~114/day |
| `devicestatus` | 14,894 | 2026-07-29 | 2026-08-25 | 27 d | 551/day |

`devicestatus` bisection: documents exist older than 25 days, none older than 30
→ **~28-day window**.

⚠️ The whole instance holds roughly a month. Diaberry is built for "5+ years of
data" (SPEC §11); against this server there is no deep history to import, and a
first backfill completes almost immediately. Do not read a fast, small backfill
as a bug.

---

## 9. cgm-remote-monitor, verified from source

Everything above §9 was measured against **Nocturne**. This section is the
original Node Nightscout, read from source at
`github.com/nightscout/cgm-remote-monitor@master` on 2026-08-25 — not from
memory, and not from a live instance (I have never probed one).

Files: `lib/server/query.js`, `lib/server/{entries,treatments,devicestatus}.js`,
`lib/constants.json`.

### How `find[...]` is actually parsed

`lib/server/query.js#create` builds a Mongo query from the `find` object, then
calls `enforceDateFilter`. Per collection:

| Collection | `dateField` | `useEpoch` | so the filter is… |
|---|---|---|---|
| `entries` | `date` (default) | **true** | `find[date][$gte]=<epoch ms>` — what Diaberry sends ✅ |
| `treatments` | `created_at` | false | `find[created_at][$gte]=<ISO>` — what Diaberry sends ✅ |
| `devicestatus` | `created_at` | false | `find[created_at][$gte]=<ISO>` ✅ |

**Diaberry's existing queries are correct for this server.** `walker` coerces
`date` and `sgv` with `parseInt` on entries; on treatments it coerces
`insulin`, `carbs`, `glucose` with `parseInt` and treats `notes`, `eventType`,
`enteredBy` as **regular expressions**.

⚠️ **ISO offsets are fine here.** `enforceDateFilter` runs non-numeric values
through `moment.parseZone(...).toISOString()`, so `+00:00` is accepted — it even
rewrites a space back to `+` for clients that failed to escape it. The
`Z`-only pickiness in §2 is **Nocturne's alone**. `Time#utc.iso8601` produces
`Z` and satisfies both.

### 🚨 The four-day default — a live landmine

```js
const TWO_DAYS = 172800000;
opts.deltaAgo = ( TWO_DAYS * 2 );          //  = 345600000 ms = 4 days

function enforceDateFilter (query, opts) {
  if (!dateValue && !query.dateString && true !== opts.noDateFilter) {
    var minDate = Date.now( ) - opts.deltaAgo;
    query[opts.dateField] = { $gte: … minDate … };
  }
}
```

**A request carrying no date constraint is silently limited to the last four
days**, whatever `count` says. This is the opposite of Nocturne, which returns
the whole collection.

That matters because Diaberry's unfiltered-server fallback —
`Importer#bulk_entries(from)` — calls `entries(from: nil, to: nil, count:)`,
which sends **no date filter at all**, whichever of the two page sizes it asks
for. Against cgm-remote-monitor that returns four days and reports success.

It is latent, not live: the bulk path only runs when
`Capabilities#entry_dates_filtered?` is false, and cgm-remote-monitor is always
detected as filtered (it honours the probe, and an empty answer is read as
"filtered" by design). But it means **the two code paths are not
interchangeable**, and anything that widens the bulk path — a heuristic, a
manual override, a future "just refetch everything" button — has to send a
`$gte` or set `noDateFilter`, or it will quietly import four days.

Default `count` where none is given: `entries` 10 (`ENTRIES_DEFAULT_COUNT`),
`treatments` 1000 with a `find`, 100 without, `devicestatus` 10. No maximum
`count` cap was found in the source.

---

## 9b. Both servers re-read from source, 2026-08-31

`nightscout/cgm-remote-monitor@master` and `nightscout/nocturne@master`, cloned
and read whole, checked against every request `Nightscout::Client` makes. **The
importer is compatible with both.** Four things had changed or were newly
visible; one of them was a latent bug here, now fixed.

### Nocturne honours the date filters it used to ignore

§2's central finding — `find[date]` and `find[created_at]` silently ignored on
entries and treatments — **no longer describes current Nocturne.**
`Core.Models/Queries/FindQuery.cs` parses the bracket form (and `find[$or][n]`
groups), recognises `date`, `mills`, `created_at`, `dateString` and `timestamp`,
and extracts `$gte/$gt/$lte/$lt/$eq` into a time range that
`EntryReadService.ResolveTimeRange` applies to the query. `find[type]=sgv`
routes as a type equality, which is exactly what we send.

`TryConvertToMills` uses `DateTimeOffset.TryParse(..., AssumeUniversal)`, so
**`+00:00` and fractional seconds parse as readily as `Z`**. §2's "ISO format is
load-bearing" is fixed upstream too.

⚠️ **This changes nothing in Diaberry and no code should be removed.** The
probed instance was a deployed build, and someone's Heroku-era or self-hosted
Nocturne is whatever version it was pinned at. `Nightscout::Capabilities` asks
the instance rather than the version, so a fixed server is detected as filtering
and a stale one still gets the one-large-page path. Both routes stay.

### Nocturne now caps `count`; the cap is above everything we ask for

`API/Helpers/LegacyReadLimits.cs`:

| v1 read | ceiling | what Diaberry asks for at most |
|---|---|---|
| entries, treatments | `MaxCount` = 100,000 | 30,000 / 20,000 (`Importer::BULK_*`) |
| devicestatus, activity | `MaxMergedCount` = 10,000 | 1,000 (`Client::PAGE_SIZE`) |
| profile | 1,000 | one unpaged request |

§2's `count=100000` measurement sits exactly at the entries ceiling. Clamping is
silent — a larger ask returns the ceiling with a `200` — so anything that raises
`BULK_ENTRIES` past 100,000, or asks devicestatus for more than 10,000, would
truncate without saying so.

### `/api/v1/entries/sgv.json` is hardcoded to ten documents on Nocturne

`Controllers/V1/EntriesController.cs`, the `{spec}` route, calls
`GetEntriesAsync(type: spec, count: 10, skip: 0)` — **`count` and every `find`
filter are dropped**. This is precisely the build `Nightscout::Capabilities`
was written against ("one answers every request with ten documents whatever
`count` asks for"), now identified. cgm-remote-monitor's `/entries/:spec`
instead sets `req.params.model` and runs the normal query path, so it honours
both.

`Capabilities#pick_entries_path` prefers the general endpoint and only falls
back to the typed one when the general returns nothing, so Nocturne never
selects it. **The preference is load-bearing, not a tidy-up.**

### 🐛 Fixed: a 304 was chased as a redirect

Nocturne's v1 `entries`, `treatments` and `devicestatus` routes all answer
`304 Not Modified` to a request carrying `If-Modified-Since`. Diaberry never
sends that header — but **Ruby files `Net::HTTPNotModified` under
`Net::HTTPRedirection`**, so any 304 reaching `Client#fetch` went to `follow`,
read a `Location` that was not there, re-fetched the same URL until the hop
budget ran out, and reported *"Nightscout redirected too many times."* — a
misleading error for a cache in front of the instance answering a question we
did not ask.

Now its own branch, before the redirect one: *"Nightscout answered 304 Not
Modified to a request that asked for everything."* Test: `"a 304 is refused as
itself, not chased as a redirect"`.

### Everything else checked and unchanged

- **cgm-remote-monitor's four-day default is still there** at `master`
  (`lib/server/query.js`, `deltaAgo = TWO_DAYS * 2`), with `entries` on
  `useEpoch: true` and `treatments`/`devicestatus` on `created_at`. §9 stands
  as written, landmine included.
- **Auth.** cgm-remote-monitor reads `?token=` from the query and the raw
  `api-secret` header or `?secret=`. Nocturne's `ApiKeyHandler` expects the
  **SHA-1 hex** in `api-secret` for a legacy secret and SHA-256 for a `noc_`
  value, and its `AccessTokenHandler` takes `?token=`. `Client#build_request`
  sends SHA-1 hex, `build_uri` sends `?token=` — correct for both, and
  `TOKEN_SHAPE` covers both token spellings.
- **Every field the mapper reads exists on both.** Nocturne's `Entry`,
  `Treatment`, `DeviceStatus` and `Profile` carry all of them, `isValid`
  included, and all four declare `[JsonExtensionData]` — so a field Nocturne
  has no column for (`isSMB`, for one) is preserved rather than dropped, which
  is what `Mapper#treatment` relies on.
- **IOB and COB.** `DeviceStatus.cs` carries `openaps.iob.{iob,basaliob,
  bolusiob}`, `openaps.{suggested,enacted}.{IOB,COB}` and `loop.{iob,cob}` —
  every path `Mapper#on_board_sample` reads.

### Still not measured

Everything here is source, not traffic. No request in this section was sent to
either server, and §10's caveats all still apply — most of all that a deployed
instance runs whatever it was pinned at, which is the whole reason
`Capabilities` probes rather than trusts a version string.

---

## 10. Not verified

Honest gaps in this probe:

- Only **one live** instance was probed, running **Nocturne**. §2's failures are
  now known **not** to apply to cgm-remote-monitor — see §9, read from source.
  **Do not "fix" the client by removing filters**: they are correct for the
  original server, and removing them would trigger the four-day default.
- cgm-remote-monitor was read from **source, not exercised**. No request in this
  document was ever sent to one. Source can lie about deployment: an old Heroku
  instance runs whatever version it was pinned at, and §9 describes `master`.
- Write endpoints untested (Diaberry is read-only by design, SPEC §1).
- Loop (iOS) and AndroidAPS `devicestatus` shapes not observed — only the
  OpenAPS/Trio one. `loop.iob.iob` / `loop.cob.cob` should be probed before
  claiming support.
- `isValid: false` never observed on the live instance; its meaning is inferred
  from the name, which is why the mapper treats only an explicit `false` as a
  reason to skip.
- Retention measured once; whether ~28 days is a configured TTL or simply the
  instance's age is unknown. `treatments` reaching 48 days argues for per-
  collection TTLs.
- Token auth never exercised against a *closed* instance — reads were open.

## 11. Reproducing this

Probe scripts are not committed (they take credentials). Recreate with:

```sh
cat > /tmp/ns.env <<'EOF'
URL=https://your-instance
TOKEN=your-read-token
EOF
chmod 600 /tmp/ns.env
```

Then, for any collection, the two questions that matter:

```sh
# 1. is filtering honoured? ask for a window that must be empty
curl -s "$URL/api/v1/entries.json?count=5&find[date][\$gte]=1000000000000&find[date][\$lt]=1000086400000&token=$TOKEN" | head -c 300
#    documents dated today => filters are ignored on this server

# 2. how much is there, and how far back?
curl -s "$URL/api/v1/entries.json?find\[type\]=sgv&count=100000&token=$TOKEN" | python3 -c \
  'import json,sys; d=json.load(sys.stdin); print(len(d), d[-1]["dateString"], d[0]["dateString"])'
```
