<p align="center">
  <img src="docs/guide/img/logo.png" width="96" height="96" alt="Diaberry">
</p>

<h1 align="center">Diaberry</h1>

<p align="center">
  <b>A self-hosted diabetes diary for people who use a looping app.</b><br>
  Your readings, your patterns and your reports, on your own server and nowhere else.
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#what-you-get">What you get</a> ·
  <a href="#security-in-short">Security</a> ·
  <a href="docs/guide/README.md">Documentation</a> ·
  <a href="#license">License</a>
</p>

![A day in Diaberry: glucose, insulin and carbs on board, and basal rate on one time axis, with the day's numbers beside it](docs/guide/img/day.png)

<sub>Every screenshot in this README is made from synthetic data.</sub>

Diaberry takes what your looping app already records and turns it into a diary
you can read at a glance, a set of patterns worth noticing, and clinic-grade
reports. Trio, Loop and AndroidAPS upload straight to it, the way they would to a
Nightscout, and the apps your family use to follow you read from it the same way.
If you already run a Nightscout, Diaberry can read that instead and never write
to it.

It is built for **exactly one person on exactly one machine**. There is no
sign-up for a second account, no multi-tenancy, and nothing leaves your server.

---

## What you get

### A diary you can read at a glance

![The diary: three months of days, each with its time in range and the tags you put on it](docs/guide/img/diary.png)

Every day is a cell: time in range, a coloured bar, the tags you put on it. Tap a
day to read it hour by hour, as in the picture at the top. Glucose is stored in
mg/dL and shown in whichever unit you read.

### Patterns that are worth opening

![The Patterns tab: how the period compares with the one before, what stands out, and what you are testing](docs/guide/img/patterns.png)

The card at the top says whether the period went better, worse or much the same
than the one before it, in one word and three numbers. Under it are up to three
things that stand out, and every one of them opens: the days it was counted from,
each with that day's trace and the moment that mattered marked on it, and a grey
line saying how many days it *doesn't* describe. Nothing is a score and nothing
grades you. A rule says the moment, the count, and the one thing in front of it
that you could change. When it cannot find such a thing it says how often the
pattern did not happen instead of inventing a cause.

You can also start an **experiment**: one deliberate change, a part of the day,
and a fixed number of days. When the run ends Diaberry compares it against the
same number of days before it started, and it will tell you that a fortnight
could not tell your change from an ordinary swing, because two weeks of nights
usually cannot. A verdict says the two percentages, how much of the spread lay on
each side of zero, and what run length would settle it. It is not a p-value and
it is not advice; it is arithmetic you can check, and the days are all still
there to look at.

### Your loop's own numbers

The on-board numbers are your loop's own: the figures Trio, AAPS, iAPS or Loop
uploaded to Nightscout and dosed on at the time, not something Diaberry works out
for itself. So they are the numbers your pump app showed you, including the ones
below zero: an hour where your loop held insulin back reads as a debt, and where
it was switched off or your phone was out of range the line simply stops rather
than pretending. If you inject rather than loop, there is nothing to draw, and
the chart is not there at all.

They describe a day you have already had, and they are not a dose. Your pump or
loop is the only thing that knows what is in you now.

Under the day's glucose plot sits a thin row of dashed pills: every time you told
your loop to behave differently (a temporary target, an override or a preset, a
profile switch), spanning the hours it was running. Hover one and it says what it
was and what it changed. It needs nothing from you, and this is what turns a flat
afternoon from a coincidence into something you did.

If you log carbohydrates, Diaberry counts them: grams a day in the right rail,
and a chart of insulin and carbs still on board beside your day. It turns itself
on when it sees carbs in your last fortnight, and Profile → Carbohydrates settles
it either way for good.

### Therapy: what you changed, and when

![The Therapy tab: the settings your loop runs on, and a timeline of every change you made to them](docs/guide/img/therapy.png)

The Therapy tab is your loop app's own settings tree (Trio's, Loop's or
AndroidAPS's), laid out and spelled the way the phone in your hand spells it, and
you keep it by hand. Diaberry cannot read your phone, and it never fills the
sheet in from anything your loop uploads. **Nothing on this page syncs, in either
direction, ever.** What the sheet is for is the timeline under it: tap a row,
change the value, say why in one line, save. Months later, when a fortnight went
unusually well, that timeline is what tells you what you changed before it.

### Appointments and reports

![A clinic summary report: your details, time in ranges and glucose metrics](docs/guide/img/report.png)

**Appointments** keep a list of what you want to ask, and an archive of past
visits with the numbers frozen as you brought them. **Reports** are a clinic
summary or your full record, printed straight from the browser. The print
stylesheet *is* the PDF.

### On your phone

<p align="center">
  <img src="docs/guide/img/phone-day.png" width="280" alt="A day on a phone: glucose, on-board and basal charts stacked">
  &nbsp;&nbsp;&nbsp;
  <img src="docs/guide/img/phone-diary.png" width="280" alt="The diary on a phone: a week per row, and the chosen day's summary below">
</p>

Every screen works on a phone, and Diaberry installs as a PWA.

---

## How the data gets in

Diaberry can get your readings two ways, and you can switch between them at any
time.

| | **Default** (the one to want) | **Sidecar** |
|---|---|---|
| What it is | Diaberry *is* the Nightscout your app uploads to. | Diaberry reads a Nightscout you already run, and never writes to it. |
| What you do | Paste an address and a password into Trio, Loop or AndroidAPS and turn Upload on. | Give Diaberry your Nightscout address and API secret. |
| How fast | Readings arrive within a few minutes of your app sending them. | Checked every five minutes, with a deeper sweep behind it. |
| Sharing with followers | Yes. | No. |
| Therapy tab | Yes, once it knows which app you run. | No: it only reads a Nightscout and never learns what is behind it. |

Sidecar is the way to try Diaberry without changing anything: your setup keeps
working exactly as it does now. If you move to Default and stop running
Nightscout, you also stop having its own reports and plugins, its careportal, its
Dexcom and Libre bridge uploaders, and its Tidepool feed. Diaberry replaces the
diary and the sharing, not those.

Diaberry reads what a looping app uploads, so if you inject with pens there is
nothing for it to read.

More: [Where the data comes from](docs/guide/data-sources.md).

---

## Requirements

- A small VPS or home server. 512 MB of RAM is enough. A Mac works too.
- A domain name pointing at it, **or** Tailscale, or neither, on localhost.
- Docker. The installer offers to install it for you, on Linux with Docker's own
  script and on a Mac with Homebrew (OrbStack). If it is merely not running, it
  starts it for you (colima, OrbStack or Docker Desktop, whichever this Mac has).
- A looping app that uploads to a Nightscout (Trio, Loop or AndroidAPS), **or** a
  Nightscout instance you already run. Diaberry only ever **reads** from yours.

## Install

One command, two questions, about a minute:

```sh
curl -fsSL https://raw.githubusercontent.com/diaberry/diaberry/main/script/install | sudo bash
```

(On a Mac, leave off the `sudo`.) The installer checks the machine and asks how
you will reach Diaberry:

1. **On a public domain**: you have a DNS name pointing at this server. One
   container gets its own Let's Encrypt certificate; no proxy to set up. It needs
   ports 80 and 443 to itself.
2. **Over Tailscale**: private to your tailnet, nothing public at all; the safest
   default. Needs MagicDNS and HTTPS certificates enabled for the tailnet
   (Tailscale admin console → DNS). Because there is no public address, and no
   Certificate Transparency entry announcing one, the setup wizard is not
   link-gated in this mode. (If `tailscale serve` complains, its syntax changed
   around v1.60; `tailscale serve --help` shows what your build wants.)
3. **Just this machine**: trying it out on localhost. Passkeys work there;
   browsers treat localhost as a secure context.

The address you confirm is permanent: **changing it later invalidates every
passkey**, because WebAuthn binds credentials to an origin. Pick the one you
intend to keep.

The installer then generates your one secret, starts Diaberry, waits for it to
answer, turns on daily automatic updates and nightly backups, and prints the link
that opens the six-question wizard. Everything the install *is* lives in three
places: the container (disposable), the env file (`/etc/diaberry/env`, or
`~/.config/diaberry/env` on a Mac; your secret), and the Docker volume
`diaberry_storage` (your data).

<details>
<summary><b>Why a link, and not just the address?</b></summary>

<br>

Until the six questions are answered there is no passkey, so the wizard would let
*anyone* set the account up, and a public hostname is not a secret, because
Let's Encrypt publishes every certificate to the Certificate Transparency logs and
bots watch them. Before the link is opened, strangers get a closed door. The link
stays good until the account is claimed, and it also waits in the server log:
`docker logs diaberry`.

</details>

<details>
<summary><b>While this repository is private</b></summary>

<br>

The one-liner above cannot fetch anything and the image cannot be pulled
anonymously. Private distribution instead: copy the `script/` folder to the
machine, sign docker in with the download token you were given
(`echo TOKEN | docker login ghcr.io -u USER --password-stdin`), and run
`sudo script/install`. Everything after that is identical.

</details>

Prefer to build your own image, or run without Docker? See
[Other ways to install](docs/guide/other-installs.md).

### First run and signing in

The wizard asks what runs your insulin first, because that decides whether
Diaberry can be any use to you at all. From there it is a handful of questions
and a passkey.

Diaberry has **no passwords**. The only credential is a passkey, created during
setup and stored on your device. **Register a second one** (Profile → My
passkeys → Add a passkey): if your passkeys do not sync, it is the only way back
in short of a recovery link over SSH, and if they do, it is insurance against
losing the account they sync through.

If every passkey is gone, run this on the server over SSH:

```sh
docker exec diaberry bin/rails diaberry:recovery
```

It prints a link that is good for fifteen minutes and **works exactly once**, and
signs you in as you. There is deliberately no way to do this from the web.

More: [Setting up and signing in](docs/guide/signing-in.md).

---

## Sharing with family and followers

Default mode only. **Profile → Who's looking out for me** adds two kinds of link:

- **A person** (a partner, a parent) gets an **invite**: one link you send however
  you like. Opening it once gives them an address and a password to paste into a
  follower app on their own phone.
- **A device** (a display on the wall, a spare phone, a watch) gets the address
  and the password directly, because that is what its settings screen asks for.

Follower apps that support Nightscout should work, for example Zukka or Sweet
Dreams (iPhone) or Nightwatch (Android). Alarms come from their app, not from
Diaberry, which raises none.

Whoever holds a link can read your glucose, your insulin and your carbs. **Your
notes, your tags and your questions stay yours**: there is no route that could
serve them, and nothing they do can reach your pump. **A share link is like a
house key: anyone holding it can look, and you can change the lock in one tap.**

Sharing needs a **public HTTPS address**, or everyone involved on the same
tailnet. If someone depends on this link at night, run Diaberry somewhere that
stays up. And if you put a reverse proxy in front of it, turn its access log off
or filter `/b/` paths out of it. Nginx, Caddy and Cloudflare all log the full
request path by default, and the path contains the token.

More: [Sharing](docs/guide/sharing.md).

---

## Your data stays yours

- **Backups.** The installer sets up a nightly encrypted backup. Run
  `diaberry-backup` once to generate the key; it prints the **recovery key a
  single time**, so save it in your password manager. It is not stored on the
  server, and no backup can ever be opened without it. Copy the archives off the
  box (rclone, scp or restic) to make them a real backup.
- **Export.** Profile → **Export my data** gives you a zip of spreadsheets, or a
  full backup in one `.berry` file with everything you wrote, set or logged.
- **Moving house.** A `.berry` takes your whole diary to a new server. Five years
  of history comes across in about a minute and a half.
- **Deleting.** Profile → **Delete your account** puts the server back to a fresh
  install and removes the copies of your data in its volume. It cannot be undone.

More: [Backups, export and moving house](docs/guide/backups.md).

## Updating

Installs made by the install script update themselves: a daily timer pulls the
release channel, takes a consistent snapshot **first** (no snapshot, no update),
swaps the container, waits for it to answer, and puts the old version back by
itself if the new one does not. You do nothing. `stable` means releases judged
safe to apply unattended; `edge` is every green commit.

```sh
diaberry-update --status      # what happened last, and when it runs
diaberry-update               # check and apply right now
diaberry-update --rollback    # yesterday's version and data, after a confirm
```

More: [Updating and everyday operation](docs/guide/operating.md).

---

## Security, in short

Being precise about this matters more than sounding reassuring.

- **In transit:** TLS everywhere, HSTS, and a Content Security Policy of
  `default-src 'none'` with no external hosts.
- **At rest:** the fields that turn "someone's CGM numbers" into "this identified
  person's medical record" are encrypted (Active Record Encryption): your name,
  your date of birth, the Nightscout URL and secret, your questions and visit
  notes, the names of the people you share with, and the whole of what your loop
  uploads about itself. **The readings themselves are not column-encrypted**, a
  deliberate trade that keeps every screen fast; they are protected by file
  permissions, an encrypted disk (use one) and encrypted backups.
- **In use:** passkeys only, so there is no password to phish or reuse. Every
  signed-in device is listed and can be revoked. Downloading your data, removing
  a passkey and deleting your account ask for your passkey again.
- **Nothing is sent anywhere.** No analytics, no CDNs, no telemetry, no error
  reporting. The only outbound requests Diaberry makes are to the Nightscout
  address you gave it.

**The honest limit.** The server computes your time in range, your percentiles
and your reports, so it must be able to read your numbers, and the key sits beside
the data. What is encrypted is protected against a stolen disk and against leaked
backups, and not against whoever can act as the server:

| Who | Can read your data |
|---|---|
| A stranger on the internet | No |
| Someone who steals the powered-off disk | No |
| Someone who gets hold of your backups | No |
| Anyone with root on the server | **Yes** |
| Your hosting provider | **Yes** |

To take that last row away, run Diaberry on hardware you physically own (a mini PC
or a Raspberry Pi behind your own router will do) and reach it over Tailscale.
If you need a provider who genuinely cannot read your data, you need a different
architecture than this one.

More: [Security: what is actually true](docs/guide/security.md). To report a
problem, see [`SECURITY.md`](SECURITY.md).

---

## Documentation

- [The Diaberry guide](docs/guide/README.md): setting up, data sources, sharing,
  backups, updating, other ways to install, security, and the maintainer's guide.
- [`SPEC.md`](SPEC.md): the app's specification, with schema, glucose math,
  security model and per-screen behaviour.
- [`lib/reference/NIGHTSCOUT-DATA.md`](lib/reference/NIGHTSCOUT-DATA.md) and
  [`lib/reference/BEACON-DATA.md`](lib/reference/BEACON-DATA.md): what a real
  Nightscout returns, and what Trio, Loop and AndroidAPS send to Diaberry.

## Developing

Diaberry is plain Rails 8 with SQLite, Hotwire and server-rendered SVG charts, and
makes no network requests of its own beyond your Nightscout. You never need a real
Nightscout, a phone or real data to work on it:

```sh
bin/setup
bin/rails dev:seed_synthetic DAYS=120
bin/rails server
```

The branch and release flow is in the
[maintainer's guide](docs/guide/maintainers.md).

## License

Diaberry is source available under the O'Saasy License. You are free to use it
and to host it yourself, but you may not use it to offer a competing hosted,
managed or SaaS service whose main value is the software itself. The full text
is in [`LICENSE`](LICENSE), and the notice for the vendored Figtree font is in
[`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md).

## Contributing and security reports

How to set up, test and send a change is in [`CONTRIBUTING.md`](CONTRIBUTING.md).
Security problems go through the private route described in
[`SECURITY.md`](SECURITY.md), not through public issues.
