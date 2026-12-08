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

Looping takes most of the work out of diabetes. What it leaves behind is a
mountain of numbers, and one question: *why was today like that?*

Diaberry reads what your loop records and turns it into something you can take in
at a glance, even on the days you would rather not think about diabetes at all.

- **See how every day went.** One tile per day, showing how much of it you spent
  in range.
- **Find out what to change.** Patterns in your days, and whether the change you
  tried made a difference.
- **Remember what you changed.** A sheet you keep of your loop's settings, with a
  timeline of why you changed them.
- **Be ready for your appointments.** Your questions, what they told you, and a
  clinic summary to print or save as a PDF.
- **Share with the people who worry about you.** Family follow along in their own
  follower app. They see glucose, insulin and carbs, never your notes.

Diaberry is made for one person: you. It runs on a server of your own, nothing
leaves it unless you choose to share, and there is nobody else's data on it.

> **Not for pens.** Diaberry is for people with type 1 diabetes who use a looping
> app. It works with Trio, Loop and AndroidAPS, which upload what your loop
> records. If you inject with pens (MDI), there is nothing for it to read. Pens are
> not supported and are not planned, and there is no waitlist. The code is open, so
> you are welcome to add support yourself.

> **Please read this.** Diaberry is not a medical device and not medical advice.
> It shows what your loop recorded and points out patterns. Do not change your
> therapy because of something you see here without talking to your care team. It
> comes as it is, with no promise that it is complete or right.
>
> Diaberry works with Nightscout, Loop, Trio and AndroidAPS. They are the work of
> other creators, and none of them made Diaberry or are involved in it.

## Works with the loop you already use

Trio, Loop and AndroidAPS upload straight to Diaberry, the way they would to a
Nightscout. The apps your family use to follow you read from it the same way.
Already run a Nightscout? Keep it. Diaberry can read it, and it never writes to it.

There are two modes, and you can switch between them at any time:

- **Default.** Diaberry *is* the Nightscout your app uploads to. This is the one to
  want: sharing with followers (which needs an address your people can reach) and
  the Therapy tab need it.
- **Sidecar.** Diaberry reads a Nightscout you already run, every five minutes. It
  is the way to try Diaberry without changing anything.

Diaberry is a separate app. It speaks Nightscout's language so that your loop and
the apps your family use work with it as they are.

## Get started

You need:

- A machine with **2 GB of RAM or more**, Linux or macOS: a rented server (a VPS),
  a Mac mini in a cupboard, or a home server. [Where to run it](docs/guide/install.md)
  has an example of each. With less, down to 1 GB, or on a Raspberry Pi, see
  [small machines](docs/guide/small-machines.md).
- A domain name pointing at it, **or** Tailscale, or neither, on localhost.
- Docker. The installer offers to install it for you.
- A looping app that uploads to a Nightscout (Trio, Loop or AndroidAPS), **or** a
  Nightscout you already run.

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
the old version back if the new one does not answer), and shows you your backup
recovery key **once**. Save it in your password manager: no backup can be opened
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
  can be opened without your recovery key. Copy them off the server and a lost
  server does not mean a lost diary.
- **Releases are sealed.** Every image is signed in the project's build, and your
  machine checks the signature before it runs anything new: an update that is not
  the project's own is refused and your running Diaberry is left alone. (An image
  you build yourself says so with `--allow-unsigned`. The signature is a classical
  one, not post-quantum.)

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
