# What Diaberry's own two doors actually do

Field-level reference for anyone — human or agent — working on the endpoint an
AID uploads to, or the address a follower reads. The mirror of
`NIGHTSCOUT-DATA.md`: that one records what a real Nightscout gave us, this one
records what real phones send us and what they do with what we answer.

`SPEC.md` §5.10–§5.12 is the contract Diaberry implements. **This document is
evidence.** Where the two disagree, this file is the observation and SPEC is the
intent — and the serializers or `Beacon::Query` get fixed, in that order.

## Status: Trio verified 2026-08-30, Zukka verified 2026-09-11; Loop and AndroidAPS offered from 2026-09-12 on source re-reads, neither yet seen from a phone; other followers not yet

> **2026-09-12.** Loop is back on the wizard's cards. Not because a phone was
> pointed at this — none has — but because the whole path was re-read against
> Loop's current source (below, "Loop, re-read 2026-09-12") and nothing in it
> disagrees with the door, and because the first Loop users are onboarded
> one-to-one, in person: items 11–17 get ticked with them rather than before
> them. The one thing the re-read changed is copy: Loop has no upload switch.
> AndroidAPS followed the same day on the same terms, after its own re-read
> found and fixed the profile-read `ETag` bug ("AndroidAPS, re-read
> 2026-09-12"). Its setup sentence carries the three things to get right:
> no `https://` in the address, the password as *Nightscout access token*,
> *Connect to websockets* off.

> **2026-09-01.** Two things in the paragraphs below have been overtaken and are
> kept as the record rather than corrected in place: API v3 **is** served now,
> on the read door for followers (SPEC §5.15) and at the origin root for an AID
> that uploads (§5.16), and Zukka reads at the root through `?token=` (§5.14).
> AndroidAPS's whole write contract is built and tested from its source and has
> never been sent by a phone — items 26–32.

First real client: **Trio 0.8.4 on iOS**, over a Tailscale HTTPS name to a
development server (`tailscale serve` → `localhost:3200`). Everything below
with a ticked box was observed; everything else is still a checklist.

Loop has not been pointed at this. **Two follower apps have been tried, and
they fail in opposite ways.** GlucoseBar (macOS) now gets past authentication
and asks for **API v3**, which Diaberry does not serve. Zukka (iOS, built on
xDrip4iOS) discards the `/b/<token>` path entirely, asks **v1 at the origin
root** with no credential, and is locked out after ten 401s. Neither fix helps
the other app; both are small. See their two sections below — that is the
current state of the read door.

Run this after Phase 4, on a public-HTTPS install first and a Tailscale install
second. Record what was sent, what we answered, and what the phone showed — the
way `NIGHTSCOUT-DATA.md` does, with real request lines from the Puma log at
`debug`.

## Third round, 2026-09-10: "Trio says connected, and nothing ever arrives"

Reported against a server whose log was not to hand, so this round is code
and a reproduction rather than a Puma log. What was established:

- **Trio's connect check is a real write**: `POST /api/v1/treatments.json` with
  `{"eventType":"Note","enteredBy":"Trio","notes":"Trio connected"}` and the
  SHA-1 `api-secret` (`NightscoutAPI.swift`, `checkConnection`), and Trio
  calls it a success only on 2xx (`NetworkService.run`). So "connected" means
  the door accepted that password *at that moment*.
- **Trio uploads glucose only with two switches on**: `isUploadEnabled`
  (Allow Uploads) **and** `uploadGlucose` (Upload Glucose) -
  `NightscoutManager.uploadGlucose`'s guard. Status and treatments need only
  the first. With the second off the diary stays empty while the ring buffer
  fills. Our copy said "turn Upload on"; it now names both.
- **Three wizard paths killed the password after the connect check passed**,
  reproduced in integration tests and all fixed:
  1. Connect Trio on the connect step, then *"I already use Nightscout and
     want to try Diaberry alongside it"*. Account created in Sidecar, row left
     pending: 401 for ever.
  2. Connect Trio, then open the connect step in a second browser. A fresh
     session minted a new credential and **destroyed** the one Trio held.
  3. After either, the profile's switch to Default showed no password (a row
     existed) and left it pending; rotate left it pending too. Both still 401.
  The door now claims a pending credential meeting a Default account, the
  wizard discards it at a Sidecar switch, a row that has accepted an upload is
  never minted over, and `to_default!` and `rotate!` claim.
- **The setup screen said the wrong thing over it**: *"Trio has not sent us
  anything yet"* while the door was answering Trio 401 every five minutes.
  `upload_credentials.last_refused_at` now records a refused password and the
  screen says so, with a new password one press away.
- The straight path - Trio, connect, no history, account - **worked before and
  after**; the door code was unchanged since 2026-09-01.

**Not yet observed from a phone:** any of the above against a live Trio, and
whether Trio's own log shows `Upload of glucose failed` on a 401 (it should:
`uploadGlucose` throws `URLError(.badServerResponse)` outside 2xx). Check 36.

## Known gaps in what has been verified

- **Loop has not been tested at all.** Every Loop request shape in `SPEC.md`
  §5.10 is still derived from `NightscoutKit`'s source rather than observed.
- **No follower app has read from the read door.** Items 19–24.
- **AndroidAPS has not been tested at all.** The whole v3 write door (SPEC
  §5.16) is derived from `nightscout/AndroidAPS` at `master`, read 2026-08-31
  and re-verified 2026-09-01, and pinned by tests. Not one request in it has
  been made by a phone. Items 26-32.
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

## Second round, 2026-08-30 (Trio, plus a first follower app)

**`find[id][$eq]` confirmed.** Deleting a carb entry from Trio's History sent

```
DELETE /api/v1/treatments.json?find[id][$eq]=04F57AEA-6690-41F8-B1FD-26E7813F04B2  → 200
```

and the row went. That is the `json_extract(raw, '$.id')` path, which is a
different lookup from the `created_at` one and had never been exercised.

**Trio does NOT upload a profile when a basal rate changes.** A basal-rate
change was made and **no `POST /api/v1/profile` arrived at all** (`grep` over
the whole log: zero). `basal_profiles` still holds only the row the dev seed
wrote, with no `document`. So §5.10's expectation that a rate change produces a
profile upload is **not confirmed**, and the Therapy tab has still never seen a
real profile document. Open question: does Trio upload profiles only at connect,
only on an explicit save, or not at all in this version?

**A real follower app asks for two things we do not implement**, from
`/b/<token>`:

```
GET /b/<token>/api/v2/authorization/request/<token>   (twice, then again 17s later)
GET /socket.io/?transport=polling&b64=1&EIO=4          (~20 times in 20 seconds)
```

The first is Nightscout's modern auth handshake — the app treats the share
token as a Nightscout **access token**. The second is Nightscout's real-time
channel, which Diaberry has no equivalent of by decision.

**Both were answered with an HTML error page**, because the catch-alls were
scoped inside `api/v1` and never saw `api/v2` or a request at the root. Fixed:
`/b/<token>/*`, `/api/*` and `/socket.io` all answer
`404 {"status":404,"message":"Not Found"}` now, and the unimplemented paths do
not ask for a password first — a 401 would tell an app to keep trying
credentials at an address that will never work.

### GlucoseBar: the read door does not work, and here is exactly why

> **Corrected 2026-08-30.** This section and the next were first written up as
> "Zukka (iOS)". They are **GlucoseBar (macOS)**. Every one of the 29
> `/api/v2/authorization/request` calls in the log came from the Mac's tailnet
> address, GlucoseBar is a Mac app, and the error text quoted below is
> `Nightscout.swift:323` of `t1dtools/GlucoseBar` word for word. Zukka is a
> different client and behaves in the opposite way — see its own section below.


**GlucoseBar (macOS) cannot connect.** It reports "unable to connect/fetch due to
unknown issue". Uploads from Trio were working the whole time, so this is the
read door alone.

**In 78 requests GlucoseBar never once asked for `/api/v1/anything`.** The complete
list of what it tried:

| Requests | Path |
|---|---|
| 63 | `GET /socket.io/?transport=polling&b64=1&EIO=4` — **at the root**, not under `/b/<token>` |
| 15 | `GET /b/<token>/api/v2/authorization/request/<token>` |

That is the whole conversation. It never fell back to REST, never tried
`entries.json`, never sent `api-secret`.

**Two things follow, and they are the important findings of this whole
exercise:**

1. **The v2 authorization handshake is not optional for this app.** GlucoseBar
   treats the share token as a Nightscout **access token** and will not proceed
   until `/api/v2/authorization/request/<token>` answers. A 404 there ends the
   conversation. `SPEC.md` §5.11 lists `/api/v2` as out of scope; against a
   real follower app, that decision is what breaks it.
