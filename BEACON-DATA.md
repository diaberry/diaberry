# What Diaberry's own two doors actually do

Field-level reference for anyone — human or agent — working on the endpoint an
AID uploads to, or the address a follower reads. The mirror of
`NIGHTSCOUT-DATA.md`: that one records what a real Nightscout gave us, this one
records what real phones send us and what they do with what we answer.

`SPEC.md` §5.10–§5.12 is the contract Diaberry implements. **This document is
evidence.** Where the two disagree, this file is the observation and SPEC is the
intent — and the serializers or `Beacon::Query` get fixed, in that order.

## Status: Trio verified 2026-08-30, Loop and followers not yet

First real client: **Trio 0.8.4 on iOS**, over a Tailscale HTTPS name to a
development server (`tailscale serve` → `localhost:3200`). Everything below
with a ticked box was observed; everything else is still a checklist.

Loop has not been pointed at this, and no follower app has read from it.

Run this after Phase 4, on a public-HTTPS install first and a Tailscale install
second. Record what was sent, what we answered, and what the phone showed — the
way `NIGHTSCOUT-DATA.md` does, with real request lines from the Puma log at
`debug`.

## Known gaps in what has been verified

- **Loop has not been tested at all.** Every Loop request shape in `SPEC.md`
  §5.10 is still derived from `NightscoutKit`'s source rather than observed.
- **No follower app has read from the read door.** Items 19–24.
- **Nothing has run for more than an hour.** The overnight behaviours - the
  ring buffer staying bounded, the 4am sweep, the seven-day overlap ending -
  need a machine that stays up. That is the VPS.

## 0. The setup that produced these observations

- Diaberry in **development** mode on macOS, `bin/rails server -p 3200`.
- `tailscale serve --bg 3200` publishing `https://<host>.ts.net` to the tailnet;
  Trio on an iPhone on the same tailnet.
- `APP_ORIGIN` is the bare tailnet name, **no port**: Tailscale terminates TLS
  on 443 and proxies to 3200 privately. An address carrying `:3200` times out
  in Trio, which is worth knowing because the error it shows is unhelpful.
- Development refuses an unknown `Host` header, so
  `RAILS_DEVELOPMENT_HOSTS=<host>.ts.net` is required. Without it every request
  is a 403 that looks like an app failure and is not.

## First findings, 2026-08-30 (Trio 0.8.4)

**Trio backfills its own history on first connect.** Turning Upload on sent
**190 readings, 196 devicestatus documents and 48 treatments in seconds**,
covering the preceding day, not just the current cycle. Everything answered
`200`. Consequences that held:

- The devicestatus **ring buffer stayed at 2 rows** — the other 194 documents
  were older than `KEEP = 2.hours` and were pruned on write, exactly as §3.14
  intends. `on_board_samples` kept all 196, which is the table meant to hold
  them.
- Nothing was double-counted: the second cycle's re-posts upserted onto the
  same `source_uid`s.

**Trio deletes by `created_at`, in batches.** Six of these arrived together
during the first sync:

```
DELETE /api/v1/treatments.json?find[created_at][$eq]=2026-08-29T22:51:28.637Z  → 200
```

This is the override re-render pattern §4.1 predicted, and
`Beacon::Intake#delete_treatments` handled every one. **No `find[id][$eq]`
delete has been seen yet** — that needs a carb entry deleted from Trio's
History screen (check 3).

**Trio's entries carry no `device`.** `glucose_readings.device` is nil for every
row, matching the plan's reading of `NightscoutAPI.swift`. The devicestatus
documents *do* carry `"device": "Trio"`.

**Bug found and fixed: the device name was never learned.** A Trio cycle posts
entries first and devicestatus a second later. `UploadCredential#saw_upload!`
throttles its write to once a minute, so the devicestatus call — the only one
that names the device — was thrown away, and `last_upload_device` stayed nil
forever. Fixed: learning a device is no longer throttled, only the timestamp
is. Test: `"a device named inside the throttle window is still learned"`.

**What a real Trio devicestatus contains**, beyond what the fixtures had:
`uploader.{isCharging,battery}`, `openaps.enacted.{insulinReq, COB,
current_target, id, threshold, units, IOB, bg, deliverAt, reason, eventualBG,
duration, manualBolusErrorString, reservoir}`. The `reason` string is the
loop's full working in prose. All of it is stored and served verbatim, which is
the point of keeping the whole document (§3.14).

**Not yet seen from Trio:** a `profile.json` POST (`basal_profiles` is still
empty — needs a basal-rate change, checks 6 and 8), a `find[id][$eq]` delete,
and any read (`find[carbs][$exists]`) — that needs "download" turned on.

**Trio (write door)**
- [x] **1.** Settings → Services → Nightscout: paste address + password, Connect. Expect one `Note` "Trio connected" treatment; Trio shows connected. Record the exact request Trio made (Puma log at `debug`).
      **Seen 2026-08-30.** Trio connected. Note: it also immediately backfilled its stored history (see above).
