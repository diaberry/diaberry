# What Diaberry's own two doors actually do

Field-level reference for anyone — human or agent — working on the endpoint an
AID uploads to, or the address a follower reads. The mirror of
`NIGHTSCOUT-DATA.md`: that one records what a real Nightscout gave us, this one
records what real phones send us and what they do with what we answer.

`SPEC.md` §5.10–§5.12 is the contract Diaberry implements. **This document is
evidence.** Where the two disagree, this file is the observation and SPEC is the
intent — and the serializers or `Beacon::Query` get fixed, in that order.

## Status: not yet filled

Everything below is a checklist, not a finding. The doors are built and tested
against fixtures shaped from the two clients' source
(`nightscout/Trio` `dev` @ `9e841b1`, `LoopKit/NightscoutKit` `main` @ `4ec9fd1`),
but **no real phone has been pointed at them yet**. Nothing here should be
quoted as measured until the box beside it is ticked and the observation is
written under it.

Run this after Phase 4, on a public-HTTPS install first and a Tailscale install
second. Record what was sent, what we answered, and what the phone showed — the
way `NIGHTSCOUT-DATA.md` does, with real request lines from the Puma log at
`debug`.

## Known gaps in what has been verified

- **Cross-machine reachability is untested.** The read door has been exercised
  over a real TCP socket, but only from the same machine: this developer's
  macOS firewall blocks inbound connections to the Ruby binary, so a fetch from
  a second machine on the LAN never connects. Item 25 below is where that gets
  settled.
- **No client has ever spoken to these doors.** Every request shape here is
  derived from the two clients' source rather than observed. That is the whole
  reason this document exists.

**Trio (write door)**
- [ ] **1.** Settings → Services → Nightscout: paste address + password, Connect. Expect one `Note` "Trio connected" treatment; Trio shows connected. Record the exact request Trio made (Puma log at `debug`).
- [ ] **2.** Turn Upload on. Within one loop cycle: `glucose_readings` gains rows keyed `sgv-<epoch>`; `on_board_samples` gains two rows per cycle; `device_status_documents` gains two rows per cycle; the loop light goes green; the Diary's today cell shows `% so far`.
- [ ] **3.** Enter carbs in Trio → a `Carb Correction` treatment with `id`; delete it in Trio's History → `DELETE …?find[id][$eq]` removes the row.
- [ ] **4.** Start and cancel an override → `Exercise` treatment, then `DELETE …?find[created_at][$eq]` + re-POST; one row with the new duration.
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
