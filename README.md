<p align="center">
  <img src="docs/guide/img/logo.png" width="96" height="96" alt="Diaberry">
</p>

<h1 align="center">Diaberry</h1>

<p align="center">
  <b>Looping takes most of the work out of diabetes.<br>
  What it leaves behind is a mountain of numbers,<br>
  and two questions: <i>why was today like that?</i> and<br>
  <i>am I getting better or worse?</i></b>
</p>

<p align="center">
  Diaberry turns your loop's numbers into one tile per day, the patterns behind<br>
  them, and a summary to bring to your clinic. It runs on a server that is only<br>
  yours.
</p>

<p align="center">
  <a href="https://diaberry.org">Website</a> ·
  <a href="https://diaberry.org/handbook">Handbook</a> ·
  <a href="#get-started">Get started</a> ·
  <a href="#yours-and-only-yours">Privacy</a> ·
  <a href="#license">License</a>
</p>

<p align="center">
  <a href="https://github.com/diaberry/diaberry/actions/workflows/ci.yml"><img src="https://github.com/diaberry/diaberry/actions/workflows/ci.yml/badge.svg" alt="CI status"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-AGPL--3.0--or--later-blue" alt="License: AGPL-3.0-or-later"></a>
</p>

![Three months of days in Diaberry. Each tile shows how much of that day was in range, and the tags you gave it](docs/guide/img/diary.png)