2. **GlucoseBar discards the path when building the socket URL.** It asked for
   `/socket.io/` at the origin root, not `/b/<token>/socket.io/`. This is the
   behaviour plan §4.1 predicted for NightscoutKit-based clients ("site path
   prefix is discarded"). It means a socket.io implementation could not be
   scoped per share the way the REST door is — the token is simply not in the
   URL.

Point 2 is the one with consequences beyond this app: **any follower that
strips the path cannot be served by `/b/<token>` at all**, for anything it
routes that way. That is check 24, and the answer is now evidence rather than
a guess.

### What Nightscout's own v2 handshake answers, read from its source

Not observed from a phone — read out of `cgm-remote-monitor` at `master` on
2026-08-30, because inventing a shape here would be guessing at the one thing
GlucoseBar waits for. `lib/authorization/endpoints.js`:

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

So the body is exactly five keys: `token`, `sub`, `permissionGroups`,
`iat`, `exp`. Four more facts that decide what Diaberry answers:

- **`permissionGroups` is a list of lists**, one per role. The roles are seeded
  in `lib/authorization/storage.js`: `admin` → `['*']`, `readable` →
  `['*:*:read']`, `careportal` → `['api:treatments:create']`, `denied` → `[]`.
- **`token` is a JWT**, signed for **8 hours** (`enclave.signJWT`, default
  lifetime `'8h'`), and `iat`/`exp` are that JWT's own claims, in **seconds**.
  The client sends it back as `Authorization: Bearer <jwt>` — that is the only
  thing `lib/api3/security.js` `authenticate()` looks at.
- **A token that resolves to nothing is `401`**, with the same body the write
  door already sends for a bad `api-secret`:
  `{"status":401,"message":"Unauthorized","description":"Invalid/Missing"}`.
- **A Nightscout access token is `<name>-<16+ hex>`** (`storage.findSubject`
  splits on `-` and rejects a last part shorter than 16). Diaberry's share
  tokens are 16 characters with no hyphen and its upload passwords are
  `xxxx-xxxx-xxxx`; **neither is that shape**, and whether any follower app
  validates the shape client-side before it asks is still unknown. GlucoseBar did
  not — it sent our token to the handshake unchanged.

### What Diaberry answers, as of this commit

Implemented on both doors; **not yet confirmed against a phone**, so item 19
stays unticked and this paragraph is intent until it is not.

```
GET /b/<share token>/api/v2/authorization/request/<anything>
→ 200 {"token":"<the share token>","sub":"<the share's name>",
       "permissionGroups":[["*:*:read"]],"iat":…,"exp":iat+8h}

GET /api/v2/authorization/request/<upload password>
→ 200 {"token":"<what was sent>","sub":"uploader",
       "permissionGroups":[["*"]],"iat":…,"exp":iat+8h}
→ 401 {"status":401,"message":"Unauthorized","description":"Invalid/Missing"}
```

Three places this deliberately differs from Nightscout, each for a reason:

- **`token` is not a JWT.** Diaberry has no second credential to mint and no
  key to sign one with; the address already *is* the credential (§5.11). So the
  token that came in comes back out, which is also what makes the `?token=`
  route worth trying next — an app that stores what the handshake returned and
  puts it in a query string then has a working token rather than a dead JWT.
- **The read door never says 401 here.** The path was already resolved through
  `Share.authenticate` before the action ran; the token in the trailing segment
  is whatever the app's settings screen collected, and §5.11 already ignores
  `api-secret`, `?token=` and `Authorization` rather than rejecting them, for
  exactly the same reason. A bad *path* is still 404, like every other refusal.
- **`exp` is eight hours from now** although nothing expires at that moment. It
  is what tells a client when to ask again, it costs one request per share per
  eight hours, and copying Nightscout's number is cheaper than explaining a
  different one to an app we cannot read the source of.

The token in the trailing path segment is moved into the query string by
`Beacon::TokenToQuery` before anything logs it, the same as the `/b/<token>`
prefix — otherwise the *upload password* would have been written into the
production log in full, which the `/api/v1` door has never done.

### GlucoseBar, second attempt: the handshake works, and it is an **API v3** client

**Observed 2026-08-30 20:37**, against the same Tailscale rig, with the
handshake implemented. This is the answer to the whole exercise.

The address was pasted into GlucoseBar and, for the first time, **it went past the
handshake and asked for data**:

```
20:37:28  GET /b/<token>/api/v2/authorization/request/<token>          → 200  (x2)
20:37:28  GET /b/<token>/api/v3/entries?sort$desc=date
            &fields=sgv,trend,direction,date,identifier&limit=288      → 404
20:37:28  GET /b/<token>/api/v3/devicestatus?sort$desc=created_at
            &limit=1&skip=0&fields=_all                                → 404
```

Five `api/v3/entries` and two `api/v3/devicestatus` in the following minutes,
each preceded by a fresh handshake. **It has never once asked for
`/api/v1/anything`,** before or after.

**So the handshake was necessary and is not sufficient.** What it unblocked was
not the v1 door: GlucoseBar is a **v3 client**, and `/api/v2/authorization/request`
is *v3's* authentication step (`lib/api3/security.js` takes the JWT that
handshake returns as `Authorization: Bearer`). The v1 read door it was built
against is not an API this app speaks at all.

Three further facts from the same log, each of which matters:

- **GlucoseBar keeps the `/b/<token>` path for v3.** `…/b/<token>/api/v3/entries`,
  not `/api/v3/entries` at the root. So the path-as-credential design holds for
  everything except socket.io, and check 24's worry does not apply here.
- **The refusal path is confirmed.** At 20:32, before the address was replaced,
  GlucoseBar was still holding the *previous* session's token; the handshake
  answered `404` and it went no further. A dead share reads as a dead address,
  which is what §5.11 intends.
- **`/socket.io/` polling never stops**, roughly every 30 seconds at the origin
  root, and did not stop when the handshake started succeeding. It appears to
  be an independent always-on attempt rather than a gate.

**What v3 needed**, from these two request lines alone: a different
envelope (`{status, result}`), `sort$desc` / `limit` / `skip` / `fields`
(including `fields=_all`), and `identifier` where v1 says `_id`. That is a
different API, not a variation on the one that existed — it was a decision, not
a patch, and it has since been built (SPEC §5.15, §5.16).

**Also fixed while here:** the *bare* address `/b/<token>`, which is what a
person taps when they are sent one, had no route at all and rendered the
framework's HTML error page — the one thing §5.11 says never to do. It answers
`404 {"status":404,"message":"Not Found"}` now, and neither it nor any other
refusal counts as a fetch any more: only a response we actually served moves a
share to *Since <date>*.

### Zukka: the other shape of follower — v1, at the root, with no credential

**Observed 2026-08-30 20:58**, iPhone (`alfred`) on the tailnet, address pasted
as `https://<host>/b/<token>`. It is the exact opposite of GlucoseBar in every
dimension, and between them they define the two shapes a follower can take.

```
20:58:51  GET /api/v1/status.json                                      → 401
20:58:51  GET /api/v1/entries/sgv.json?count=1                         → 401
20:58:51  GET /api/v1/devicestatus                                     → 401
20:58:51  GET /api/v1/profile                                          → 401
20:58:51  GET /api/v1/treatments?find[created_at][$gte]=2026-08-29T…   → 401
20:59:13  GET /api/v1/experiments/test                                 → 401
20:59:11  … → 429 Too Many Requests
```

**Everything at the origin root.** The `/b/<token>` prefix is gone. Twenty-eight
requests, every one `401`, and on the tenth failure inside a minute
`Beacon::FailureCounter` locked the address — so what the app showed its user
was *"too many requests"*, not *"unauthorized"*. That is the counter doing its
job, and it is also a worse sentence for someone trying to set the thing up.

**No credential of any kind arrived.** The parsed parameters were `{"count" =>
"1"}` and the `find[…]` filters — no `?token=`, no `?secret=`, and nothing that
`UploadCredential.authenticate` would look at.

**Why, from the source.** Zukka is built on `johandegraeve/xdripswift`
(xDrip4iOS). `Endpoint+Nightscout.swift` builds every request from **host and
scheme only**, with the path as a constant:

```swift
static func getEndpointForLatestNSEntries(hostAndScheme: String, count: Int,
                                          minimumTimeStamp: Date, token: String?) -> Endpoint? {
    let (host, scheme) = EndPointScheme.getHostAndScheme(hostAndScheme: hostAndScheme)
    …
    if let token = token { queryItems.append(URLQueryItem(name: "token", value: token)) }
    return Endpoint(host: host, scheme: scheme, path: "/api/v1/entries/sgv.json", …)
}
```

So **`/b/<token>` can never reach this client** — the path is discarded before
the URL is built. That is check 24, answered from source rather than inferred.

