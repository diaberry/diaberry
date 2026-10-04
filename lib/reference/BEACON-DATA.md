# What Diaberry's own two doors actually do

Field-level reference for anyone, human or agent, working on the endpoint an
AID app uploads to, or the address a follower app reads. The mirror of
`NIGHTSCOUT-DATA.md`: that one records what a real Nightscout gives Diaberry,
this one records what AID and follower apps send to Diaberry and what they do
with what it answers.

`SPEC.md` §5.10 to §5.16 is the contract Diaberry implements. **This document is
evidence.** Where the two disagree, this file is the observation and SPEC is the
intent, and the serializers or `Beacon::Query` get fixed, in that order.

## How to read this document

Every statement rests on one of two kinds of evidence: **request lines recorded
from a real client** (Puma log at `debug`), or **the client's own source code**,
which is cited by repository, ref and file wherever a line depends on it. A
sentence that names a Swift or Kotlin file is read from that file; a sentence
that quotes a request and its status was seen on the wire.

Diaberry answers on five addresses, and the sections below say which client uses
which:

| Door | Address | Used by | SPEC |
|---|---|---|---|
| Write door, API v1 | `/api/v1/*` at the origin root | Trio, Loop | §5.10 |
| Write door, API v3 | `/api/v3/*` at the origin root | AndroidAPS (NSClientV3) | §5.16 |
| Read door, v1 | `/b/<token>/api/v1/*` | followers that keep the path | §5.11 |
| Read door, v3 | `/b/<token>/api/v3/*` | followers that speak v3 | §5.15 |
| Share at the root | `/api/v1/*?token=<share token>` | followers that discard the path | §5.14 |
| Handshake | `/api/v2/authorization/request/<token>`, on the write door and under `/b/<token>` | anything that treats the pasted secret as a Nightscout access token | §5.13 |

Not served, on purpose: socket.io, and everything under `/api/v2/notifications`.
These, the bare `/b/<token>` and every other path Diaberry does not implement
answer `404 {"status":404,"message":"Not Found"}`, never the framework's HTML
error page and never a `401` (a `401` would tell an app to keep trying
credentials at an address that will never work).

## Pointing a client at a development server

- Run Diaberry in **development** (`bin/rails server -p 3200`) and publish it
  over HTTPS. `tailscale serve --bg 3200` publishes `https://<host>.ts.net`
  to the tailnet; any tunnel that terminates TLS works the same way.
- `APP_ORIGIN` is the bare host name, **no port**. The tunnel terminates TLS on
  443 and proxies to 3200 privately; an address carrying `:3200` times out in
  Trio, and the error it shows is unhelpful.
- Development refuses an unknown `Host` header, so
  `RAILS_DEVELOPMENT_HOSTS=<host>.ts.net` is required. Without it every request
  is a 403 that looks like an app failure and is not.
- Record what the client sent, what Diaberry answered and what the app showed,
  as `NIGHTSCOUT-DATA.md` does: the request line from the log, the status, and
  one sentence about what the app did with it.

---

## Trio (write door, API v1)

Behaviour described is that of Trio 0.8.4 on iOS; file names are
`nightscout/Trio`.

### Connecting

- **The connect check is a real write.** `POST /api/v1/treatments.json` with
  `{"eventType":"Note","enteredBy":"Trio","notes":"Trio connected"}` and the
  SHA-1 `api-secret` (`NightscoutAPI.swift`, `checkConnection`). Trio calls it a
  success only on 2xx (`NetworkService.run`). So "connected" means the door
  accepted that password *at that moment*, and nothing more.
- **Glucose uploads need two switches on:** `isUploadEnabled` (Allow Uploads)
  **and** `uploadGlucose` (Upload Glucose), per the guard in
  `NightscoutManager.uploadGlucose`. Status and treatments need only the first.
  With the second off the diary stays empty while Trio's own ring buffer fills,
  so the setup copy names both.
- **A refused password has to be visible.** Trio keeps posting every cycle and
  gets `401`; Trio's own log should show `Upload of glucose failed`
  (`uploadGlucose` throws `URLError(.badServerResponse)` outside 2xx). Diaberry records the
  refusal (`upload_credentials.last_refused_at`) and the setup screen says the
  password in Trio is not this account's, instead of "Trio has not sent us
  anything yet" over a door that is answering Trio `401` every five minutes.

### First connect: Trio sends its stored history

Turning Upload on sent **190 readings, 196 devicestatus documents and 48
treatments in seconds**, covering the preceding day rather than just the current
cycle. Everything answered `200`. Consequences:

- The devicestatus **ring buffer stays at 2 rows**: the other 194 documents are
  older than `KEEP = 2.hours` and are pruned on write, as §3.14 intends.
  `on_board_samples` keeps all 196, which is the table meant to hold them.
- Nothing is double-counted: the second cycle's re-posts upsert onto the same
  `source_uid`s.
- The write door therefore has to take a whole stored history in one burst. The
  share rate limit must never apply to an AID (see "Rules that follow").

### What Trio sends

- **Entries carry no `device`**, so `glucose_readings.device` is nil for every
  row, matching a reading of `NightscoutAPI.swift`. The devicestatus documents
  *do* carry `"device": "Trio"`. A Trio cycle posts entries first and devicestatus
  a second later, and `UploadCredential#saw_upload!` throttles its write to once
  a minute, so learning the device name must **not** share that throttle (only
  the timestamp does), or the devicestatus call, the only one that names the
  device, is thrown away and `last_upload_device` stays nil for ever.
- **A devicestatus contains** `uploader.{isCharging,battery}` and
  `openaps.enacted.{insulinReq, COB, current_target, id, threshold, units, IOB,
  bg, deliverAt, reason, eventualBG, duration, manualBolusErrorString,
  reservoir}`. The `reason` string is the loop's full working in prose. All of it
  is stored and served verbatim, which is the point of keeping the whole
  document (§3.14).
- **Deletes arrive two ways.** By `created_at`, in batches, the override
  re-render pattern §4.1 predicted:

  ```
  DELETE /api/v1/treatments.json?find[created_at][$eq]=2026-01-01T08:00:00.000Z  → 200
  ```

  (six of these arrived together during the first sync), handled by
  `Beacon::Intake#delete_treatments`. And by id, when a carb entry is deleted
  from Trio's History screen:

  ```
  DELETE /api/v1/treatments.json?find[id][$eq]=00000000-0000-4000-8000-000000000000  → 200
  ```

  which is the `json_extract(raw, '$.id')` lookup, a different path from the
  `created_at` one.
- **No profile upload followed a basal-rate change.** A basal rate was changed
  and no `POST /api/v1/profile` arrived at all, so §5.10's expectation that a
  rate change produces a profile upload does not hold for this version. Whether
  Trio uploads profiles only at connect, only on an explicit save, or not at all
  is unknown, and Diaberry never relies on it: the Therapy sheet is kept by hand
  (SPEC §8.11).
- **Trio can read too.** With "download" on, it asks every minute for
  `GET treatments.json?find[carbs][$exists]=…`; its onboarding "import from
  Nightscout" reads `GET /profile.json?count=1`, which needs `_id`, `created_at`
  and `mills` to be present.