- [x] **2.** Turn Upload on. Within one loop cycle: `glucose_readings` gains rows keyed `sgv-<epoch>`; `on_board_samples` gains two rows per cycle; `device_status_documents` gains two rows per cycle; the loop light goes green; the Diary's today cell shows `% so far`.
      **Seen 2026-08-30.** Readings keyed `sgv-<epoch>`, two samples per cycle, ring buffer bounded at 2 rows, loop light green.
- [ ] **3.** Enter carbs in Trio → a `Carb Correction` treatment with `id`; delete it in Trio's History → `DELETE …?find[id][$eq]` removes the row.
- [x] **4.** Start and cancel an override → `Exercise` treatment, then `DELETE …?find[created_at][$eq]` + re-POST; one row with the new duration.
      **Seen 2026-08-30.** The `DELETE …find[created_at][$eq]` half is confirmed (six of them, all 200). The re-POST half not yet checked in isolation.
- [ ] **5.** Set a temporary target → `Temporary Target`; it is re-POSTed every cycle while enabled; still one row.
- [ ] **6.** Change a basal rate → `POST /profile.json` → `basal_profiles` gains a row with `document`; the day view's basal step follows.
- [ ] **7.** Turn "download" on in Trio → every minute `GET treatments.json?find[carbs][$exists]=…` answers our carbs; Trio shows no duplicates and logs no decode errors.
- [ ] **8.** Trio onboarding "import from Nightscout" against Diaberry → `GET /profile.json?count=1` parses (`_id`, `created_at`, `mills` present).
- [ ] **9.** Trio's own status screen after 12 minutes of airplane mode: our ring is red at 10, Trio catches up afterwards; our count of readings matches Trio's.
- [ ] **10.** *Give me a new password* → Trio's next upload fails until the new password is pasted; then resumes; no duplicate rows.

**Loop (write door)**
- [ ] **11.** Settings → Services → Nightscout: URL + secret → `GET /experiments/test` 200; Loop shows the service configured.
- [ ] **12.** First connect: batches of up to 1000 entries/treatments, 50 devicestatus, up to 400 profiles — no 413, no 429, every echo the same length; Loop's `RemoteDataServicesManager` logs no failed uploads.
- [ ] **13.** Add carbs, edit them (time and grams), delete them → POST (with `syncIdentifier`), `PUT` with our `_id`, `DELETE /treatments/<_id>` all 200; one row throughout.
- [ ] **14.** Enable, edit and cancel an override → POST with UUID `_id` (→ `identifier`), re-POST, `DELETE /treatments/<UUID>`.
- [ ] **15.** A temp basal running then finalised → one row, final duration.
- [ ] **16.** `loop.iob.iob`/`loop.cob.cob` land as samples; the on-board lane draws; `override.duration` (seconds) is relayed verbatim to followers.
- [ ] **17.** Loop therapy-settings import from Diaberry → `GET /profile/current` parses (`store.*.timezone` as `ETC/GMT±N` — record whether Loop accepts what it uploaded).

**Sidecar → Default switch**
- [ ] **18.** Start in Sidecar with a real Nightscout; switch to Default in Manage; point Trio at Diaberry; confirm *Waiting for your first upload…* → overlap sentence → the same bolus arriving via both doors is one row (`Treatment.count` before/after a sync); *Stop reading now* deletes the connection.

**Followers (read door)** — for each of Zukka (iPhone), Sweet Dreams (iPhone), Nightwatch (Android):
- [ ] **19.** Paste the address (and the password where a field is mandatory). Record every request the app makes (path, query, headers, `Accept`), whether it sent `api-secret`, `?token=`, or tried `/api/v2/authorization`.
- [ ] **20.** Glucose, delta, arrow and age appear within 5–15 minutes; IOB/COB where the app shows them; basal now; pump reservoir/battery; last loop time; temp target / override where shown; the profile's targets and units colour the app correctly (`status.json` `settings.units`/`thresholds`).
- [ ] **21.** The row on Profile flips to *Since <date>* after the first fetch.
- [ ] **22.** Turn the link off → the app stops updating on its next poll and shows its own stale state.
- [ ] **23.** Open the invite on a second phone after the first revealed it → *This invite has already been used.*; on the first phone after 16 minutes → *This invite ran out.*
- [ ] **24.** Record which apps **discard the `/b/<token>` path** and hit `/api/v1/*` at the root (401) — NightscoutKit-based followers (LoopFollow, LoopCaregiver) are expected to; this decides whether a host-based token is ever worth building.
- [ ] **25.** On the Tailscale install: the loop uploads fine; a follower off the tailnet cannot reach the address; *Add a person* shows the tailnet sentence.


Whatever any of these contradicts in §4 is fixed in the serializers or `Beacon::Query` and written down in `BEACON-DATA.md` first.

---

## How to record a finding

Under the ticked box, in the style of `NIGHTSCOUT-DATA.md`: the exact request
line, the exact response, and one sentence about what the phone did with it.
Where an observation contradicts SPEC §5.10–§5.12, write it here **first**, then
fix the code, then update SPEC.
