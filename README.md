<p align="center">
  <img src="docs/guide/img/logo.png" width="96" height="96" alt="Diaberry">
</p>

<h1 align="center">Diaberry</h1>

<p align="center">
  <b>Your loop does the work.<br>Diaberry helps you understand it.</b>
</p>

<p align="center">
  A calm diary for every day, patterns that tell you what to try next, and a<br>
  summary to walk into every appointment with. Built from the numbers your loop<br>
  already records, and kept on a server that only you control.
</p>

<p align="center">
  <a href="#what-you-get">What you get</a> ·
  <a href="#get-started">Get started</a> ·
  <a href="#yours-and-only-yours">Privacy</a> ·
  <a href="docs/guide/README.md">Documentation</a> ·
  <a href="#license">License</a>
</p>

![Three months of days in Diaberry. Each tile shows how much of that day was in range, and the tags you gave it](docs/guide/img/diary.png)

<sub>Every screenshot in this README is made from synthetic data.</sub>

Looping takes most of the work out of diabetes. What it leaves behind is a
mountain of numbers, and one question: *why was today like that?*

Diaberry helps you answer it. It reads what your loop records and turns it into
something you can take in at a glance, even on the days you would rather not
think about diabetes at all.

- **See how every day went.** One tile per day, showing how much of it you spent
  in range.
- **Find out what to change.** Diaberry points out patterns in your days, and
  tells you whether the change you tried made a difference.
- **Be ready for your appointments.** Your questions, what they told you, and a
  summary to hand over.

Diaberry is made for one person: you. It runs on a server of your own, nothing
leaves it unless you choose to share, and there is nobody else's data on it.

> **Not for pens.** Diaberry works with Trio, Loop and AndroidAPS, which upload
> what your loop records. If you inject with pens (MDI), there is nothing for it
> to read. Pens are not supported and are not planned, and there is no waitlist.
> The code is open, so you are welcome to add support yourself.

> **Please read this.** Diaberry is not a medical device and not medical advice.
> It shows what your loop recorded and points out patterns. Do not change your
> therapy because of something you see here without talking to your care team. It
> comes as it is, with no promise that it is complete or right.
>
> Diaberry works with Nightscout, Loop, Trio and AndroidAPS. They are the work of
> other creators, and none of them made Diaberry or are involved in it.

---

## What you get

### See every day at a glance

Each tile is one day: how much of it you spent in range, plus any tag you gave
it, like Sick, Stress or Alcohol. Look back over weeks or months and the rough
stretches stand out before you read a single number. Tap a day to open it.

### Tap a day to see what happened