- **Temp targets and overrides** are in "Adjustments on the wire" below.

---

## Loop (write door, API v1)

`LoopKit/Loop` delegates every Nightscout request to **`LoopKit/NightscoutKit`**
(`Sources/NightscoutKit/NightscoutClient.swift` and `Models/`) through
`LoopKit/NightscoutService`. Refs read: NightscoutKit `main` @ `4ec9fd1`
(2026-06-26) and NightscoutService `dev` @ `8cd05a3` (2026-09-05).

### Setup on the phone

- **Loop has no upload switch.** The service's only screen is *Nightscout
  Login*: `Site URL`, `API Secret`, `Login` (`CredentialsView.swift`). `Login`
  runs `checkAuth` (`GET /api/v1/experiments/test`, which needs a `200`, and a
  `401` means unauthorized to it), and from then on every upload path runs with
  no further setting. The status screen shows URL, Status (*OK*), One-Time
  Password and Logout, nothing else. Setup copy therefore says *press Login*,
  not "turn Upload on".
- **The secret is always `SHA1_hex(secret)` in `api-secret`**, on GET, POST, PUT
  and DELETE alike (`callNS`). `Beacon::Secret` keeps that form.
- **The path the user pastes is dropped.** `url(with:)` rebuilds every request
  from scheme, host and port only, so a Diaberry that is not at the origin root
  would never be reached. Diaberry's write door is at the root.

### Every endpoint NightscoutKit knows

| Path | Verb | Diaberry |
|---|---|---|
| `/api/v1/experiments/test` | GET | ✅ `checkAuth` needs only a `200` |
| `/api/v1/entries` | POST | ✅ |
| `/api/v1/entries` | GET | ✅ `find[dateString][$gte]`/`$lte` + `count`, both parsed |
| `/api/v1/treatments` | POST, **PUT**, GET | ✅ PUT is one request per edited treatment, not a batch |
| `/api/v1/treatments/<id>` | DELETE | ✅ both `deleteTreatmentsById` and `deleteTreatmentsByObjectId` build this same path |
| `/api/v1/devicestatus` | POST, GET | ✅ |
| `/api/v1/profile` | POST, PUT | ✅ `updateProfile` puts the document with `_id` set |
| `/api/v1/profile/current` | GET | ✅ |
| **`/api/v1/profiles`** | GET | ✅ the **plural** spelling, see below |
| `/api/v2/notifications/loop` | POST | 404, **by decision** (below) |

`NightscoutClient.fetchProfiles` reads the **plural** path, with
`find[startDate][$gte]`/`$lte` and `count`, where `uploadProfile` writes to the
singular. Both doors serve both spellings of the one collection, and
`Beacon::Query` understands the `startDate` window. This matters beyond Loop:
**LoopFollow and LoopCaregiver are built on the same kit.**

### The write contract

- **A write must answer exactly `200`.** `callNS` treats any other status, `201`
  included, as failure. `postToNS` refuses anything that is not a JSON array of
  dictionaries *of the same length as what it sent*, and reads `_id` from each;
  a missing `_id` is tolerated and stored as `"NA"` rather than failing. A PUT
  or DELETE needs an empty body or valid JSON. `render_json` answers `200` with
  an echo on all three.
- **Batch limits are per collection**: 1000 readings, 1000 doses, 1000 carbs,
  1000 pump events, 50 devicestatus (each up to 20 KB), 400 settings profiles
  (each up to 2.5 KB). One request per batch, well inside the uploader budget.

### The nine event types Loop uploads

`Models/Treatments/NightscoutTreatment.swift`, `enum TreatmentType`:

| Loop `eventType` | `Nightscout::Mapper` kind |
|---|---|
| `Correction Bolus` | `smb` when automatic (or carb-free and ≤3 U with no flag), else `bolus` |
| `Meal Bolus` | `bolus` |
| `Carb Correction` | `carbs` |
| `Temp Basal` | `temp_basal`, automatic |
| `Note` | `note` |
| `Temporary Override` | `other` |
| `BG Check` | `other` |
| `Sensor Start` | `sensor_start` |
| `Site Change` | `site_change` |

**Nothing is dropped.** An `other` treatment is stored with its `raw` document
whole, its `eventType` as the label and a stable `source_uid`, and is handed back
to a follower verbatim; the ones that land there are simply not drawn as their
own thing on the diary. A sensor start and a site change are kinds of their own
(SPEC §5.6) because the kit rules read them; the row is otherwise unchanged,
with the same key, the same `raw` and the same echo. Trio's overrides arrive as
`Exercise` and land in `other` too, so this is the same treatment for both
loops.

### How Loop uploads doses, carbs and boluses

- **Every bolus is `Correction Bolus`**, with `automatic: true|false`,
  `type: normal|square`, `insulin`, `programmed`, `duration` (min) and
  `insulinType`; `Meal Bolus` exists in the kit and is never produced. The
  mapper reads `automatic` (`classify`), so an automatic bolus is an `smb`
  whatever its size and a hand-given 2 U is a `bolus`; the ≤3 U rule is only the
  fallback for a document with no flag. **A stated `automatic: false` beats the
  size rule**: otherwise every hand-given Loop bolus of 3 U or less would be
  filed as an SMB and join the loop's total. Trio, which sends neither key, is
  unaffected.
- **Doses are always POSTed, never PUT.** `DoseEntry.treatment` leaves `_id` out
  on purpose, so a temp basal that is superseded or finalised is re-POSTed with
  the same `syncIdentifier`; only carbs are PUT, and only with the `_id`
  Diaberry echoed (`ObjectIdCache`).
- **Deletes**: carbs and doses go to `DELETE /api/v1/treatments/<our _id>`;
  overrides go to `DELETE /api/v1/treatments/<UUID>`, the UUID being the `_id`
  Loop set itself. `source_uid` and `delete_treatment_by_id` handle both.
- **Sensor starts** come from CGM events as `Sensor Start` with
  `notes: "SensorID: …"`; **site changes** from pump events (`infusionSet`,
  `pump`) as `Site Change`; pump alarms as `Note`. All `enteredBy: loop://<phone>`.
  The kit rules read the first two.
- **Overrides** (the full table is under "Adjustments on the wire"): `_id` =
  `syncIdentifier` UUID, `enteredBy: "Loop"` or `"Loop (via remote command)"`
  (then also `remoteAddress`), `reason` = `"<symbol> <preset name>"`,
  `"Custom Override"`, `"Workout"` or `"Pre-Meal"` in the kit. Only
  `scheduleOverride` changes are recorded into the history that uploads
  (`LoopDataManager.swift`, `overrideHistory.recordOverride`); the pre-meal
  override is a separate setting and never reaches it, so Pre-Meal is not
  uploaded, and Workout is a preset in Loop 3. `duration` is in minutes when
  finite, `durationType: "indefinite"` otherwise, never both. An edit or early
  end is `DELETE /treatments/<UUID>` then a re-POST.

### What the entry and devicestatus documents carry