<sub>Made from synthetic data. The other screens are at [diaberry.org](https://diaberry.org).</sub>

**Is this for you?** Yes, if you have type 1 diabetes, loop with Trio, Loop or
AndroidAPS, and want to understand your days. Diaberry reads what your loop records
and turns it into something you can take in at a glance, even on the days you would
rather not think about diabetes at all.

- **How did the week go?** Every day is a tile showing how much of it you spent in
  range. Tag the days with what was going on, and months fit on one screen.
- **Why does this keep happening?** Diaberry points out what repeats in your days:
  weekends against weekdays, lows after a big bolus, a climb every morning. When
  you try a change, it shows whether it made a difference.
- **What did I change last time, and why?** A sheet you keep of your loop's
  settings, with a timeline of every change and the reason for it.
- **What do I ask at the clinic?** Write your questions down as they come, note what
  they told you, and take a clinic summary with you as a PDF.
- **Can the people who worry about me see I'm okay?** Family follow along in their
  own follower app. They see glucose, insulin and carbs, never your notes.

Diaberry is made for one person: you. It runs on a server of your own, nothing
leaves it unless you choose to share, and there is nobody else's data on it.

> **Not for pens.** Diaberry is for people with type 1 diabetes who use a looping
> app. It works with Trio, Loop and AndroidAPS, which upload what your loop
> records. If you inject with pens (MDI), there is nothing for it to read. Pens are
> not supported and are not planned. The code is open, so you are welcome to add
> support yourself.

> **Please read this.** Diaberry is not a medical device and not medical advice.
> It shows what your loop recorded and points out patterns. Do not change your
> therapy because of something you see here without talking to your care team. It
> comes as it is, with no promise that it is complete or right.
>
> Diaberry works with Nightscout, Loop, Trio and AndroidAPS. They are the work of
> other creators, and none of them made Diaberry or are involved in it.

## Nothing new for your loop to learn

Trio, Loop and AndroidAPS already know how to upload to a Nightscout. Give them
Diaberry's address where the Nightscout address went, and they carry on as before.
The apps your family use to follow you read from Diaberry the same way. Already run
a Nightscout? Keep it. Diaberry can read it, and it never writes to it.

There are two ways to get your numbers in, and you can switch between them at any
time:

- **Your loop uploads to Diaberry.** Diaberry *is* the Nightscout your app uploads
  to. This is the one to choose: sharing with followers (which needs an address
  your people can reach) and the Therapy tab need it. In the app it is called
  Default.
- **Diaberry reads your Nightscout.** Diaberry reads a Nightscout you already run,
  every five minutes. It is the way to try Diaberry without changing anything. In
  the app it is called Sidecar.

Diaberry is a separate app, not a copy of Nightscout. It follows the same API
conventions, so your loop and the follower apps your family use work with it as
they are.

## Get started

There are three ways to run Diaberry. Pick the one that sounds like you.

### On Railway, with nothing to look after

The easy way, for anyone who would rather not run a server. You need a Railway
account on the **Hobby plan** ($5 a month, which includes $5 of usage) and a
computer. Railway looks after the server. Press the button, wait for it to finish,
and Diaberry is running in a Railway project that only you own. No terminal, no
Docker.

[![Deploy on Railway](https://railway.com/button.svg)](https://railway.com/deploy/diaberry)

1. **Open your Diaberry's address.** It asks for a setup code. In your Railway
   project, click Diaberry, then **Variables**, and copy `SETUP_CODE`. It stops a
   stranger from setting up your Diaberry before you do.
2. **Paste it, answer a few questions, and make a passkey.** Do this on a computer,
   not a phone. Diaberry has no passwords, only passkeys, so register a second one
   afterwards (Profile → My passkeys → Add a passkey) and losing a device will not
   lock you out.
3. **Save your backup key.** Diaberry shows it once. Put it in your password
   manager. Railway's Hobby plan does not back up volumes, so every night Diaberry
   locks a copy of your diary and keeps the last week of them. They sit on the same
   disk as your diary, so they protect you from a mistake, not from losing the
   disk, and nothing can open them without the backup key.

### On a rented server, a cloud machine or a Mac mini

You need:

- A machine with **2 GB of RAM or more**, Linux or macOS: a VPS from any cloud
  provider, a Mac mini in a cupboard, or a home server. [Where to run
  it](docs/guide/install.md) shows how to set up each one.
- A domain name pointing at it, **or** Tailscale, or neither, on localhost.
- Docker. The installer offers to install it for you.
- A looping app that uploads to a Nightscout (Trio, Loop or AndroidAPS), **or** a
  Nightscout you already run.

**Want Diaberry extra secure, so that only your devices can open it?** There is a
way: Tailscale. It makes a private network out of your own devices, and nothing is
on the public internet. Set it up first:

1. Put Tailscale on the machine and sign in. On a Mac, use the Tailscale app. On
   Linux, run `curl -fsSL https://tailscale.com/install.sh | sh`, then
   `tailscale up`.
2. Put Tailscale on your phone too. Anyone you share with needs it as well.
3. Run the installer below and choose **Over Tailscale**.

For extra safety, close the machine's public ports at your provider's firewall
before you install. Check first that you can still reach the machine over
Tailscale. Any AI assistant can show you how.

One command, about a minute:

```sh
curl -fsSL https://raw.githubusercontent.com/diaberry/diaberry/main/script/install | sudo bash
```

(On a Mac, leave off the `sudo`.) The installer asks how you will reach Diaberry:

1. **On a public domain.** It gets its own Let's Encrypt certificate, and needs
   ports 80 and 443 to itself.
2. **Over Tailscale.** Private to your tailnet, nothing public at all. The safest
   default.
3. **Just this machine.** For trying it out on localhost.

The address you confirm is permanent: **changing it later invalidates every
passkey.**

Then it starts Diaberry, turns on daily automatic updates (a snapshot first, and
the old version back if the new one does not answer), and shows you your
backup key **once**. Save it in your password manager: no backup can be opened
without it. Nightly backups switch on once you have saved the key and pressed
Enter. (An install with no terminal cannot show a key, so it leaves backups off
until you run `diaberry-backup` once yourself.)

It ends with a private link to the setup wizard. Bots watch for new certificates,
so until you open that link, anyone else who finds your address sees a closed
door. Lost it? It is in the server log: `docker logs diaberry`.

Do the setup on a computer, because the wizard is made for a keyboard. Diaberry
has no passwords, only passkeys, so **register a second one** afterwards (Profile →
My passkeys → Add a passkey) and losing a device will not lock you out.

You get the **stable** version, which only changes when a release has proven itself.
Willing to try new versions early, and report what breaks? The
[edge channel](docs/guide/operating.md#channels-stable-and-edge-for-testers) is for
testers, and says how to join.

Setting up, signing in, sharing, backups, updating and other ways to install are in
the [handbook](https://diaberry.org/handbook).

### On a small computer, like a Raspberry Pi

A Raspberry Pi 3, 4 or 5 (on the 64-bit Raspberry Pi OS), or a server with 1 GB of
memory, runs Diaberry in a lighter mode. It is the same installer and the same
command, in a terminal on the Pi, and it offers the lighter mode when it sees a
machine this size. A Pi at home is best reached over Tailscale, so the steps above
fit it well:

```sh
curl -fsSL https://raw.githubusercontent.com/diaberry/diaberry/main/script/install | sudo bash
```

[Small machines and Raspberry Pi](docs/guide/small-machines.md) says which Pis work
and which do not, and why to keep the diary on an SSD rather than an SD card.

## Yours, and only yours

Your diabetes data is some of the most personal data there is. Diaberry runs on a
server you control, and nothing leaves it. You sign in with a passkey, the way you
unlock your phone, so there is no password to steal or reuse.

### Security, in short

- **Nothing is sent anywhere.** No analytics, no CDNs, no telemetry, no error
  reporting. The only outbound requests Diaberry makes are to the Nightscout
  address you gave it. (Two links in Profile → I need help lead out, to the
  handbook and the bug form; your browser follows one only if you click it.)
- **Who you are is encrypted.** Your name, date of birth, Nightscout secret,
  everything you write, and the names of the people you share with are encrypted
  in the database. Your glucose, insulin and carb numbers are not encrypted one by
  one, because Diaberry adds them up across years to draw every screen. Use an
  encrypted disk.
- **Backups are encrypted.** Nightly, with post-quantum encryption, and no backup
  can be opened without your backup key. Copy them off the server and a lost
  server does not mean a lost diary.
- **Releases are sealed.** Every image is signed in the project's build, and your
  machine checks the signature before it runs anything new: an update that is not
  the project's own is refused and your running Diaberry is left alone. On Railway,
  which pulls the image itself, that check cannot run. (An image you build yourself
  says so with `--allow-unsigned`. The signature is a classical one, not
  post-quantum.)

**The honest limit.** Diaberry is encrypted against a stolen disk and against
leaked backups. It is **not** encrypted against your hosting provider or anyone
with root on the server. To work out your time in range, your patterns and your
reports, the server has to read your numbers, and the key that unlocks the
encrypted fields lives on the same machine. Backups you have copied off the server
stay private even from your provider. To take the provider out of the picture
altogether, run Diaberry on hardware you physically own (a mini PC or a Raspberry
Pi with 1 GB of RAM or more, behind your own router) and reach it over Tailscale.
If you need a provider who genuinely cannot read your data, you need a different
architecture than this one.

The whole picture is in the handbook, under security. To report a problem, see
[`SECURITY.md`](SECURITY.md).

## Learn more

- **[diaberry.org](https://diaberry.org)**: what Diaberry does, with pictures of
  every screen.
- **[Official Handbook](https://diaberry.org/handbook)**

## For developers

Diaberry is a small, plain Rails app: Ruby 3.4 on Rails 8.1, SQLite, Hotwire with
no Node build step, and one Docker container. You never need a real Nightscout, a
phone or real data to work on it.

```sh
bin/setup
bin/rails dev:seed_synthetic DAYS=120
bin/rails server
```

- [`CONTRIBUTING.md`](CONTRIBUTING.md): how to set up, test and send a change.
  Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md).
- [`SPEC.md`](SPEC.md): the specification, with schema, glucose math, security
  model and per-screen behaviour.
- [`AGENTS.md`](AGENTS.md): the working rules for AI coding agents, and a good read
  for people too. If you build with an agent, point it here first.
- [`lib/reference/NIGHTSCOUT-DATA.md`](lib/reference/NIGHTSCOUT-DATA.md) and
  [`lib/reference/BEACON-DATA.md`](lib/reference/BEACON-DATA.md): what a real
  Nightscout returns, and what Trio, Loop and AndroidAPS send to Diaberry.
- [`CHANGELOG.md`](CHANGELOG.md): what changed in each version.
- [`docs/guide/`](docs/guide/README.md): the guide as plain files in this repo,
  including the maintainer's guide for the branch and release flow.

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