And `NightscoutSyncManager.swift` shows the only two credentials it will ever
offer, both of them Nightscout's own:

```swift
if let apiKey = UserDefaults.standard.nightscoutAPIKey {
    request.addValue(apiKey.sha1(), forHTTPHeaderField: "API-SECRET")
}
if let token = UserDefaults.standard.nightscoutToken {
    request.url = URL(string: url.absoluteString + "\(sep)token=\(token)")
}
```

**The consequence, and it is the design answer for this whole area.** Every
path Zukka asked for — `status.json`, `entries/sgv.json?count=`,
`treatments?find[created_at][$gte]=`, `devicestatus`, `profile`,
`experiments/test` — is **already implemented and already correct** on the read
door. Nothing about the data is missing. The only thing missing is a way to
know *which share is asking* when the token is not in the path.

`?token=<share token>` at the origin root is that way. It is Nightscout's own
scheme, it is one of exactly two things this client can send, and it costs no
new stored digest — the share token is already looked up by digest. That is
option (b) of the three the plan listed, and it is now the one with evidence
behind it.

**Confirmed on the phone, 2026-09-11.** Zukka reads glucose from the root door.
No server log was to hand, so the request lines are not recorded; what was
recorded is the setup that failed and the one that worked, and that is the
finding:

- **Address:** Zukka keeps only the scheme and host. The `/b/<token>` path is
  removed at the moment the URL is saved
  (`SettingsViewNightscoutSettingsViewModel.swift`: *"make a clean URL with just
  the scheme and host"*), so `https://<host>/b/<token>` and `https://<host>` are
  the same setting.
- **Password in the API_SECRET box: fails.** Zukka sends `sha1(API_SECRET)` in
  the header, and a share token is only ever matched in the clear (§5.14), so
  the key can never match there. This is what the first attempt today did, and
  it is what our own invite page suggests — *"Often called the API secret, the
  token, or the URI secret"* — which for this app is the one wrong box out of
  three.
- **Password in the Token box: works.** Zukka appends `?token=<share token>` to
  every request, which is the root door's own scheme. Glucose arrived; the rest
  of item 20 is still to check.
- **One-paste shape exists.** The same URL handler pulls a `token` query
  parameter out of a pasted address and fills the Token box with it, so
  `https://<host>/?token=<share token>` would set both fields in one paste. Not
  offered by the invite page as of this writing; GlucoseBar and nightguard need
  the token in the path, so it would be a second address, not a replacement.

**Full run on the dev rig, 2026-09-11 13:24–14:02** (`bin/rails server`,
`tailscale serve` → `https://<host>.ts.net`, Puma log at `debug`). Trio 0.8.4
uploading in Default mode, Zukka on a second phone, both on the tailnet.

```
13:24:48  wizard mints the upload password; Trio claims it
13:30:42  POST /api/v1/devicestatus.json                                 → 200   (two per cycle, every cycle)
13:38:12  POST /shares  (a device share for Zukka)
13:39:27  GET /api/v1/{devicestatus,profile,treatments}?token=<typo>     → 401 ×3
13:39:42  GET /api/v1/{devicestatus,profile,treatments}?token=<share>    → 200 ×3
13:39:58  DELETE /shares/26  (by hand, to see what happens)
13:41:52  GET /api/v1/{devicestatus,profile,treatments}?token=<deleted>  → 401   (every poll from here)
13:49:49  new share; Zukka still holding the old token                   → 401
13:50:10  GET /api/v1/devicestatus?token=<new share>                     → 200
13:50:14  GET /api/v1/status.json   (no credential, see below)           → 401
```

What it settles:

- **Items 20 and 21, ticked for Zukka.** IOB, COB, pump battery and uploader
  battery appeared on the phone from the first successful poll. The eight
  documents in the ring buffer at 14:02 were pulled and run through Zukka's own
  `NightscoutDeviceStatusResponse` decoder (compiled from source): every field
  decodes — `suggested.IOB` −0.284, `COB` 0, `pump.battery.percent` 100,
  `uploader.battery` 20. The share row read *Since 11 Sep 2026* after the
  first 200 (`first_fetched_at` 11:50:10 UTC).
- **Item 22, observed from the server side.** A deleted share is refused on
  the app's very next poll, ~2 minutes later; nothing is cached on our side.
  What Zukka's screen did afterwards was not recorded — it keeps showing the
  last numbers it fetched, and hides IOB/COB/battery once the newest document
  it holds is older than **17 minutes** (`ConstantsHomeView.loopShowNoDataAfterMinutes`).
- **Zukka fetches status only when it syncs**, not on a timer of its own: one
  fetch at 13:50:10 and none in the following twelve minutes with the phone
  idle. Its home screen shows the *reading's* age, not the loop's — so
  "glucose fine, minutes ticking, no IOB" is what a stale or absent
  devicestatus looks like from the phone, and is the picture reported against
  the hosted server on 09-10/11 while Trio's loop was switched off. No log
  from that server was kept, so that is the best-supported reading, not a
  measurement.
- **Zukka probes `/api/v1/status.json` with no credential**, once a minute
  while its Nightscout settings screen is open
  (`FollowerServiceStatusMonitor.swift`, `Timer … 60`). Nightscout answers
  that path publicly; Diaberry answers `401`, Zukka decodes that as
  *fetch error* in its service-status line, and **each probe costs the
  address one of its ten strikes a minute** (`refuse` → `FailureCounter.hit!`,
  regardless of whether a credential was offered). One a minute cannot lock
  anything on its own; combined with a stale token it is three of the ten.
  Whether to answer an anonymous `status.json` the way Nightscout does is a
  decision, not a bug.
- **The lockout is per address, and a household is one address.** Trio and
  Zukka were two tailnet IPs here; behind a home router at a hosted install
  they would be one, and ten follower refusals in a minute would answer the
  AID's uploads `429` too. Not observed — the two phones had different
  addresses — but it follows from `refuse_a_flood` keying on `remote_ip`.
- **A second follower read share 25 over v3 at 13:33–13:36**: the
  `/b/<token>/api/v2/authorization/request` handshake followed by
  `/b/<token>/api/v3/{entries,devicestatus}` with `fields=` and
  `sort$desc=`, all `200` — the GlucoseBar pattern from 08-30, served end to
  end this time. Which app it was is not recorded.

### The three follower apps, read in full

Read from source on 2026-08-30/31, at `master`: `johandegraeve/xdripswift`
(what Zukka is built on), `t1dtools/GlucoseBar`, `nightscout/nightguard`.
**nightguard is iOS and watchOS, not Android** — 166 Swift files, no Kotlin.

| | **Zukka** (xDrip4iOS) | **GlucoseBar** (macOS) | **nightguard** (iOS/watchOS) |
|---|---|---|---|
| the `/b/<token>` path | **discards it** — `Endpoint(host:scheme:path:)` with the path a constant | keeps it | keeps it (`appendPathComponent` onto the configured URL) |
| API version | v1 only | v3 only | v3, **falls back to v1** on 404/405/401 |
| authentication | `API-SECRET: sha1(secret)` or `?token=` | v2 handshake → `Authorization: Bearer` | v2 handshake → Bearer; legacy `API-SECRET: <raw token>` or `?token=` |
| socket.io | not seen | polls constantly, but `fetch()` returns early only *if* the socket connected — HTTP is the working path | not seen |
| what it needed from us | `?token=` at the root (§5.14) | `/api/v3/entries` under `/b/<token>` (§5.15) | nothing — its v1 fallback already fits the read door |

Three details from those sources that each changed what got built:

- **nightguard treats `401` on `/api/v3/version` as a hard failure**, and only
  `404`/`405` as *use v1 instead*. So v3 is served **under `/b/<token>` only**
  and the origin root still answers `404` there — answering the probe at the
  root would take away the fallback that makes nightguard work at all.
- **`units` on an entry outranks `settings.units` from `status.json`** in
  `NightscoutService.swift`'s `units(from:)`. Emitting it on a v3 entry would
  show mg/dL to someone who reads mmol/L, so v3 entries carry no `units`.
- **GlucoseBar's `Test Connection` can report failure while the server answers
  perfectly.** `authenticate()` guards on an `isAuthenticating` flag that is
  never lowered on an early return or on any response over 299 — so one failed
  attempt jams every later one until the app restarts, and the button builds a
  fresh provider whose initialiser races the check it then performs. The log
  shows the handshake returning `200` and the app going on to fetch entries at
  the same time as its UI reported a credential problem. Not ours to fix; worth
  knowing before reading its UI as evidence.

### What Diaberry answers now

Built 2026-08-31 from those three sources, **none of it yet confirmed against a
phone** — items 19–25 stay unticked.

```
GET /b/<token>/api/v3/{version,entries,treatments,devicestatus}   → 200 {status, result}
GET /api/v1/*?token=<share token>                                 → 200, read only
GET /api/v1/* with API-SECRET: <raw share token>                  → 200, read only
POST/PUT/DELETE /api/v1/* with a share token                      → 401
GET /api/v3/* at the origin root                                  → 404, on purpose
```

**Not yet seen from Trio:** any read (`find[carbs][$exists]`) — that needs
"download" turned on — and a profile upload.

**Trio (write door)**
- [x] **1.** Settings → Services → Nightscout: paste address + password, Connect. Expect one `Note` "Trio connected" treatment; Trio shows connected. Record the exact request Trio made (Puma log at `debug`).
      **Seen 2026-08-30.** Trio connected. Note: it also immediately backfilled its stored history (see above).
- [x] **2.** Turn Upload on. Within one loop cycle: `glucose_readings` gains rows keyed `sgv-<epoch>`; `on_board_samples` gains two rows per cycle; `device_status_documents` gains two rows per cycle; the loop light goes green; the Diary's today cell shows `% so far`.
      **Seen 2026-08-30.** Readings keyed `sgv-<epoch>`, two samples per cycle, ring buffer bounded at 2 rows, loop light green.
- [x] **3.** Enter carbs in Trio → a `Carb Correction` treatment with `id`; delete it in Trio's History → `DELETE …?find[id][$eq]` removes the row.
      **Seen 2026-08-30.** Confirmed, 200, row gone.
- [x] **4.** Start and cancel an override → `Exercise` treatment, then `DELETE …?find[created_at][$eq]` + re-POST; one row with the new duration.
      **Seen 2026-08-30.** The `DELETE …find[created_at][$eq]` half is confirmed (six of them, all 200). The re-POST half not yet checked in isolation.
- [ ] **5.** Set a temporary target → `Temporary Target`; still one row. **Corrected 2026-09-02 from source:** Trio does *not* re-POST it every cycle — uploads happen on change. A cancel is a **second document with the same `created_at` and the elapsed duration, and no DELETE**, so the two share `tr-<ms>-temporary-target` and the upsert leaves one row with the shorter duration. Also record whether `targetTop`/`targetBottom` arrive in mg/dL: Trio compares targets in mg/dL internally, but a value under 30 would be a unit slip and the mapper converts it defensively (SPEC §5.6).
- [ ] **6.** Change a basal rate → `POST /profile.json` → `basal_profiles` gains a row with `document`; the day view's basal step follows.
      **Tried 2026-08-30 and did NOT happen** — no profile POST arrived at all. See "Second round" above.
- [ ] **7.** Turn "download" on in Trio → every minute `GET treatments.json?find[carbs][$exists]=…` answers our carbs; Trio shows no duplicates and logs no decode errors.
- [ ] **8.** Trio onboarding "import from Nightscout" against Diaberry → `GET /profile.json?count=1` parses (`_id`, `created_at`, `mills` present).
- [ ] **9.** Trio's own status screen after 12 minutes of airplane mode: our ring is red at 10, Trio catches up afterwards; our count of readings matches Trio's.
- [ ] **10.** *Give me a new password* → Trio's next upload fails until the new password is pasted; then resumes; no duplicate rows.

## 🐛 The one thing this session broke, and how it was caught

**Serving a share at the origin root (§5.14) tightened the write door on every
AID, and the 121st upload in a minute was refused.**

The share rate limit was gated on *"a share token was offered"*, and
`offered_share_token` reads the same `api-secret` header **an AID sends its
password in**. So every Trio and Loop request looked like a follower offering a
token, and the door's 300-a-minute became a follower's 120. Trio's first
connect sends its whole stored history in seconds; it would have been cut off
part way through, with a `429` and no explanation.

The limit is gated on the share the request actually **authenticated as** now,
not on what was offered. `authenticate!` is declared first, so the answer is
already settled by the time the limit runs.

Caught by writing the test before believing the answer.
`test/integration/beacon/client_compatibility_test.rb` now runs one test per
real client, each making that client's own requests, so the next thing wired up
has to leave the last one working.

**`users.aid_app` is display copy.** Nothing in either door or in
`Nightscout::Mapper` branches on it — they classify from the document in front
of them. Choosing Trio or Loop in the app changes labels and blurbs and nothing
about what is accepted, which is why the two cannot break each other: there is
no switch to get wrong.

## Loop, read from source 2026-08-31

`LoopKit/Loop` delegates every Nightscout request to **`LoopKit/NightscoutKit`**
(`Sources/NightscoutKit/NightscoutClient.swift` and `Models/`), read whole and
checked against the write door. **Loop has still never been pointed at
Diaberry** — items 11–17 stay unticked and everything here is source, not
traffic. Two gaps were found and closed.

### Every endpoint NightscoutKit knows

| Path | Verb | Diaberry |
|---|---|---|
| `/api/v1/experiments/test` | GET | ✅ — `checkAuth` needs only a `200`, and `401` means unauthorized to it |
| `/api/v1/entries` | POST | ✅ |
| `/api/v1/entries` | GET | ✅ — `find[dateString][$gte]`/`$lte` + `count`, both parsed |
| `/api/v1/treatments` | POST, **PUT**, GET | ✅ — PUT is one request per edited treatment, not a batch |
| `/api/v1/treatments/<id>` | DELETE | ✅ — both `deleteTreatmentsById` and `deleteTreatmentsByObjectId` build this same path |
| `/api/v1/devicestatus` | POST, GET | ✅ |
| `/api/v1/profile` | POST, PUT | ✅ — `updateProfile` puts the document with `_id` set |
| `/api/v1/profile/current` | GET | ✅ |
| **`/api/v1/profiles`** | GET | **was 404 — now served** (below) |
| `/api/v2/notifications/loop` | POST | 404, **by decision** (below) |

**The POST contract is confirmed, exactly as SPEC §5.10 states it.** `postToNS`
refuses anything that is not an array of dictionaries *of the same length as
what it sent*, and reads `_id` from each; a missing `_id` is tolerated and
stored as `"NA"` rather than failing. Our echo satisfies both halves.

**Auth** is `apiSecret.sha1` in an `api-secret` header, on every call.

### The nine event types Loop uploads

`Models/Treatments/NightscoutTreatment.swift`, `enum TreatmentType`:

| Loop `eventType` | `Nightscout::Mapper` kind |
|---|---|
| `Correction Bolus` | `smb` when carb-free and ≤3 U (Loop's `enteredBy` matches the automated-uploader pattern), else `bolus` |
| `Meal Bolus` | `bolus` |
| `Carb Correction` | `carbs` |
| `Temp Basal` | `temp_basal`, automatic |
| `Note` | `note` |
| `Temporary Override` | `other` |
| `BG Check` | `other` |
| `Sensor Start` | `sensor_start` |
| `Site Change` | `site_change` |

**Nothing is dropped.** An `other` treatment is stored with its `raw` document
whole, its `eventType` as the label and a stable `source_uid`, and is handed
back to a follower verbatim — the ones that land there are simply not drawn as
their own thing on the diary. Two of the four listed above have since become
kinds of their own (SPEC §5.6): a sensor start and a site change are read by the
kit rules, and the row is otherwise unchanged — same key, same `raw`, same echo. Trio's overrides arrive as `Exercise` and land in
`other` too, so this is the same treatment for both loops, not a Loop-shaped
hole.

### 🐛 Fixed: Loop's basal IOB was thrown away

`Models/IOBStatus.swift` sends `iob` **and `basaliob`** (and no `bolusiob`).
`Mapper#on_board_sample` read `basaliob` only from the `openaps` block, so for a
Loop user the column was always nil — including in the export, where "take your
data with you" is the promise (DECISIONS 7).

It now reads `basaliob` from whichever block carried it. **`bolus_iob` is still
nil for Loop and is not derived from `iob - basaliob`**: these are the loop's
own numbers, and computing the missing half locally is the regression
`AGENTS.md` names. Test: `"Loop's own basal IOB is taken where it sends one"`.

### 🐛 Fixed: `/api/v1/profiles` was a 404

`NightscoutClient.fetchProfiles` reads from the **plural** path — with
`find[startDate][$gte]`/`$lte` and `count` — where `uploadProfile` writes to the
singular one. Diaberry served only the singular, so a Loop asking for its
profile history got a 404. Both doors serve both spellings of the one
collection now; `Beacon::Query` already understood the `startDate` window.

This matters beyond Loop: **LoopFollow and LoopCaregiver are built on the same
kit**, so a follower would have hit it too.

### `/api/v2/notifications/loop` stays a 404, on purpose

`postNotification` is how Loop asks Nightscout to **relay a remote command** to
another device — `startOverride`, `cancelOverride`, `deliverBolus`,
`deliverCarbs` all post through it. Diaberry relays nothing and initiates
nothing (SPEC §14, Law 4), so this is a stated non-goal rather than a gap. It
answers a JSON `404` like every other path we do not implement, which is what
tells the app the feature is absent rather than broken.

### What the entry and devicestatus documents carry

- **`GlucoseEntry`**: `sgv`, `date`, `dateString`, `direction`, `device`,
  `type`, `_id`, plus `mbg`, `trend`, `trendRate`, `isCalibration`,
  `condition`. An `mbg` fingerstick has no `sgv`, so it is **echoed but not
  stored as a reading** — §5.10's rule, and correct.
- **`DeviceStatus`**: `loop`, `override`, `pump`, `uploader`, `radioAdapter`,
  `created_at`, `device`, `_id`, `identifier`. Stored whole in the ring buffer,
  so `override.duration` reaches a follower verbatim without us understanding
  it.
- **`LoopStatus`** nests `iob`, `cob`, `enacted`, `predicted`,
  `automaticDoseRecommendation`, `recommendedBolus`, `failureReason` — the two
  `Mapper#on_board_sample` needs are `loop.iob.iob` and `loop.cob.cob`, both
  present.

### Still not measured

No request in this section was sent by a real Loop. Batch sizes, the first
connect, and how Loop behaves when an upload is refused are all still
inference — items 11–17 below.

**Loop (write door)**
- [ ] **11.** Settings → Services → Nightscout: URL + secret → `GET /experiments/test` 200; Loop shows the service configured.
- [ ] **12.** First connect: batches of up to 1000 entries/treatments, 50 devicestatus, up to 400 profiles — no 413, no 429, every echo the same length; Loop's `RemoteDataServicesManager` logs no failed uploads.
- [ ] **13.** Add carbs, edit them (time and grams), delete them → POST (with `syncIdentifier`), `PUT` with our `_id`, `DELETE /treatments/<_id>` all 200; one row throughout.
- [ ] **14.** Enable, edit and cancel an override → POST with UUID `_id` (→ `identifier`), re-POST, `DELETE /treatments/<UUID>`.
- [ ] **15.** A temp basal running then finalised → one row, final duration.
- [ ] **16.** `loop.iob.iob`/`loop.cob.cob` land as samples; the on-board lane draws; `override.duration` (seconds) is relayed verbatim to followers.
- [ ] **17.** Loop therapy-settings import from Diaberry → `GET /profile/current` parses (`store.*.timezone` as `ETC/GMT±N` — record whether Loop accepts what it uploaded).

## Loop, re-read 2026-09-12

The 08-31 reading above was checked again against the trees Loop `dev` builds
from today: `LoopKit/NightscoutKit` @ `main` 4ec9fd1 (2026-06-26) and
`LoopKit/NightscoutService` @ `dev` 8cd05a3 (2026-09-05). Still source, not
traffic. Everything in the endpoint table holds. What is new or sharper:

- **Loop has no upload switch.** The service's only screen is *Nightscout
  Login*: `Site URL`, `API Secret`, `Login` (`CredentialsView.swift`). `Login`
  runs `checkAuth` (`GET /api/v1/experiments/test`, needs a 200), and from
  then on every upload path runs with no further setting. The status screen
  shows URL, Status (*OK*), One-Time Password and Logout — nothing else. The
  wizard's *"then turn Upload on"* was wrong and now says *press Login*; the
  setup screen's `no-source` sentence reads the same table.
- **The secret is always `SHA1_hex(secret)` in `api-secret`**, on GET, POST,
  PUT and DELETE alike (`callNS`). `Beacon::Secret` keeps that form. The path
  the user pastes is **dropped**: `url(with:)` rebuilds every request from
  scheme, host and port only, so a Diaberry that is not at the origin root
  would never be reached. Ours is.
- **A write must answer exactly 200.** `callNS` treats any other status,
  201 included, as failure; a POST also needs a JSON array of the same length
  with `_id` strings (`postToNS`), a PUT or DELETE an empty body or valid
  JSON. `render_json` answers 200 with an echo on all three.
- **Doses are always POSTed, never PUT.** `DoseEntry.treatment` leaves `_id`
  out on purpose (the comment says so), so a temp basal that is superseded or
  finalised is re-POSTed with the same `syncIdentifier`; only carbs are PUT,
  and only with the `_id` we echoed (`ObjectIdCache`). Deletes of carbs and
  doses go to `DELETE /api/v1/treatments/<our _id>`; deletes of overrides to
  `DELETE /api/v1/treatments/<UUID>`, the UUID being the `_id` Loop set
  itself. `source_uid` and `delete_treatment_by_id` handle both.
- **Every bolus is `Correction Bolus`**, with `automatic: true|false`,
  `type: normal|square`, `insulin`, `programmed`, `duration` (min) and
  `insulinType`; `Meal Bolus` exists in the kit and is never produced. The
  mapper reads `automatic` (`classify`), so an automatic bolus is an `smb`
  whatever its size and a hand-given 2 U is a `bolus`; the ≤3 U rule is the
  fallback for a document with no flag.

  🐛 **Fixed while re-reading:** it was not. `automatic: false` was read as
  "no flag", and the micro-bolus rule then filed every hand-given Loop bolus
  of 3 U or less as an SMB — a Loop user's own corrections would have joined
  the loop's total on the diary. A stated no now beats the size rule; Trio,
  which sends neither key, is unaffected. Test: *"a small bolus a Loop user
  gave, flagged manual, stays a bolus"*.
- **A reading carries `sgv` as a float** (`112.0`), `date` in epoch
  milliseconds as a float, `dateString`, `device` (the CGM's
  "manufacturer model name" or `loop://<phone>`), `type: "sgv"`, and `trend`
  + `direction` when known; a fingerstick is `type: "mbg"` with `mbg` and no
  `sgv`, echoed and not stored.
- **Current Loop sends `loop.iob.iob` and no `basaliob`** —
  `StoredDosingDecision.loopStatusIOB` builds `IOBStatus(timestamp:, iob:)`
  only. The 08-31 `basaliob` fix stands for a Loop that does send it and costs
  nothing for one that does not; `basal_iob` will be nil for these users,
  which is the loop's own number being absent rather than ours being wrong.
- **A devicestatus is uploaded per dosing decision whose reason is
  `updateRemoteRecommendation`, `normalBolus`, `simpleBolus` or `watchBolus`**,
  each carrying the last `loop` decision's `enacted` and `failureReason`
  (`uploadDosingDecisionData`); the `loop` decision alone uploads nothing.
  Loop refreshes its remote recommendation after every cycle, so the cadence is
  still one per cycle — but if a phone shows a green light and no samples, this
  is the first place to look.
- **Batch limits are per collection**: 1000 readings, 1000 doses, 1000 carbs,
  1000 pump events, 50 devicestatus (each up to 20 KB), 400 settings profiles
  (each up to 2.5 KB). One request per batch, well inside the uploader budget.
- **Sensor starts** come from CGM events as `Sensor Start` with
  `notes: "SensorID: …"`; **site changes** from pump events (`infusionSet`,
  `pump`) as `Site Change`; pump alarms as `Note`. All `enteredBy:
  loop://<phone>`. The kit rules read the first two.
- **Overrides**: `_id` = `syncIdentifier` UUID, `enteredBy: "Loop"` or
  `"Loop (via remote command)"` (then also `remoteAddress`), `reason` =
  `"<symbol> <preset name>"`, `"Custom Override"`, `"Workout"` or
  `"Pre-Meal"` in the kit — but only `scheduleOverride` changes are recorded
  into the history that uploads (`LoopDataManager.swift`,
  `overrideHistory.recordOverride`); the pre-meal override is a separate
  setting and never reaches it, so the 09-02 table stands: Pre-Meal is not
  uploaded, and Workout is a preset in Loop 3. `duration` in minutes when
  finite, `durationType: "indefinite"` otherwise, never both.
  An edit or early end is `DELETE /treatments/<UUID>` then a re-POST.
- **Remote commands** (`/api/v2/notifications/loop`, and the APNS push that
  LoopCaregiver sends) stay out (§14). A follower reads Loop's data through the
  read door unchanged; a caregiver app cannot bolus through Diaberry.

**Pinned, 2026-09-12:** *"Loop's first day, request by request, in
NightscoutKit's own shapes"* in `client_compatibility_test.rb` replays the
above end to end - `checkAuth` and a wrong secret, a float-valued entry batch
with an `mbg` in it, the nine treatment shapes in one POST, a temp basal
re-POSTed short, the carb PUT and DELETE by our `_id`, the override DELETE by
its UUID and re-POST, a `StoredDosingDecision`-shaped devicestatus relayed
verbatim, and the profile POST, PUT, `profile/current` and `profiles?find[startDate]`
reads. Every request the phone will make on day one has a test making it.

## AndroidAPS, read from source 2026-08-31, built 2026-09-01

`nightscout/AndroidAPS` at `master`, `core/nssdk` and `plugins/sync` read in
full on 08-31, and every claim below re-verified against the same tree on
09-01 before the code was written. **Diaberry now answers the whole NSClientV3
contract** (SPEC §5.16). AAPS speaks a protocol Diaberry did not implement, and
it has **two of them, neither of which is the v1 REST door** — the one that is
REST is now built; the one that is socket.io is not and will not be.

**AndroidAPS has still never been pointed at Diaberry.** Everything in this
section is source, not traffic — the same standing as the Loop section above.
Items 26–32 below are what would change that. They do not gate anything: the
onboarding card has been offered since 2026-09-12 (`Onboarding::UNVERIFIED_APPS`
is empty; SPEC §8.1 item 5), because the first AndroidAPS users are onboarded
one-to-one, in person, and that sitting is the phone test.

### Its two sync plugins, and what each one speaks

**`nsclientV3`** — `core/nssdk/networking/NightscoutRemoteService.kt` is the
whole contract, and it is **API v3 end to end, writes included**:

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

**`nsclient`** (the legacy plugin) — **socket.io only**.
`services/NSClientService.kt` opens `IO.socket(nsURL)` and writes with
`emit("authorize")`, `emit("dbAdd")`, `emit("dbUpdate")`. It never makes a REST
write at all. So the old plugin is **not** a cheaper way in; it is the
expensive socket.io option, and worse, because the uploads ride the socket too.

### What Diaberry answers now, none of it yet confirmed against a phone

| What AAPS does | Where it is in its source | Diaberry |
|---|---|---|
| `Authorization: Bearer <token>` on every request; first one **empty**, expects 401, then `GET /api/v2/authorization/request/{token}` and reads `token` off the answer | `NSAuthInterceptor.kt`, `NightscoutAuthRefreshService.kt` | ✅ — the handshake built for GlucoseBar (§5.13) hands the pasted credential straight back, so the Bearer *is* the raw upload password; `Beacon::UploaderCredential` takes it, and the handshake forgets the 401 it just caused so the dance cannot lock an address out |
| `GET v3/status` → `apiPermissions` on six collections | `NSAndroidClientImpl.kt`, `ApiPermissions.isFull()` | ✅ — all six `"crud"`, every field non-null, `version` `"15.0.3"` |
| `GET v3/lastModified` | same | ✅ — `MAX(updated_at)` per table in ms, `0` for an empty one |
| `POST v3/{entries,treatments,devicestatus,profile}`, one document per request | `DataSyncSelectorV3.kt` | ✅ — **bare** answer, `201` new / `200` + `isDeduplication`, `identifier` always present |
| `PATCH`/`DELETE v3/{entries,treatments}/{identifier}` | `NSAndroidClientImpl.updateTreatment` | ✅ — `200 {}` found, `404` not; it treats both as success |
| `GET v3/entries?sort$desc=date&date$gt=&limit=`, `GET v3/treatments?sort=created_at&created_at$gt=` | `NightscoutRemoteService.kt` | ✅ — `Beacon::Query.parse_v3` already spoke this |
| `GET v3/{entries,treatments,devicestatus,profile}/history/{from}` + `ETag` | same | ✅ — `updated_at > from`, oldest touch first, `ETag: W/"<ms>"` |
| `GET v3/food` | same | ✅ — `{status: 200, result: []}`; the permission is claimed and the collection is empty |
| `POST v3/food` | `DataSyncSelectorV3.kt` — **commented out**, `// NSCv3 doesn't support food update` | ✅ — never sent by master, and answered anyway: an identifier back and the document dropped. A `404` here is the one refusal AAPS retries for ever, and withholding the permission instead turns the **whole** sync off, because `isFull()` checks all six together |
| settings of any kind | — | ❌ and never sent: no settings endpoint exists in the Retrofit interface at all |
| WebSockets (`NsClient3UseWs`, **default true**) | `BooleanKey.kt:101`, `NSClientV3Plugin.kt` | ❌ by decision (SPEC §14). **Setup copy must tell the user to turn it off**; with it off, `runLoop` polls over REST every 5 minutes (1 minute when the last BG is stale) |
| the legacy `NSClient` plugin | `NSClientService.kt` | ❌ — socket.io only, `emit("dbAdd")`, no REST write anywhere in it. Not a cheaper path in; the expensive one |

**The routing question is answered, deliberately rather than by accident.** v3
is served at the origin root now, and `GET /api/v3/version` is the one route
that is not: nightguard probes it and reads the 404 as *use v1 instead*, which
is the fallback that makes it work at the root (§5.14). AAPS never asks for
`version` — it reads the version off `status` — so the two reconcile. Three
tests pin the 404, one of them in this file's companion,
`client_compatibility_test.rb`.

**`Nightscout::Mapper` took AAPS unchanged**, as expected: `treatment` reads
`created_at || timestamp || date`, `classify` knows `isSMB`, the `SMB` event and
`AUTOMATED_UPLOADERS = /openaps|loop|aaps|androidaps|trio/i`, and IOB at
`openaps.iob.iob` with COB at `suggested.COB` is exactly what `on_board_sample`
and `cob_of` already read. There is no per-app branch and no room for one.

### 🐛 Fixed: an AAPS treatment would have been filed at the moment it uploaded

`Beacon::Intake#treatments` stamped `created_at` with now whenever the field was
blank, **before** the mapper ran. Trio and Loop always send `created_at`, so it
never showed. AAPS carries `date` in epoch milliseconds and often no
`created_at` at all — so every AAPS bolus, carb entry and temp basal would have
landed at upload time rather than its own, and a first sync of a phone's whole
history would have piled the lot onto one minute.

Only a treatment carrying **no time in any field** is stamped now, which is
still Trio's connect note. Found by a test asserting the obvious thing.

### 🐛 Fixed: the delta checkpoint drifted under floating point

`upsert_all` takes its timestamps from **SQLite's own clock**, not
`Time.current` — so `updated_at` ignores `travel_to` in tests and carries
millisecond precision from `STRFTIME('%f')`. `(t.to_f * 1000)` then lands either
side of the whole number depending on the value: `1788261179044.9998` for a row
stored at `.045`. Rounding the `ETag` down there means the newest row is handed
back on every cycle for ever, and the client's cursor never leaves it.

The arithmetic is exact on both sides now — `Time#to_r` for the ETag,
`Rational(ms, 1000)` for the checkpoint coming back. The test for it failed two
runs in three before that, which is the only reason it was caught.

### One trap to remember

`NSAuthInterceptor` sends its own `Date` header — **epoch milliseconds as a
string**, not an HTTP date, so it is ignored and never rejected on. And
`DateHeaderOutOfToleranceException` is thrown when the **response body contains
a date-tolerance message**: Diaberry need only never emit that string, and a
test asserts the 401 body does not. A server behind a proxy that rewrites `Date`
is a failure mode worth knowing the name of.

### Not measured

No Android phone. Everything above is source and a passing test suite, and
nothing has been sent to or received from a real AndroidAPS.

**Sidecar → Default switch**
- [ ] **18.** Start in Sidecar with a real Nightscout; switch to Default in Manage; point Trio at Diaberry; confirm *Waiting for your first upload…* → overlap sentence → the same bolus arriving via both doors is one row (`Treatment.count` before/after a sync); *Stop reading now* deletes the connection.

**Followers (read door)** — for each of GlucoseBar (macOS), Zukka (iPhone), Sweet Dreams (iPhone), Nightwatch (Android):

*Note, 2026-09-01, not yet measured:* a **Sidecar** install now relays near-live
data to its own followers. The ring buffer is fed from `import_on_board` on
every poll (SPEC §3.14, §5.5), and the poll runs every five minutes rather than
every six hours — so what item 20 below asks about ("within 5–15 minutes")
should now hold in Sidecar as well as in Default. Check it in both modes.

- [x] **19.** Paste the address (and the password where a field is mandatory). Record every request the app makes (path, query, headers, `Accept`), whether it sent `api-secret`, `?token=`, or tried `/api/v2/authorization`.
      **GlucoseBar, 2026-08-30: failed.** It sends no `api-secret` and no `?token=`; it asks only for the v2 handshake and socket.io. **Zukka, 2026-08-30: failed differently** — it discards the path and asks `/api/v1/*` at the origin root with no credential at all, so every request is a 401 and the tenth locks the address. Both are written up below.
      **Zukka, 2026-09-11: connected.** Address as the bare host (the path is dropped either way), the share token in Zukka's **Token** box, API_SECRET empty → `?token=` at the root, served (§5.14). The same token in the API_SECRET box fails, because Zukka hashes that box before sending. Written up in the Zukka section.
- [ ] **20.** Glucose, delta, arrow and age appear within 5–15 minutes; IOB/COB where the app shows them; basal now; pump reservoir/battery; last loop time; temp target / override where shown; the profile's targets and units colour the app correctly (`status.json` `settings.units`/`thresholds`).
      **Zukka, 2026-09-11 (dev rig): IOB, COB, pump battery and uploader battery shown**, from the first successful poll; reservoir is a dash because Trio reports an Omnipod with the `0xDEADBEEF` placeholder and no `pump.manufacturer`, which Zukka would show as a dash against Nightscout too. Colours/thresholds not checked — Zukka never receives `status.json` (it asks without a credential, see the Zukka section).
- [x] **21.** The row on Profile flips to *Since <date>* after the first fetch.
      **Zukka, 2026-09-11: *Since 11 Sep 2026*** after the first 200; `first_fetched_at` set on the response actually served, not on the 401s before it.
- [ ] **22.** Turn the link off → the app stops updating on its next poll and shows its own stale state.
      **Zukka, 2026-09-11: server half seen** — a share deleted at 13:39:58 was refused on the next poll at 13:41:52 and every one after. The phone's screen was not recorded; Zukka hides IOB/COB/battery 17 minutes after the newest document it holds.
- [ ] **23.** Open the invite on a second phone after the first revealed it → *This invite has already been used.*; on the first phone after 16 minutes → *This invite ran out.*
- [x] **24.** Record which apps **discard the `/b/<token>` path** and hit `/api/v1/*` at the root (401) — NightscoutKit-based followers (LoopFollow, LoopCaregiver) are expected to; this decides whether a host-based token is ever worth building.
      **GlucoseBar, 2026-08-30: partly** — it polled `/socket.io/` at the origin root 63 times but kept the path for everything else. **Zukka, 2026-08-30: completely** — it is the 401 case this check anticipated, confirmed from `xdripswift`'s source: the endpoint is built from host and scheme only and the path is a constant.
- [ ] **25.** On the Tailscale install: the loop uploads fine; a follower off the tailnet cannot reach the address; *Add a person* shows the tailnet sentence.

**AndroidAPS (the v3 write door, SPEC §5.16)** — AAPS in the Android-Studio
emulator on the Mac, full build with the **Virtual Pump** driver (or the
AAPSClient flavour for the read half), pointed at the Tailscale dev rig the way
Trio was. Puma at `debug`, request lines recorded here in the style above. Every
one of these is unticked. They gate nothing now: the AndroidAPS card in
onboarding has been offered since 2026-09-12 (SPEC §8.1 item 5, §5.16).

- [ ] **26.** Config Builder → **NSClient V3**, URL + password pasted, **Use WebSockets off**. Record: the empty-Bearer 401, the `/api/v2/authorization/request/<password>` that answers it, and whether AAPS shows *Authorized* off our `status`. If it does not, `apiPermissions` is the first thing to look at.
- [ ] **27.** First connect. `resetToNextFullSync()` uploads the phone's whole local entries and treatments history at one request per record, ~10 ms apart, and does **not** backfill devicestatus. Record: how many requests, over how long, whether any `429` appeared (the uploader budget is 1200/min, SPEC §5.16), and whether the round completed or restarted.
- [ ] **28.** A bolus, a carb entry, an SMB and a temp basal → one row each, right time, right `kind`; the SMB reads as `smb` and the temp basal as automatic. **Watch the times especially** — the `created_at`-over-`date` bug above is the one that would show here first.
- [ ] **29.** Edit and then delete a carb entry in AAPS → `PATCH v3/treatments/{identifier}` and `DELETE`, one row throughout, no orphan left behind. Record whether AAPS sends the whole document on a PATCH or only the changed fields. **Note, 2026-09-02:** re-reading the plugin code, a delete in AAPS is a **hard `DELETE v3/treatments/{id}`**, not a PATCH setting `isValid: false` — which contradicts the earlier reading here. The mapper handles both: an `isValid: false` treatment is not stored, and a PATCH that turns a stored row invalid removes it. Confirm which one the phone actually sends.
- [ ] **30.** Leave it running an hour. `openaps.iob.iob` and `suggested.COB` land as `on_board_samples`; the on-board lane draws; the ring buffer stays bounded; the loop light goes green and the device name reads `openaps://…`.
- [ ] **31.** The download half: `history/{from}` pages advance, the `ETag` moves each time and never repeats a page, and AAPS's own record count settles rather than climbing. Record the exact `ETag` strings — the checkpoint arithmetic is the thing most likely to be subtly wrong.
- [ ] **32.** A profile switch in AAPS → `POST v3/profile` with the whole store; the schedule Diaberry derives matches what AAPS shows. Then rotate the upload password and confirm AAPS stops with an auth error rather than silently doing nothing.

**Adjustments (the lane, SPEC §8.3.5)** — three more, one per app, added 2026-09-02 with the section below.

- [ ] **33.** AndroidAPS: set a Temporary Target, shorten it, then delete it → `POST v3/treatments`, `PATCH v3/treatments/{identifier}` with the elapsed duration, `DELETE v3/treatments/{identifier}`. One row throughout, `kind: "temp_target"`, `label` the reason (Custom · Hypo · Activity · Eating Soon · Automation · Wear), and the pill on the day view follows the shortened duration. Record whether the PATCH carries the whole document.
- [ ] **34.** AndroidAPS: a 120 % / 2 h profile switch → `kind: "profile_switch"`, `percentage: 120`, `timeshift_min` in **minutes** not milliseconds, `duration_min: 120`. Then a plain permanent switch (100 %, no shift, no duration) → `other`, drawn nowhere. Confirm the `Note` twin carrying `originalProfileName` arrives and is filed as `other` rather than as a note the user wrote.
- [ ] **35.** Loop: enable an override, edit its duration, then end it early → the **same UUID** re-POSTed each time, one row, the final duration. Record whether `insulinNeedsScaleFactor` and `correctionRange` are present on every POST or only on the first, and whether an indefinite override really omits `duration` and sends `durationType: "indefinite"`.

**The wizard's password, after the third round (2026-09-10)** — the paths above were reproduced in tests, not against a phone.

- [ ] **36.** Trio: connect it on the wizard's connect step, then press *"I already use Nightscout and want to try Diaberry alongside it"* and finish. Trio's next cycle must get `401` (the door is shut in Sidecar) and its log must show `Upload of glucose failed`. Then from the profile press *"Connect Trio directly to Diaberry"*: **no new password is shown, and the uploads start landing with the one Trio already has.** Then the same again, but open the connect step in a second browser after Trio has connected: that browser reads *"Already in Trio, and uploading."*, and Trio is never refused. Finally, type the password into Trio wrong on purpose and watch the setup screen: it must say *"The password in Trio is not this account's."* within a minute, not *"Trio has not sent us anything yet."*

Whatever any of these contradicts in §4 is fixed in the serializers or `Beacon::Query` and written down in `BEACON-DATA.md` first.

---

## AndroidAPS, re-read 2026-09-12

The tree AAPS releases are built from - `master` @ 598e2eb, 2026-08-02 - has
not moved since the 08-31 reading: `core/nssdk` and `plugins/sync` are the
same files, so everything in the table above holds by identity. `dev` @ 5d2852b
(2026-09-11) is a rewrite of the same code onto Kotlin Multiplatform and Ktor
(`core/nssdk/src/commonMain/.../networking/NightscoutApi.kt`, `NsAuth.kt`,
`NsHttpResponse.kt`): the endpoints, the empty-Bearer-then-handshake dance, the
`Date header out of tolerance` trap and the positional `ETag` parse
(`eTagAsLong()`) are all carried over unchanged, and the food update/delete
that master only commented out is now refused before a request is built. Still
source, not traffic; items 26–34 stay unticked.

### 🐛 Fixed: the second round would have died on the profile read, and the phone never uploaded again

`NSAndroidClientImpl.getLastProfileStore` - `GET v3/profile?sort$desc=date&limit=1`,
the first-load profile read - does the same `eTagString.substring(3, length - 1).toLong()`
the history pages do. Diaberry set an `ETag` of its own only on `history/{from}`,
so this answer (and `status`, `lastModified`, `food`, `entries`, `treatments`)
carried Rack::ETag's default, `W/"<32 hex>"`. Probed on 2026-09-12:
`W/"277c7c80973ad05430bd40ed1bf11e02"`. `toLong()` on that throws
`NumberFormatException`, which is not in `callWrapper`'s excluded list, so it is
retried three times and then escapes `LoadProfileStoreWorker` as
`Result.failure` - and a failed link ends the WorkManager chain, whose **last**
link is `DataSyncWorker`, the upload.

The sequence on a real phone: round one skips the profile read (Diaberry's
`lastModified.profile` is 0, nothing newer than `now - maxAge`), so the upload
runs and AAPS posts its whole history **and its profile store**; round two finds
a profile newer than the checkpoint, calls `getLastProfileStore`, throws, and
never reaches the upload - and every round after it does the same, because the
profile checkpoint only advances on a successful read. AAPS's status line shows
*Error*; nothing arrives.

Every answer this door gives now carries a numeric `ETag`
(`V3DoorController#numeric_etag`, `#serve`): the reads stamp the newest row's
own `updated_at` (the same number a history page gives, so the checkpoint AAPS
stores from the profile read is the right one to page `profile/history/{from}`
from), and everything else stamps now. Pinned in
`client_compatibility_test.rb`, which makes the profile read in the order the
phone does. **Only this door**: Loop and Trio speak v1, and a follower's v3
lives under the share path on the read door; the whole compatibility file and
both door suites stayed green.

### 🐛 Fixed: a delta page could split a millisecond, and the rest of the batch never arrived

`history/{from}` paged with `updated_at > from ORDER BY updated_at LIMIT n`
and handed back the page's newest `updated_at` as the checkpoint. SQLite's
`now` is fixed for the duration of one statement, so every row of one
`upsert_all` - Diaberry imports in chunks of 500, on both doors and in the
Sidecar backfill - carries the **same** `updated_at`. A page cut inside a chunk
returned part of it and a checkpoint strictly past the rest. Walked in a test:
1,150 notes in one POST, read back at 300 a page → 750 reached the client.
AAPS reads 500 a page (`RECORDS_TO_LOAD`), the same as the chunk, which is why
it lined up by luck; two chunks written inside one millisecond would not have.
A full page is now topped up with whatever else shares its last millisecond
(`Beacon::Query#delta`), so a page can run a chunk over the limit and no row
is skipped. Test: *"AndroidAPS's delta pages never lose a row of a big import"*.

### Sharper than on 08-31

- **The round is a chain, and a chain breaks at its weakest link.**
  `LoadStatus → LoadLastModification → LoadBg → LoadTreatments → LoadFoods →
  LoadProfileStore → LoadDeviceStatus → DataSync`. Any download worker that
  throws stops the uploads for that round. So every GET this door answers is
  load-bearing for the uploads, not just the writes.
- **First load reads back up to 100 days** (`maxAge = T.days(100)`) in pages
  of 500 (`RECORDS_TO_LOAD`), treatments always, entries only when Nightscout
  is the BG source or *Accept CGM data* is on. Devicestatus is read back for
  the last 7 minutes only, never paged.
- **What must be set on the phone**: `NsClientUrl` is taken with `https://`
  stripped and re-added - HTTPS only, no port juggling; the password goes in
  *NS access token* (`NsClientAccessToken`); *Use WebSockets* (`NsClient3UseWs`)
  defaults **on** and must be off; *Upload data to NS* (`NsClientUploadData`)
  defaults on. With WebSockets off the loop runs every 5 minutes, 1 minute when
  the last BG is stale, first run 2 minutes after start.
- **`isFull()` gates the upload worker**: `DataSyncWorker` uploads only when
  `hasWritePermission`, i.e. all six `apiPermissions` are `crud`, `settings`
  and `food` included. Diaberry says `crud` for all six and means it for four.
- **A 4xx on a create is logged and skipped, not retried** (`◄ FAIL`, cursor
  moves on) except a 404, which is `◄ NOT_FOUND` and also moves on; a 5xx or a
  thrown exception returns `false` and the cursor stays - that is the
  "re-uploads forever" case, and it is the server's own errors that cause it.
- **Doses and the rest are one document per request with `slowDown()` of
  10 ms between them** (250 ms with *Slow sync* on); the 1200-a-minute uploader
  budget stands.

## Adjustments on the wire, read from source 2026-09-02

Three apps, four `eventType`s, and no two of them agree on a field. Read from
`nightscout/Trio` @ `dev`, `LoopKit/Loop` + `NightscoutKit` @ `dev`, and
`nightscout/AndroidAPS` @ `master`. **None of it has been sent by a phone** —
items 5, 33, 34 and 35 above are what would confirm it. All targets are mg/dL
on the wire for all three apps.

### Trio

| Event | `eventType` | Fields | Notes |
|---|---|---|---|
| Temp target | `Temporary Target` | `duration` (min), `created_at`, `enteredBy: "Trio"`, `notes` = preset name or `"Temp Target"`, `targetTop` = `targetBottom` = target | No `reason`, no `id`. Early cancel: a **second** document with the same `created_at` and the elapsed duration, **no DELETE** — the two share a `source_uid` (`tr-<ms>-temporary-target`) so the upsert leaves one row with the shorter duration. Never yet observed live (item 5). Trio compares targets in mg/dL internally; a value under 30 would be a unit slip and is converted defensively. |
| Override ("Adjustment") | `Exercise` | `duration`, `created_at`, `enteredBy: "Trio"`, `notes` = preset name or `"Custom Override"`, `id` | **Nothing else**: no percentage, no target. Indefinite = `duration: 43200` (30 days). Early cancel: `DELETE …?find[created_at][$eq]` then re-POST with the actual minutes (seen 2026-08-30, item 4). |

Uploads happen on change, not every cycle.

### Loop

| Event | `eventType` | Fields | Notes |
|---|---|---|---|
| Override | `Temporary Override` | `created_at` (start), `enteredBy: "Loop"`, `_id` = UUID (→ `identifier` after `normalize_client_id!`), `duration` (min, **only when finite**), `durationType: "indefinite"` (only when indefinite; then no `duration`), `reason` = `"<emoji> <preset name>"` or `"Custom Override"`, `insulinNeedsScaleFactor` (float, optional), `correctionRange: [low, high]` mg/dL (optional) | No temp targets at all; Pre-Meal and Workout are **not uploaded**. Edit / early end / extend: the same UUID re-POSTed with the real duration → one row via `source_uid`. Only changed events re-upload. |
| Pump suspend | `Temp Basal` with `reason: "suspend"` | | Already a `temp_basal`; not an adjustment. |

### AndroidAPS (v3 door)

| Event | `eventType` | Fields | Notes |
|---|---|---|---|
| Temp target | `Temporary Target` | `date` (ms), `utcOffset` (min), `identifier`, `isValid`, `app: "AAPS"`, `duration` (min) + `durationInMilliseconds`, `targetTop`/`targetBottom` mg/dL, `units: "mg/dl"`, `reason` ∈ Custom · Hypo · Activity · Eating Soon · Automation · Wear | Early cancel: the same record PATCHed with the elapsed duration. Delete in AAPS: hard `DELETE v3/treatments/{id}` (see the note on item 29). |
| Profile switch | `Profile Switch` | `profile` (customised name, e.g. `Weekend(120%,1h)`), `originalProfileName`, `percentage` (int, 100 = unchanged), `timeshift` (**ms**), `duration` (min; **0 = permanent**), `profileJson` | An adjustment when `duration > 0 \|\| percentage != 100 \|\| timeshift != 0`. A permanent switch (0 / 100 / 0) is a settings change, not an adjustment, and stays `other`. No cancel path exists; a new switch supersedes. |
| Effective profile switch | `Note` with `originalProfileName` present | | One per profile the pump accepted. **Must not be drawn and must not be treated as a user note.** |
| Running modes | `OpenAPS Offline` | `mode`, `duration` | Out of scope for the lane; stays `other`. |

**Identity needed no change.** `source_uid` already handles all of the above
(client `identifier` → Loop `syncIdentifier` → `tr-<ms>-<event-slug>`), so
re-POSTs and PATCHes collapse onto one row exactly as they did before. Nothing
in the intake or in either door's responses changed for this — the read door
still serves each document verbatim out of `raw`.

**One thing it did break, and how it was caught.** `Beacon::Query` matched
`find[eventType]` against `treatments.label`, which had always been the
eventType. On the three adjustment kinds `label` is a display name instead
("Charging", not "Exercise"), so a client downloading its own overrides back
would have got an empty list. The filter now reads
`COALESCE(json_extract(raw, '$.eventType'), label)`. Caught by the existing
`GET treatments.json by eventType and duration` test going red; pinned by a new
one that asks for `Exercise` and gets a row labelled `Charging`.

---

## How to record a finding

Under the ticked box, in the style of `NIGHTSCOUT-DATA.md`: the exact request
line, the exact response, and one sentence about what the phone did with it.
Where an observation contradicts SPEC §5.10–§5.12, write it here **first**, then
fix the code, then update SPEC.