- **`GlucoseEntry`**: `sgv` as a float (`112.0`), `date` in epoch milliseconds
  as a float, `dateString`, `device` (the CGM's "manufacturer model name" or
  `loop://<phone>`), `type: "sgv"`, `trend` + `direction` when known, plus
  `mbg`, `trendRate`, `isCalibration`, `condition`. An `mbg` fingerstick has no
  `sgv` and is `type: "mbg"`, so it is **echoed but not stored as a reading**
  (§5.10's rule).
- **`DeviceStatus`**: `loop`, `override`, `pump`, `uploader`, `radioAdapter`,
  `created_at`, `device`, `_id`, `identifier`. Stored whole in the ring buffer,
  so `override.duration` (seconds) reaches a follower verbatim without Diaberry
  understanding it.
- **`LoopStatus`** nests `iob`, `cob`, `enacted`, `predicted`,
  `automaticDoseRecommendation`, `recommendedBolus`, `failureReason`. The two
  `Mapper#on_board_sample` needs are `loop.iob.iob` and `loop.cob.cob`, both
  present.
- **Basal IOB.** Current Loop sends `loop.iob.iob` and **no `basaliob`**
  (`StoredDosingDecision.loopStatusIOB` builds `IOBStatus(timestamp:, iob:)`
  only); the older `Models/IOBStatus.swift` sends `iob` and `basaliob` (and no
  `bolusiob`). `Mapper#on_board_sample` reads `basaliob` from whichever block
  carried it, so `basal_iob` is nil for a Loop that does not send it, which is
  the loop's own number being absent rather than Diaberry's being wrong.
  **`bolus_iob` is nil for Loop and is not derived from `iob - basaliob`**: these
  are the loop's own numbers, and computing the missing half locally is the
  regression `AGENTS.md` names.
- **Cadence.** A devicestatus is uploaded per dosing decision whose reason is
  `updateRemoteRecommendation`, `normalBolus`, `simpleBolus` or `watchBolus`,
  each carrying the last `loop` decision's `enacted` and `failureReason`
  (`uploadDosingDecisionData`); the `loop` decision alone uploads nothing. Loop
  refreshes its remote recommendation after every cycle, so the cadence is one
  per cycle, but if a phone shows a green light and no samples, this is the
  first place to look.

### Remote commands stay a 404, on purpose

`postNotification` (`/api/v2/notifications/loop`, and the APNS push that
LoopCaregiver sends) is how Loop asks Nightscout to **relay a remote command** to
another device: `startOverride`, `cancelOverride`, `deliverBolus` and
`deliverCarbs` all go through it. Diaberry relays nothing and initiates nothing
(SPEC §14, Law 4), so this is a stated non-goal rather than a gap. It answers a
JSON `404` like every other path Diaberry does not implement, which is what
tells the app the feature is absent rather than broken. A follower reads Loop's
data through the read door unchanged; a caregiver app cannot bolus through
Diaberry.

---

## AndroidAPS (write door, API v3)

`nightscout/AndroidAPS` at `master` @ `598e2eb` (2026-08-02), `core/nssdk` and
`plugins/sync`. The `dev` branch @ `5d2852b` (2026-09-11) is a rewrite of the
same code onto Kotlin Multiplatform and Ktor (`core/nssdk/src/commonMain/.../
networking/NightscoutApi.kt`, `NsAuth.kt`, `NsHttpResponse.kt`): the endpoints,
the empty-Bearer-then-handshake dance, the `Date header out of tolerance` trap
and the positional `ETag` parse (`eTagAsLong()`) are carried over unchanged, and
the food update/delete that `master` only commented out is refused before a
request is built.

### Its two sync plugins

**`nsclientV3`** (`core/nssdk/networking/NightscoutRemoteService.kt` is the whole
contract) is **API v3 end to end, writes included**:

```
GET    v3/status                        POST   v3/entries
GET    v3/lastModified                  PATCH  v3/entries/{identifier}
GET    v3/entries?sort$desc=date&type=sgv   DELETE v3/entries/{identifier}
GET    v3/entries/history/{from}        POST   v3/treatments
GET    v3/treatments?sort=created_at    PATCH  v3/treatments/{identifier}
GET    v3/treatments/history/{from}     DELETE v3/treatments/{identifier}
GET    v3/devicestatus/history/{from}   POST   v3/devicestatus
GET    v3/profile?sort$desc=date&limit=1    POST   v3/profile
GET    v3/profile/history/{from}        GET/POST/PATCH/DELETE v3/food
```

There is **no v1 anywhere in it** and no fallback: it is v3 or nothing.

**`nsclient`** (the legacy plugin) is **socket.io only**.
`services/NSClientService.kt` opens `IO.socket(nsURL)` and writes with
`emit("authorize")`, `emit("dbAdd")`, `emit("dbUpdate")`. It never makes a REST
write at all, so it is not a cheaper way in; it is the expensive socket.io
option, and the uploads ride the socket too. Diaberry does not serve it.

### What Diaberry answers

| What AAPS does | Where it is in its source | Diaberry |
|---|---|---|
| `Authorization: Bearer <token>` on every request; the first one **empty**, expects `401`, then `GET /api/v2/authorization/request/{token}` and reads `token` off the answer | `NSAuthInterceptor.kt`, `NightscoutAuthRefreshService.kt` | ✅ the handshake (§5.13) hands the pasted credential straight back, so the Bearer *is* the raw upload password; `Beacon::UploaderCredential` takes it, and the handshake forgets the `401` it just caused so the dance cannot lock an address out |
| `GET v3/status` → `apiPermissions` on six collections | `NSAndroidClientImpl.kt`, `ApiPermissions.isFull()` | ✅ all six `"crud"`, every field non-null, `version` `"15.0.3"` |
| `GET v3/lastModified` | same | ✅ `MAX(updated_at)` per table in ms, `0` for an empty one |
| `POST v3/{entries,treatments,devicestatus,profile}`, one document per request | `DataSyncSelectorV3.kt` | ✅ **bare** answer, `201` new / `200` + `isDeduplication`, `identifier` always present |
| `PATCH`/`DELETE v3/{entries,treatments}/{identifier}` | `NSAndroidClientImpl.updateTreatment` | ✅ `200 {}` found, `404` not; AAPS treats both as success |
| `GET v3/entries?sort$desc=date&date$gt=&limit=`, `GET v3/treatments?sort=created_at&created_at$gt=` | `NightscoutRemoteService.kt` | ✅ `Beacon::Query.parse_v3` speaks this |
| `GET v3/{entries,treatments,devicestatus,profile}/history/{from}` + `ETag` | same | ✅ `updated_at > from`, oldest touch first, `ETag: W/"<ms>"` |
| `GET v3/food` | same | ✅ `{status: 200, result: []}`: the permission is claimed and the collection is empty |
| `POST v3/food` | `DataSyncSelectorV3.kt`, **commented out**: `// NSCv3 doesn't support food update` | ✅ never sent by `master`, and answered anyway: an identifier back and the document dropped. A `404` here is the one refusal AAPS retries for ever, and withholding the permission instead turns the **whole** sync off, because `isFull()` checks all six together |
| settings of any kind | none | ❌ and never sent: no settings endpoint exists in the Retrofit interface at all |
| WebSockets (`NsClient3UseWs`, **default true**) | `BooleanKey.kt:101`, `NSClientV3Plugin.kt` | ❌ by decision (SPEC §14). **Setup copy must tell the user to turn it off**; with it off, `runLoop` polls over REST every 5 minutes (1 minute when the last BG is stale) |
| the legacy `NSClient` plugin | `NSClientService.kt` | ❌ socket.io only, no REST write anywhere in it |

**Routing.** v3 is served at the origin root, and `GET /api/v3/version` is the
one route that is not: nightguard probes it and reads the `404` as *use v1
instead*, which is the fallback that makes it work at the root (§5.14). AAPS
never asks for `version` (it reads the version off `status`), so the two
reconcile. Three tests pin the `404`, one of them in
`client_compatibility_test.rb`.

**`Nightscout::Mapper` takes AAPS unchanged**: `treatment` reads
`created_at || timestamp || date`, `classify` knows `isSMB`, the `SMB` event and
`AUTOMATED_UPLOADERS = /openaps|loop|aaps|androidaps|trio/i`, and IOB at
`openaps.iob.iob` with COB at `suggested.COB` is exactly what `on_board_sample`
and `cob_of` already read. There is no per-app branch and no room for one.

### How the phone is set up and how it syncs

- **What must be set on the phone.** `NsClientUrl` is taken with `https://`
  stripped and re-added: HTTPS only, no port juggling. The password goes in
  *NS access token* (`NsClientAccessToken`). *Use WebSockets* (`NsClient3UseWs`)
  defaults **on** and must be off. *Upload data to NS* (`NsClientUploadData`)
  defaults on. With WebSockets off the loop runs every 5 minutes, 1 minute when
  the last BG is stale, first run 2 minutes after start.
- **The round is a chain, and a chain breaks at its weakest link.**
  `LoadStatus → LoadLastModification → LoadBg → LoadTreatments → LoadFoods →
  LoadProfileStore → LoadDeviceStatus → DataSync`. Any download worker that
  throws stops the uploads for that round, so every GET this door answers is
  load-bearing for the uploads, not just the writes.
- **First load reads back up to 100 days** (`maxAge = T.days(100)`) in pages of
  500 (`RECORDS_TO_LOAD`), treatments always, entries only when Nightscout is
  the BG source or *Accept CGM data* is on. Devicestatus is read back for the
  last 7 minutes only, never paged.
- **`isFull()` gates the upload worker.** `DataSyncWorker` uploads only when
  `hasWritePermission`, i.e. all six `apiPermissions` are `crud`, `settings` and
  `food` included. Diaberry says `crud` for all six and means it for four.
- **First connect uploads the whole local history.** `resetToNextFullSync()`
  posts the phone's entries and treatments at one request per record, about
  10 ms apart (250 ms with *Slow sync* on), and does not backfill devicestatus.
  The uploader budget (1200 a minute, SPEC §5.16) stands.
- **A 4xx on a create is logged and skipped, not retried** (`◄ FAIL`, the cursor
  moves on), except a `404`, which is `◄ NOT_FOUND` and also moves on; a 5xx or a
  thrown exception returns `false` and the cursor stays. That is the
  "re-uploads for ever" case, and it is the server's own errors that cause it.
- **A delete in AAPS is a hard `DELETE v3/treatments/{id}`**, not a PATCH
  setting `isValid: false`. The mapper handles both anyway: an `isValid: false`
  treatment is not stored, and a PATCH that turns a stored row invalid removes
  it.
- **A trap with a name.** `NSAuthInterceptor` sends its own `Date` header, as
  epoch milliseconds in a string, not an HTTP date, so it is ignored and never
  rejected on. `DateHeaderOutOfToleranceException` is thrown when the **response
  body contains a date-tolerance message**, so Diaberry never emits that string,
  and a test asserts the `401` body does not. A server behind a proxy that
  rewrites `Date` is a failure mode worth knowing the name of.

### Requirements this puts on the door

Four things the door has to get right because of how AAPS behaves. Each has a
test, and each was found by a test written to assert the obvious thing.

1. **A treatment is filed at its own time, not at upload time.**
   `Beacon::Intake#treatments` stamps `created_at` with now only for a treatment
   carrying **no time in any field** (Trio's connect note). AAPS carries `date`
   in epoch milliseconds and often no `created_at` at all; stamping before the
   mapper ran would land every AAPS bolus, carb entry and temp basal at the
   moment of upload, and pile a first sync of a phone's whole history onto one
   minute.
2. **The delta checkpoint is exact arithmetic, not floating point.**
   `upsert_all` takes its timestamps from **SQLite's own clock**, with
   millisecond precision from `STRFTIME('%f')`, so `updated_at` ignores
   `travel_to` in tests. `(t.to_f * 1000)` then lands either side of the whole
   number depending on the value: `1788261179044.9998` for a row stored at
   `.045`. Rounding the `ETag` down there hands the newest row back on every
   cycle for ever, and the client's cursor never leaves it. The ETag uses
   `Time#to_r` and the checkpoint coming back `Rational(ms, 1000)`.
3. **Every answer carries a numeric `ETag`.** AAPS parses the header positionally
   and as a number on the delta pages *and* on the first-load profile read
   (`NSAndroidClientImpl.getLastProfileStore`, `GET v3/profile?sort$desc=date&limit=1`,
   which does `eTagString.substring(3, length - 1).toLong()`). Rack::ETag's
   default is `W/"<32 hex>"`, and `toLong()` on that throws
   `NumberFormatException`, which `callWrapper` retries three times and then
   lets escape `LoadProfileStoreWorker` as `Result.failure`. A failed link ends
   the WorkManager chain, whose **last** link is `DataSyncWorker`, the upload.
   The sequence on a phone: round one skips the profile read (Diaberry's
   `lastModified.profile` is 0), so the upload runs and AAPS posts its whole
   history and profile store; round two finds a profile newer than the
   checkpoint, calls `getLastProfileStore`, throws, and never reaches the upload,
   and every round after it does the same because the profile checkpoint only
   advances on a successful read. AAPS shows *Error* and nothing arrives.
   So `V3DoorController#numeric_etag` stamps the newest row's own `updated_at`
   on reads (the same number a history page gives, so the checkpoint AAPS stores
   from the profile read is the right one to page `profile/history/{from}`
   from) and now on everything else. Only this door: Loop and Trio speak v1, and
   a follower's v3 lives under the share path on the read door.
4. **A delta page never splits a millisecond.** `history/{from}` pages with
   `updated_at > from ORDER BY updated_at LIMIT n` and hands back the page's
   newest `updated_at` as the checkpoint. SQLite's `now` is fixed for one
   statement, so every row of one `upsert_all` (Diaberry imports in chunks of
   500, on both doors and in the Sidecar backfill) carries the **same**
   `updated_at`; a page cut inside a chunk returns part of it and a checkpoint
   strictly past the rest. Walked in a test: 1,150 notes in one POST, read back
   at 300 a page, reached the client as 750. AAPS reads 500 a page, the same as
   the chunk, which lines up by luck. A full page is therefore topped up with
   whatever else shares its last millisecond (`Beacon::Query#delta`), so a page
   can run a chunk over the limit and no row is skipped. Test: *"AndroidAPS's
   delta pages never lose a row of a big import"*.

---

## Followers (read door)

### The handshake a follower asks for first

Some followers treat the pasted share token as a Nightscout **access token** and
will not proceed until `/api/v2/authorization/request/<token>` answers; a `404`
there ends the conversation. Nightscout's own answer, from
`cgm-remote-monitor@master`, `lib/authorization/endpoints.js`:

```js
endpoints.get('/request/:accessToken', function requestAuthorize (req, res) {
  var authorized = authorization.authorize(req.params.accessToken);
  if (authorized) {
    res.json(authorized);
  } else {
    res.sendJSONStatus(res, consts.HTTP_UNAUTHORIZED, 'Unauthorized', 'Invalid/Missing');
  }
});
```

and `lib/authorization/index.js`, `authorization.authorize`:

```js
      const token = env.enclave.signJWT({ accessToken: subject.accessToken });
      const decoded = env.enclave.verifyJWT(token);
      var roles = subject.roles ? _.uniq(subject.roles.concat(defaultRoles)) : defaultRoles;

      authorized = {
        token
        , sub: subject.name
        , permissionGroups: _.map(roles, storage.roleToPermissions)
        , iat: decoded.iat
        , exp: decoded.exp
      };
```

So the body is exactly five keys: `token`, `sub`, `permissionGroups`, `iat`,
`exp`. Four more facts that decide what Diaberry answers:

- **`permissionGroups` is a list of lists**, one per role. The roles are seeded
  in `lib/authorization/storage.js`: `admin` → `['*']`, `readable` →
  `['*:*:read']`, `careportal` → `['api:treatments:create']`, `denied` → `[]`.
- **`token` is a JWT**, signed for **8 hours** (`enclave.signJWT`, default
  lifetime `'8h'`), and `iat`/`exp` are that JWT's own claims, in **seconds**.
  The client sends it back as `Authorization: Bearer <jwt>`, which is the only
  thing `lib/api3/security.js` `authenticate()` looks at.
- **A token that resolves to nothing is `401`**, with the same body the write
  door already sends for a bad `api-secret`:
  `{"status":401,"message":"Unauthorized","description":"Invalid/Missing"}`.
- **A Nightscout access token is `<name>-<16+ hex>`** (`storage.findSubject`
  splits on `-` and rejects a last part shorter than 16). Diaberry's share
  tokens are 16 characters with no hyphen and its upload passwords are
  `xxxx-xxxx-xxxx`; **neither is that shape**. Whether any follower validates
  the shape client-side before it asks is unknown; GlucoseBar does not, and
  sends the token to the handshake unchanged.

### What Diaberry answers

```
GET /b/<share token>/api/v2/authorization/request/<anything>
→ 200 {"token":"<the share token>","sub":"<the share's name>",
       "permissionGroups":[["*:*:read"]],"iat":…,"exp":iat+8h}

GET /api/v2/authorization/request/<upload password>
→ 200 {"token":"<what was sent>","sub":"uploader",
       "permissionGroups":[["*"]],"iat":…,"exp":iat+8h}
→ 401 {"status":401,"message":"Unauthorized","description":"Invalid/Missing"}

GET /b/<token>/api/v3/{version,entries,treatments,devicestatus}   → 200 {status, result}
GET /api/v1/*?token=<share token>                                 → 200, read only
GET /api/v1/* with API-SECRET: <raw share token>                  → 200, read only
POST/PUT/DELETE /api/v1/* with a share token                      → 401
GET /api/v3/* at the origin root                                  → 404, on purpose
```

Three places this deliberately differs from Nightscout, each for a reason:

- **`token` is not a JWT.** Diaberry has no second credential to mint and no key
  to sign one with; the address already *is* the credential (§5.11). So the
  token that came in comes back out, which also makes the `?token=` route worth
  trying next: an app that stores what the handshake returned and puts it in a
  query string then has a working token rather than a dead JWT.
- **The read door never says `401` here.** The path was already resolved through
  `Share.authenticate` before the action ran; the token in the trailing segment
  is whatever the app's settings screen collected, and §5.11 ignores
  `api-secret`, `?token=` and `Authorization` rather than rejecting them, for
  the same reason. A bad *path* is still `404`, like every other refusal.
- **`exp` is eight hours from now** although nothing expires at that moment. It
  is what tells a client when to ask again, it costs one request per share per
  eight hours, and copying Nightscout's number is cheaper than explaining a
  different one to an app whose source cannot be read.

The token in the trailing path segment is moved into the query string by
`Beacon::TokenToQuery` before anything logs it, the same as the `/b/<token>`
prefix. Otherwise the *upload password* would be written into the production log
in full, which the `/api/v1` door never does.

### The three follower apps compared

Read from source at `master`: `johandegraeve/xdripswift` (what Zukka is built
on), `t1dtools/GlucoseBar`, `nightscout/nightguard`. **nightguard is iOS and
watchOS, not Android**: 166 Swift files, no Kotlin.

| | **Zukka** (xDrip4iOS) | **GlucoseBar** (macOS) | **nightguard** (iOS/watchOS) |
|---|---|---|---|
| the `/b/<token>` path | **discards it**: `Endpoint(host:scheme:path:)` with the path a constant | keeps it | keeps it (`appendPathComponent` onto the configured URL) |
| API version | v1 only | v3 only | v3, **falls back to v1** on 404/405/401 |
| authentication | `API-SECRET: sha1(secret)` or `?token=` | v2 handshake → `Authorization: Bearer` | v2 handshake → Bearer; legacy `API-SECRET: <raw token>` or `?token=` |
| socket.io | not seen | polls constantly, but `fetch()` returns early only *if* the socket connected, so HTTP is the working path | not seen |
| what it needs from Diaberry | `?token=` at the root (§5.14) | `/api/v3/entries` under `/b/<token>` (§5.15) | nothing: its v1 fallback already fits the read door |

Three details from those sources that each shaped the door:

- **nightguard treats `401` on `/api/v3/version` as a hard failure**, and only
  `404`/`405` as *use v1 instead*. So v3 is served **under `/b/<token>` only**,
  and the origin root still answers `404` there: answering the probe at the root
  would take away the fallback that makes nightguard work at all.
- **`units` on an entry outranks `settings.units` from `status.json`** in
  `NightscoutService.swift`'s `units(from:)`. Emitting it on a v3 entry would
  show mg/dL to someone who reads mmol/L, so v3 entries carry no `units`.
- **GlucoseBar's `Test Connection` can report failure while the server answers
  perfectly.** `authenticate()` guards on an `isAuthenticating` flag that is
  never lowered on an early return or on any response over 299, so one failed
  attempt jams every later one until the app restarts, and the button builds a
  fresh provider whose initialiser races the check it then performs. The log
  shows the handshake returning `200` and the app going on to fetch entries at
  the same time as its UI reports a credential problem. Not Diaberry's to fix;
  worth knowing before reading its UI as evidence.

### GlucoseBar: an API v3 client

Given the address, GlucoseBar asks for exactly two things: the v2 handshake under
`/b/<token>` and `socket.io` at the **origin root**, not under the token. It never
sends `api-secret`, never sends `?token=`, and never asks for `/api/v1/anything`.
With the handshake answered it goes on to data:

```
GET  /b/<token>/api/v2/authorization/request/<token>                    → 200
GET  /b/<token>/api/v3/entries?sort$desc=date
       &fields=sgv,trend,direction,date,identifier&limit=288
GET  /b/<token>/api/v3/devicestatus?sort$desc=created_at
       &limit=1&skip=0&fields=_all
```

So the handshake is necessary and not sufficient. `/api/v2/authorization/request`
is *v3's* authentication step (`lib/api3/security.js` takes the JWT that
handshake returns as `Authorization: Bearer`), and GlucoseBar is a **v3 client**:
the v1 read door is not an API it speaks at all. What v3 needs, from those
request lines alone: a different envelope (`{status, result}`),
`sort$desc` / `limit` / `skip` / `fields` (including `fields=_all`), and
`identifier` where v1 says `_id`. That is a different API, not a variation on the
one that existed, which is why it is its own door (SPEC §5.15, §5.16).

- **GlucoseBar keeps the `/b/<token>` path for v3** (`…/b/<token>/api/v3/entries`,
  not `/api/v3/entries` at the root), so the path-as-credential design holds for
  everything except socket.io.
- **The refusal path is clean.** An app still holding a dead share's token gets
  `404` from the handshake and goes no further. A dead share reads as a dead
  address, which is what §5.11 intends.
- **`/socket.io/` polling never stops**, roughly every 30 seconds at the origin
  root, and does not stop when the handshake starts succeeding. It is an
  independent always-on attempt rather than a gate.

### Zukka (xDrip4iOS): v1, at the root, with no credential in the path

Zukka is the exact opposite of GlucoseBar in every dimension, and between them
they define the two shapes a follower can take. Pasted as
`https://<host>/b/<token>`, it sends everything to the origin root with no
credential:

```
GET /api/v1/status.json                                      → 401
GET /api/v1/entries/sgv.json?count=1                         → 401
GET /api/v1/devicestatus                                     → 401
GET /api/v1/profile                                          → 401
GET /api/v1/treatments?find[created_at][$gte]=2026-01-01T…   → 401
GET /api/v1/experiments/test                                 → 401
…                                                            → 429 Too Many Requests
```

Twenty-eight requests, every one `401`, and on the tenth failure inside a minute
`Beacon::FailureCounter` locked the address, so what the app showed its user was
*"too many requests"*, not *"unauthorized"*. That is the counter doing its job,
and a worse sentence for someone trying to set the thing up. The parsed
parameters were `{"count" => "1"}` and the `find[…]` filters: no `?token=`, no
`?secret=`, and nothing `UploadCredential.authenticate` would look at.

**Why, from the source.** `Endpoint+Nightscout.swift` builds every request from
**host and scheme only**, with the path as a constant:

```swift
static func getEndpointForLatestNSEntries(hostAndScheme: String, count: Int,
                                          minimumTimeStamp: Date, token: String?) -> Endpoint? {
    let (host, scheme) = EndPointScheme.getHostAndScheme(hostAndScheme: hostAndScheme)
    …
    if let token = token { queryItems.append(URLQueryItem(name: "token", value: token)) }
    return Endpoint(host: host, scheme: scheme, path: "/api/v1/entries/sgv.json", …)
}
```

So **`/b/<token>` can never reach this client**: the path is discarded before the
URL is built, and it is removed at the moment the URL is saved
(`SettingsViewNightscoutSettingsViewModel.swift`: *"make a clean URL with just
the scheme and host"*). `https://<host>/b/<token>` and `https://<host>` are the
same setting. `NightscoutSyncManager.swift` shows the only two credentials it
will ever offer, both of them Nightscout's own:

```swift
if let apiKey = UserDefaults.standard.nightscoutAPIKey {
    request.addValue(apiKey.sha1(), forHTTPHeaderField: "API-SECRET")
}
if let token = UserDefaults.standard.nightscoutToken {
    request.url = URL(string: url.absoluteString + "\(sep)token=\(token)")
}
```

**The design answer.** Every path Zukka asks for (`status.json`,
`entries/sgv.json?count=`, `treatments?find[created_at][$gte]=`, `devicestatus`,
`profile`, `experiments/test`) is already implemented and correct on the read
door. Nothing about the data is missing; what is missing is a way to know
*which share is asking* when the token is not in the path. `?token=<share
token>` at the origin root is that way: it is Nightscout's own scheme, it is one
of exactly two things this client can send, and it costs no new stored digest
(the share token is already looked up by digest). That is §5.14.

What works and what fails in Zukka's settings:

- **Password in the API_SECRET box: fails.** Zukka sends `sha1(API_SECRET)` in the
  header, and a share token is only ever matched in the clear (§5.14), so the
  key can never match. The invite page's wording, *"Often called the API secret,
  the token, or the URI secret"*, makes this the one wrong box out of three.
- **Password in the Token box: works.** Zukka appends `?token=<share token>` to
  every request, which is the root door's own scheme, and glucose arrives.
- **One-paste shape exists.** The same URL handler pulls a `token` query
  parameter out of a pasted address and fills the Token box with it, so
  `https://<host>/?token=<share token>` sets both fields in one paste.
  GlucoseBar and nightguard need the token in the path, so that would be a
  second address, not a replacement.

A run with a real loop uploading and Zukka reading, as a sequence of statuses:

```
(wizard mints the upload password; the AID claims it)
POST /api/v1/devicestatus.json                                 → 200   (two per cycle, every cycle)
POST /shares  (a device share for Zukka)
GET  /api/v1/{devicestatus,profile,treatments}?token=<typo>    → 401 ×3
GET  /api/v1/{devicestatus,profile,treatments}?token=<share>   → 200 ×3
DELETE /shares/<id>
GET  /api/v1/{devicestatus,profile,treatments}?token=<deleted> → 401   (every poll from here)
(a new share; the app still holding the old token)             → 401
GET  /api/v1/devicestatus?token=<new share>                    → 200
GET  /api/v1/status.json   (no credential, see below)          → 401
```

What it establishes:

- **IOB, COB, pump battery and uploader battery appear on the phone from the
  first successful poll.** The ring buffer's documents run through Zukka's own
  `NightscoutDeviceStatusResponse` decoder (compiled from source) decode in every
  field. The share row on Profile reads *Since <date>* after the first `200`,
  with `first_fetched_at` set on the response actually served, not on the `401`s
  before it.
- **A deleted share is refused on the app's very next poll**; nothing is cached
  on Diaberry's side. Zukka keeps showing the last numbers it fetched, and hides
  IOB/COB/battery once the newest document it holds is older than **17 minutes**
  (`ConstantsHomeView.loopShowNoDataAfterMinutes`).
- **Zukka fetches status only when it syncs**, not on a timer of its own. Its
  home screen shows the *reading's* age, not the loop's, so "glucose fine,
  minutes ticking, no IOB" is what a stale or absent devicestatus looks like from
  the phone.
- **Zukka probes `/api/v1/status.json` with no credential**, once a minute while
  its Nightscout settings screen is open (`FollowerServiceStatusMonitor.swift`,
  `Timer … 60`). Nightscout answers that path publicly; Diaberry answers `401`,
  Zukka decodes that as *fetch error* in its service-status line, and **each
  probe costs the address one of its ten strikes a minute** (`refuse` →
  `FailureCounter.hit!`, regardless of whether a credential was offered). One a
  minute cannot lock anything on its own; combined with a stale token it is three
  of the ten. Whether to answer an anonymous `status.json` the way Nightscout
  does is a decision, not a bug.
- **The lockout is per address, and a household is one address.** Behind a home
  router, an AID and a follower share one address, so ten follower refusals in a
  minute would answer the AID's uploads `429` too. This follows from
  `refuse_a_flood` keying on `remote_ip`.

### Other behaviour of the read door

- **Sidecar installs relay near-live data to their own followers.** The ring
  buffer is fed from `import_on_board` on every poll (SPEC §3.14, §5.5), and the
  poll runs every five minutes rather than every six hours, so a follower should
  see near-live data in Sidecar as in Default (check it in both modes).
- **The bare address `/b/<token>`**, which is what a person taps when they are
  sent one, answers `404 {"status":404,"message":"Not Found"}`, and neither it
  nor any other refusal counts as a fetch: only a response Diaberry actually
  served moves a share to *Since <date>*.
- **The unimplemented paths do not ask for a password first.** `/b/<token>/*`,
  `/api/*` and `/socket.io` all answer the JSON `404` (see the table at the top).

---

## Adjustments on the wire

Three apps, four `eventType`s, and no two of them agree on a field. Read from
`nightscout/Trio` @ `dev`, `LoopKit/Loop` + `NightscoutKit` @ `dev`, and
`nightscout/AndroidAPS` @ `master`. All targets are mg/dL on the wire for all
three apps.

### Trio

| Event | `eventType` | Fields | Notes |
|---|---|---|---|
| Temp target | `Temporary Target` | `duration` (min), `created_at`, `enteredBy: "Trio"`, `notes` = preset name or `"Temp Target"`, `targetTop` = `targetBottom` = target | No `reason`, no `id`. Uploads happen on change, not every cycle. Early cancel: a **second** document with the same `created_at` and the elapsed duration, **no DELETE**; the two share a `source_uid` (`tr-<ms>-temporary-target`) so the upsert leaves one row with the shorter duration. Trio compares targets in mg/dL internally; a value under 30 would be a unit slip and is converted defensively (SPEC §5.6). |
| Override ("Adjustment") | `Exercise` | `duration`, `created_at`, `enteredBy: "Trio"`, `notes` = preset name or `"Custom Override"`, `id` | **Nothing else**: no percentage, no target. Indefinite = `duration: 43200` (30 days). Early cancel: `DELETE …?find[created_at][$eq]` then re-POST with the actual minutes. |

### Loop

| Event | `eventType` | Fields | Notes |
|---|---|---|---|
| Override | `Temporary Override` | `created_at` (start), `enteredBy: "Loop"`, `_id` = UUID (→ `identifier` after `normalize_client_id!`), `duration` (min, **only when finite**), `durationType: "indefinite"` (only when indefinite; then no `duration`), `reason` = `"<emoji> <preset name>"` or `"Custom Override"`, `insulinNeedsScaleFactor` (float, optional), `correctionRange: [low, high]` mg/dL (optional) | No temp targets at all; Pre-Meal and Workout are **not uploaded**. Edit / early end / extend: the same UUID re-POSTed with the real duration → one row via `source_uid`. Only changed events re-upload. |
| Pump suspend | `Temp Basal` with `reason: "suspend"` | | Already a `temp_basal`; not an adjustment. |

### AndroidAPS (v3 door)

| Event | `eventType` | Fields | Notes |
|---|---|---|---|
| Temp target | `Temporary Target` | `date` (ms), `utcOffset` (min), `identifier`, `isValid`, `app: "AAPS"`, `duration` (min) + `durationInMilliseconds`, `targetTop`/`targetBottom` mg/dL, `units: "mg/dl"`, `reason` ∈ Custom · Hypo · Activity · Eating Soon · Automation · Wear | Early cancel: the same record PATCHed with the elapsed duration. Delete in AAPS: hard `DELETE v3/treatments/{id}`. |
| Profile switch | `Profile Switch` | `profile` (customised name, e.g. `Weekend(120%,1h)`), `originalProfileName`, `percentage` (int, 100 = unchanged), `timeshift` (**ms**), `duration` (min; **0 = permanent**), `profileJson` | An adjustment when `duration > 0 \|\| percentage != 100 \|\| timeshift != 0`. A permanent switch (0 / 100 / 0) is a settings change, not an adjustment, and stays `other`. No cancel path exists; a new switch supersedes. |
| Effective profile switch | `Note` with `originalProfileName` present | | One per profile the pump accepted. **Must not be drawn and must not be treated as a user note.** |
| Running modes | `OpenAPS Offline` | `mode`, `duration` | Out of scope for the lane; stays `other`. |

**Identity needs no change.** `source_uid` already handles all of the above
(client `identifier` → Loop `syncIdentifier` → `tr-<ms>-<event-slug>`), so
re-POSTs and PATCHes collapse onto one row. Nothing in the intake or in either
door's responses changes for this; the read door serves each document verbatim
out of `raw`.

**One thing to get right.** `Beacon::Query` matches `find[eventType]` against
`COALESCE(json_extract(raw, '$.eventType'), label)`, not against `treatments.label`
alone. On the three adjustment kinds `label` is a display name ("Charging", not
"Exercise"), so a client downloading its own overrides back would otherwise get
an empty list. Pinned by a test that asks for `Exercise` and gets a row labelled
`Charging`.

---

## Rules that follow from this evidence

- **The share rate limit is gated on the share a request actually
  *authenticated as*, never on what was offered.** `offered_share_token` reads
  the same `api-secret` header an AID sends its password in, so gating on it makes
  every Trio and Loop request look like a follower offering a token, and the
  write door's 300 a minute becomes a follower's 120. Trio's first connect sends
  its whole stored history in seconds; it would be cut off part way with a `429`
  and no explanation. `authenticate!` is declared first, so the answer is settled
  by the time the limit runs. `test/integration/beacon/client_compatibility_test.rb`
  runs one test per real client, each making that client's own requests, so the
  next thing wired up has to leave the last one working.
- **`users.aid_app` is display copy.** Nothing in either door or in
  `Nightscout::Mapper` branches on it; they classify from the document in front
  of them. Choosing Trio or Loop in the app changes labels and blurbs and nothing
  about what is accepted, which is why the two cannot break each other: there is
  no switch to get wrong.
- **A credential minted before the account exists is never destroyed by a later
  wizard step.** The connect check proves only that the door accepted a password
  once, so a pending credential meeting a Default account is claimed by the door,
  the wizard discards one only at a Sidecar switch, a row that has accepted an
  upload is never minted over, and `to_default!` and `rotate!` claim (SPEC §3).
- **Lockout is per address** (`FailureCounter`, ten failures a minute), and every
  refusal counts, anonymous probes included.

---

## Checks to run against a real client

Each is a procedure and an expected result, for anyone with a phone or an
emulator pointed at a development server (see the setup above). Record what
happens as described at the end.

**Trio**

1. Settings → Services → Nightscout: paste address and password, Connect. Expect
   one `Note` "Trio connected" treatment and Trio showing connected; record the
   exact request.
2. Turn Upload on. Within one loop cycle: `glucose_readings` gains rows keyed
   `sgv-<epoch>`, `on_board_samples` and `device_status_documents` gain two rows
   per cycle, the loop light goes green and the Diary's today cell shows `% so far`.
3. Enter carbs, then delete them in Trio's History: a `Carb Correction` with `id`,
   then `DELETE …?find[id][$eq]` removes the row.
4. Start and cancel an override: an `Exercise` treatment, then
   `DELETE …?find[created_at][$eq]` plus a re-POST, one row with the new duration.
5. Set a temporary target and cancel it: still one row, shorter duration, no
   DELETE. Record whether `targetTop`/`targetBottom` arrive in mg/dL.
6. Change a basal rate: record whether `POST /profile.json` arrives, and if so
   that `basal_profiles` gains a row with `document`.
7. Turn "download" on: every minute `GET treatments.json?find[carbs][$exists]=…`
   is answered with Diaberry's carbs; Trio shows no duplicates and logs no decode
   errors.
8. Trio's onboarding "import from Nightscout" against Diaberry:
   `GET /profile.json?count=1` parses.
9. Twelve minutes of airplane mode: Diaberry's ring shows red at 10, Trio catches
   up afterwards, and the reading counts match.
10. *Give me a new password*: Trio's next upload fails until the new password is
    pasted, then resumes with no duplicate rows.
11. On the wizard's connect step, connect Trio, then choose *"I already use
    Nightscout and want to try Diaberry alongside it"* and finish: Trio's next
    cycle gets `401` (the door is shut in Sidecar) and its log shows `Upload of
    glucose failed`. From the profile, *"Connect Trio directly to Diaberry"*
    shows **no new password**, and uploads land with the one Trio already has.
    Opening the connect step in a second browser after Trio has connected reads
    *"Already in Trio, and uploading."* and Trio is never refused. A wrong
    password typed into Trio makes the setup screen say *"The password in Trio is
    not this account's."* within a minute.

**Loop**

12. Settings → Services → Nightscout: URL and secret, Login: `GET
    /experiments/test` answers `200` and Loop shows the service configured.
13. First connect: batches of up to 1000 entries/treatments, 50 devicestatus and
    up to 400 profiles, with no `413`, no `429`, every echo the same length, and
    no failed upload in `RemoteDataServicesManager`'s log.
14. Add carbs, edit them (time and grams), delete them: POST (with
    `syncIdentifier`), `PUT` with the echoed `_id`, `DELETE /treatments/<_id>`,
    all `200`, one row throughout.
15. Enable, edit and cancel an override: POST with a UUID `_id`, a re-POST, then
    `DELETE /treatments/<UUID>`. Record whether `insulinNeedsScaleFactor` and
    `correctionRange` are on every POST or only the first, and whether an
    indefinite override omits `duration` and sends `durationType: "indefinite"`.
16. A temp basal running and then finalised: one row, final duration.
17. `loop.iob.iob` and `loop.cob.cob` land as samples, the on-board lane draws,
    and `override.duration` (seconds) is relayed verbatim to followers.
18. Loop's therapy-settings import from Diaberry: `GET /profile/current` parses
    (`store.*.timezone` as `ETC/GMT±N`; record whether Loop accepts what it
    uploaded).

**AndroidAPS** (full build with the Virtual Pump driver, or the AAPSClient flavour
for the read half)

19. Config Builder → **NSClient V3**, URL and password pasted, **Use WebSockets
    off**. Record the empty-Bearer `401`, the handshake that answers it, and
    whether AAPS shows *Authorized* off `status`. If it does not, `apiPermissions`
    is the first thing to look at.
20. First connect: record how many requests, over how long, whether any `429`
    appeared (the budget is 1200 a minute), and whether the round completed or
    restarted.
21. A bolus, a carb entry, an SMB and a temp basal: one row each, right time,
    right `kind`; the SMB reads as `smb` and the temp basal as automatic. **Watch
    the times especially** (requirement 1 above).
22. Edit and then delete a carb entry: `PATCH v3/treatments/{identifier}` and
    `DELETE`, one row throughout and no orphan. Record whether a PATCH carries
    the whole document, and whether a delete is a hard `DELETE` or a PATCH with
    `isValid: false`.
23. Leave it running an hour: `openaps.iob.iob` and `suggested.COB` land as
    `on_board_samples`, the lane draws, the ring buffer stays bounded, the loop
    light goes green and the device name reads `openaps://…`.
24. The download half: `history/{from}` pages advance, the `ETag` moves each time
    and never repeats a page, and AAPS's record count settles rather than
    climbing. Record the exact `ETag` strings.
25. A profile switch: `POST v3/profile` with the whole store, and the schedule
    Diaberry derives matches what AAPS shows. Then rotate the upload password and
    confirm AAPS stops with an auth error rather than silently doing nothing.
26. A temporary target, shortened and then deleted: `POST`, `PATCH` with the
    elapsed duration, `DELETE`; one row, `kind: "temp_target"`, `label` the
    reason, and the pill on the day view follows the shortened duration.
27. A 120 % / 2 h profile switch: `kind: "profile_switch"`, `percentage: 120`,
    `timeshift_min` in **minutes** and not milliseconds, `duration_min: 120`. A
    plain permanent switch (100 %, no shift, no duration) is `other` and drawn
    nowhere. The `Note` twin carrying `originalProfileName` is filed as `other`,
    not as a note the user wrote.

**Followers**, for each of GlucoseBar, Zukka, nightguard and any other:

28. Paste the address (and the password where a field is mandatory). Record
    every request the app makes (path, query, headers, `Accept`), and whether it
    sent `api-secret`, `?token=`, or tried `/api/v2/authorization`.
29. Glucose, delta, arrow and age appear within 5 to 15 minutes; IOB/COB where
    the app shows them; basal now; pump reservoir and battery; last loop time;
    temp target or override where shown; the profile's targets and units colour
    the app correctly (`status.json` `settings.units` / `thresholds`).
30. The row on Profile flips to *Since <date>* after the first fetch.
31. Turn the link off: the app stops updating on its next poll and shows its own
    stale state.
32. Open the invite on a second phone after the first revealed it: *This invite
    has already been used.* On the first phone after 16 minutes: *This invite ran
    out.*
33. Record whether the app discards the `/b/<token>` path and hits `/api/v1/*`
    at the root.
34. On a Tailscale install: the loop uploads fine, a follower off the tailnet
    cannot reach the address, and *Add a person* shows the tailnet sentence.

**Sidecar to Default**

35. Start in Sidecar with a real Nightscout; switch to Default in Manage; point
    Trio at Diaberry. Expect *Waiting for your first upload…*, then the overlap
    sentence; the same bolus arriving through both doors is one row
    (`Treatment.count` before and after a sync); *Stop reading now* deletes the
    connection.

## How to record a finding

Under the check, in the style of `NIGHTSCOUT-DATA.md`: the exact request line, the
exact response, and one sentence about what the app did with it. Where an
observation contradicts SPEC §5.10 to §5.16, write it here **first**, then fix the
serializers or `Beacon::Query`, then update SPEC.