![A day in Diaberry: glucose, insulin and carbs on board, and basal rate on one time axis, with the day's numbers beside it](docs/guide/img/day.png)

Glucose, insulin, carbs and basal rate sit on one timeline. Below them are your
loop's own numbers: how much insulin was still working, and how many carbs were
still to be absorbed. Every temp target or override shows up as a pill on the
day, so a flat afternoon stops being a coincidence and becomes something you did.

<sub>These are the numbers your loop reported at the time. They describe a day
that has already happened, and they are not a dose.</sub>

### Find patterns, and test what you try

![The Patterns tab: how the month compares with the one before, what stands out, an experiment that worked and one still running](docs/guide/img/patterns.png)

Diaberry looks across your days and points out what stands out: the nights you
went low, the weekday that always runs high, the mornings that climb. Tap one and
you see the exact days behind it. Nothing here is a score, and nothing grades you.

Then try something. Pick one change you want to test, like a later dinner. Choose
the part of the day it affects and how long to try it. Diaberry watches quietly,
and when the time is up it tells you what happened: it worked, it made no
difference, or it went the other way.

### Remember what you changed

![The Therapy tab: the settings your loop runs on, and a timeline of every change you made to them](docs/guide/img/therapy.png)

The Therapy tab holds a copy of your loop app's settings: basal rates, carb ratios
and the rest, laid out just as they are on your phone. You keep it up to date.
Change a setting, say why in a line, and Diaberry adds it to a timeline. Months
later, when a fortnight goes unusually well, you can see what you changed before
it.

Diaberry cannot read your phone or change its settings. It only remembers what
you tell it.

### Walk into every appointment prepared

![The Appointments tab: questions to ask, what they told me, and the last visit kept](docs/guide/img/appointments.png)

Diabetes appointments are short, and often months apart. By the time you sit down,
the question you meant to ask has slipped away, and so has half of what you were
told. Appointments keeps both.

- **Keep a list as you think of it.** "Why do I climb after breakfast?" goes on
  the list the moment it crosses your mind, or in one tap straight from a pattern.
- **Write down what they said.** Right after the visit, while it is fresh: what
  changed, what to try.
- **Put their advice to the test.** One tap turns "bolus 15 minutes earlier" into
  an experiment, so you can see whether it helps.
- **Save the visit.** Diaberry keeps your questions, their answers and your
  numbers from that day. Next time you can see what you agreed, and how things
  looked then.

### Take a clinic summary with you

![A clinic summary report: your details, time in ranges and glucose metrics](docs/guide/img/report.png)

Choose **For my clinic** and Diaberry builds a short summary for your care team:
your details, the graphs clinicians ask for, and your questions from
Appointments, each with a tick box. Print it, or save it as a PDF. Want more?
**For me** has every chart, plus each day on its own page.

### Share it with the people who worry about you

![The Profile screen: who is looking out for you, with a person and a device already added, and buttons to add more](docs/guide/img/sharing.png)

<p align="center">
  <img src="docs/guide/img/phone-invite.png" width="260" alt="What your person sees when they open your link: Mia asked you to look out for them">
  &nbsp;&nbsp;&nbsp;
  <img src="docs/guide/img/phone-invite-steps.png" width="260" alt="Two things and you're done: get a follower app, then copy the address and password into it">
</p>

A partner, a parent, a grandparent: someone is always wondering how you are. Add
them by name, make a link, send it. When they open it, the page walks them through
the rest: get a follower app, and copy two things into it. That is the whole
setup. No API secrets, no access tokens, nothing to work out.

They see your glucose, insulin and carbs on their own phone. They never see your
notes, tags or questions, and they cannot change anything. A kitchen display, a
spare phone or a watch works the same way. Turn a link off whenever you like, and
it stops right away.

<sub>Sharing needs Diaberry's Default mode, and an address your people can reach.
Alarms come from the follower app, not from Diaberry. More:
[Sharing](docs/guide/sharing.md).</sub>

### In your pocket

<p align="center">
  <img src="docs/guide/img/phone-day.png" width="280" alt="A day on a phone: glucose, on-board and basal charts stacked">
  &nbsp;&nbsp;&nbsp;
  <img src="docs/guide/img/phone-diary.png" width="280" alt="The diary on a phone: a week per row, and the chosen day's summary below">
</p>

Every screen works on a phone, and Diaberry installs like an app. Read your
glucose in mmol/L or mg/dL, whichever you think in.

The careful version of all of this, including what each screen deliberately does
not say, is in [What Diaberry shows you, in detail](docs/guide/features.md).

---

## Yours, and only yours

Your diabetes data is some of the most personal data there is. Diaberry runs on a
server you control, and nothing leaves it: no analytics, no tracking, no
telemetry. (Profile → I need help has two links that lead out, to the handbook
and to the bug form; your browser follows one only if you click it, and
Diaberry never requests either.) You sign in with a passkey, the way you unlock your phone, so
there is no password to steal or reuse.

## Works with the loop you already use

Trio, Loop and AndroidAPS upload straight to Diaberry, the way they would to a
Nightscout. The apps your family use to follow you read from it the same way.
Already run a Nightscout? Keep it. Diaberry can read it, and it never writes to
it.

Diaberry is a separate app. It speaks Nightscout's language so that your loop
and the apps your family use work with it as they are.

### Made for one kind of diabetes

Diaberry is for people with type 1 diabetes who use a looping app. It is not a
general diabetes platform, and it does not try to be. Tidepool, for one, is built
to serve everyone with diabetes, whatever they use. Diaberry stays narrow on
purpose, so everything in it is about one kind of day: yours, with a loop. It
runs in any modern browser (Safari, Firefox, Chrome and Edge), not only
Chrome-based ones.

### Two ways in

You can switch between them at any time.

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
Dexcom and Libre bridge uploaders. Diaberry replaces the diary and the sharing,
not those.

Diaberry reads what a looping app uploads, so if you inject with pens there is
nothing for it to read.

More: [Where the data comes from](docs/guide/data-sources.md).

---

## Get started

### Requirements

- A small VPS or home server with **1 GB of RAM or more** (2 GB is comfortable).
  A machine with 512 MB runs out of memory. A Mac works too. Tight on memory? An
  opt-in setting runs Diaberry as one process instead of six, about 120 to 160 MB
  lighter, at a price in the first import: see the
  [low-memory layout](docs/guide/other-installs.md#low-memory-layout-one-process-instead-of-six).
- A domain name pointing at it, **or** Tailscale, or neither, on localhost.
- Docker. The installer offers to install it for you, on Linux with Docker's own
  script and on a Mac with Homebrew (OrbStack). If it is merely not running, it
  starts it for you (colima, OrbStack or Docker Desktop, whichever this Mac has).
- A looping app that uploads to a Nightscout (Trio, Loop or AndroidAPS), **or** a
  Nightscout instance you already run. Diaberry only ever **reads** from yours.

### Install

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
   (Tailscale admin console → DNS). Because nothing about it is public, the setup
   page does not need a private link in this mode. (If `tailscale serve` complains, its syntax changed
   around v1.60; `tailscale serve --help` shows what your build wants.)
3. **Just this machine**: trying it out on localhost. Passkeys work there;
   browsers treat localhost as a secure context.

The address you confirm is permanent: **changing it later invalidates every
passkey**, because WebAuthn binds credentials to an origin. Pick the one you
intend to keep.

The installer then generates your one secret, starts Diaberry, waits for it to
answer, turns on daily automatic updates and installs the nightly backup timer.
Before it prints the link that opens the six-question wizard, it shows you your
backup recovery key once and makes the first backup: **nightly backups are on
once you have saved that key and pressed Enter.** An install with no terminal,
such as a script, cannot show a key, says so in its output, and leaves backups
off until you run `diaberry-backup` once yourself. Everything the install *is*
lives in three places: the container (disposable), the env file
(`/etc/diaberry/env`, or `~/.config/diaberry/env` on a Mac; your secret), and the
Docker volume `diaberry_storage` (your data).

<details>
<summary><b>Why does the installer give me a setup link?</b></summary>

<br>

The first time Diaberry starts, nobody owns it yet: whoever opens the page first
gets to set it up as theirs.

On a server with a public web address, that is a real risk. Every public address
that gets a security certificate is listed in open registers (the Certificate
Transparency logs), and bots watch those registers and visit every new address.
So the installer does not leave the front door open. It prints a private setup
link instead, and only you have it. Until you open it and create your passkey,
anyone else who finds the address sees a closed door.

The link stays valid until the account is claimed. If you lose it, it is also in
the server log: `docker logs diaberry`.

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

Do the first setup on a computer. Diaberry works well on your phone, but the
wizard is made for a keyboard: a phone that opens your setup link is asked to
use a computer instead, and the same link works there. When you are done,
Diaberry shows you how to put itself on your phone.

After setup, on a computer, a small card in the corner offers a short tour. It
plays on example data, not on your own numbers: a cursor walks through the
Diary, a single day, Patterns, Therapy, Appointments, Reports and Sharing. It is
a short walk-through to watch; you try things in your own Diary afterwards.
Nothing in it is saved or sent, and the only thing Diaberry keeps is that the
tour is over. Skip it any time; Profile → *Restart the tour* brings it back.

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

## Sharing in detail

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
request path by default, and the path contains the token. (Diaberry's own image
turns off the access log of the web server inside it for the same reason.)

More: [Sharing](docs/guide/sharing.md).

---

## Your data stays yours

- **Backups.** The installer ends by showing you the **recovery key a single
  time** and making the first encrypted backup, so save the key in your password
  manager. It is not stored on the server, and no backup can ever be opened
  without it. The key is post-quantum, so a copy of a backup stays private even
  against a future quantum computer (an older install gets one with
  `diaberry-backup --new-key`). Nightly backups are on from then, and the
  last week of them is kept **on the server**, to take you back to an earlier
  day after a mistake; a scripted install cannot show a key, so it leaves them
  off until you run `diaberry-backup` once yourself. If backups are not on, or
  stop, Profile says so. **To get your diary back after the server itself is
  lost, copy them somewhere else.** That is optional, and recommended. They are
  locked, so a cloud service, a storage box at home or a friend's computer
  cannot read them. The guide has step-by-step ways to do it, by pulling them to
  your own computer with rsync or pushing them to cloud storage with rclone.
- **Export.** Profile → **Export my data** gives you a zip of spreadsheets, or a
  full backup in one `.berry` file with everything you wrote, set or logged. The
  backup is locked with a password you choose first, so keep that password: nobody
  can open the file without it, Diaberry included.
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

What changed in each version is in the [changelog](CHANGELOG.md), and on each
release page. More: [Updating and everyday operation](docs/guide/operating.md).

---

## Security, in short

- **On the way to you:** always HTTPS, and Diaberry loads nothing from other
  websites: no outside scripts, fonts or trackers.
- **Stored on your server, in two layers:**
  - **Who you are is encrypted.** Your name, date of birth and diagnosis date,
    your Nightscout address and secret, everything you write (questions, visit
    notes, experiments, Therapy settings and your reasons for changing them), the
    names of the people you share with, and what your loop reports about itself.
    Someone who copies the database file cannot read any of it.
  - **Your numbers are not encrypted one by one.** Glucose readings, insulin and
    carbs sit in the database as plain numbers. Diaberry adds them up across
    years of data to draw every screen, and encrypting every single reading would
    make that slow. The disk protects them instead: use an encrypted disk, and
    Diaberry's own backups are encrypted.
  - Put together, a stolen copy of the database is a long list of glucose
    numbers, without your name, your date of birth or your notes next to them.
- **Signing in:** passkeys only, so there is no password to phish or reuse. Every
  signed-in device is listed and can be revoked. Downloading your data, adding
  or removing a passkey, deleting your account and making a new upload password
  ask for your passkey again.
- **Post-quantum encryption, where it matters.** When Diaberry has its own public
  address, connections to it agree their key the post-quantum way wherever your
  browser or app can, and nightly backups are locked with post-quantum
  encryption (on new installs, and on older ones after `diaberry-backup
  --new-key`). Passkeys, the HTTPS certificate and the release seal are not
  post-quantum yet, because nobody offers that yet, but they only prove who you
  are at the moment, so they cannot be broken after the fact the way a stored
  secret can.
- **Releases are sealed.** From the first sealed release on, every image is
  signed in the project's build, and your machine checks the signature before
  it runs anything new: an update that is not the project's own is refused and
  your running Diaberry is left alone. Until then the check only reports. (An
  image you build yourself says so with `--allow-unsigned`.)
- **Nothing is sent anywhere.** No analytics, no CDNs, no telemetry, no error
  reporting. The only outbound requests Diaberry makes are to the Nightscout
  address you gave it. Two links in Profile → I need help lead out, to the
  handbook and to the issue form on GitHub; Diaberry never requests them, your
  browser does only if you click one, in a new tab, without telling the other
  site where your server is.

**The honest limit.** To work out your time in range, your patterns and your
reports, the server has to read your numbers, and the key that unlocks the
encrypted fields lives on the same server. So Diaberry protects you against a
stolen disk and against leaked backups, but not against whoever runs the server:

| Who | Can read your data |
|---|---|
| A stranger on the internet | No |
| Someone who steals the powered-off disk | No |
| Someone who gets hold of your backups | No |
| Anyone with root on the server | **Yes** |
| Your hosting provider | **Yes** |

To take that last row away, run Diaberry on hardware you physically own (a mini PC
or a Raspberry Pi with 1 GB of RAM or more, behind your own router, will do) and reach it
over Tailscale.
If you need a provider who genuinely cannot read your data, you need a different
architecture than this one.

More: [Security: what is actually true](docs/guide/security.md). To report a
problem, see [`SECURITY.md`](SECURITY.md).

---

## Documentation

- [The Diaberry guide](docs/guide/README.md): every screen in detail, setting up, data
  sources, sharing, backups, updating, other ways to install, security, and the
  maintainer's guide.
- [`SPEC.md`](SPEC.md): the app's specification, with schema, glucose math,
  security model and per-screen behaviour.
- [`AGENTS.md`](AGENTS.md): the working rules for AI coding agents, and a good
  read for people too. If you build with an agent, point it here first.
- [`lib/reference/NIGHTSCOUT-DATA.md`](lib/reference/NIGHTSCOUT-DATA.md) and
  [`lib/reference/BEACON-DATA.md`](lib/reference/BEACON-DATA.md): what a real
  Nightscout returns, and what Trio, Loop and AndroidAPS send to Diaberry.

## Developing

You never need a real Nightscout, a phone or real data to work on Diaberry. The
stack is listed at the end of this page.

```sh
bin/setup
bin/rails dev:seed_synthetic DAYS=120
bin/rails server
```

The branch and release flow is in the
[maintainer's guide](docs/guide/maintainers.md).

## License

Diaberry is free software: you can redistribute it and modify it under the
terms of the GNU Affero General Public License as published by the Free
Software Foundation, either version 3 of the License, or (at your option) any
later version. The full text is in [`LICENSE`](LICENSE).

In plain words, you may use it, host it yourself, study it, change it and share
it, for any purpose. If you only run it for yourself, nothing is asked of you.
If you pass on a changed copy, or run a changed copy as a service other people
reach over a network, you must offer those people your changes under the same
license. The license text is what binds, not this summary.

The vendored Figtree font keeps its own license; its notice is in
[`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md).

Diaberry comes as it is, with no warranty of any kind, in the words of the
license. It is not a medical device.

## Contributing and security reports

How to set up, test and send a change is in [`CONTRIBUTING.md`](CONTRIBUTING.md).
Security problems go through the private route described in
[`SECURITY.md`](SECURITY.md), not through public issues.

## Tech stack

Diaberry is a small, plain Rails app, on purpose.

- **Language and framework:** Ruby 3.4 on Rails 8.1, using the standard Rails
  parts. The only extras are passkeys, QR codes, zip files and image resizing.
- **Data:** SQLite, one database file that is easy to back up. Background jobs
  and caching use Rails' own Solid Queue and Solid Cache, so there is no Redis and
  no separate database server.
- **What you see:** Hotwire (Turbo and Stimulus), with no Node and no JavaScript
  build step. Charts are drawn on the server as SVG. The Figtree font ships with
  the app, so nothing loads from other websites.
- **Signing in:** WebAuthn passkeys.
- **Encryption:** Rails' Active Record Encryption for sensitive fields, and
  [age](https://github.com/FiloSottile/age) for backups.
- **Running it:** one Docker container, with Puma behind Thruster. The installer
  sets up automatic updates, and nightly backups once you have saved their key.
- **Quality:** Minitest, plus browser tests that drive a real browser and real
  passkey sign-ins. CI runs RuboCop, Brakeman, bundler-audit, importmap audit,
  ShellCheck and both test suites on every pull request.
