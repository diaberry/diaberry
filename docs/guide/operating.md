# Updating and everyday operation

[Back to the README](../../README.md)

## What it needs

- **Memory: 1 GB of RAM or more; 2 GB is comfortable.** In a test with a
  five-year diary the app took about 230 MB idle (it is six processes that share
  most of it), and at most about 730 MB with eight clients at once on the
  heaviest screens (taken before Patterns stopped holding on to what it had
  built, and not repeated since). Opening the 90-day Patterns screen twelve times
  in a row, in a test with a one-year diary, took the main process to about
  290 MB and no further. A whole machine with 1 GB ran all of that. **A machine
  with 512 MB does not work:** there the system killed the app again and again,
  and every page failed.
- **The heavy moments.** The first import of your history (a few minutes, about
  200 to 250 MB of its own) and the 90-day Patterns screen, which makes the app
  about 100 MB bigger over its first handful of visits and then stops growing. On
  a 1 GB machine, leave Patterns alone while the first import is running; that
  advice comes from a test made before Patterns stopped holding on to what it
  builds, and has not been repeated.
- **A smaller footprint, for a small machine.** A setting runs Diaberry as one
  process instead of six, which in the same test took about 120 to 160 MB less
  real memory and showed pages just as fast. The installer offers it on a machine
  with less than about 2 GB, and never on a bigger one, because it has costs (the
  first import slows down while the app is in use, and a kill by the system takes
  everything down at once). See
  [Small machines and Raspberry Pi](small-machines.md#the-lighter-layout-one-process-instead-of-six).
  It stretches a 1 GB machine a little; it does not make 512 MB work.
- **Swap** keeps a small machine alive but writes a great deal. On an SD card it
  is slow and wears the card, so do not plan around it.
- **CPU:** any 64-bit machine; the image is published for amd64 and arm64. On a
  slow board the 90-day Patterns screen is the one you will feel: about 15
  seconds in a rough test that imitated one core of a Pi Zero 2 W, under a
  second on a laptop. The diary and a single day stay quick.
- **Disk:** a five-year diary is roughly 300 MB. Each nightly backup is about
  the same size, and the last week of them is kept.

## Updating

Installs made by the install script update themselves: a daily timer
pulls the release channel, checks that the new version carries the
project's signature ([sealed releases](#sealed-releases)), and on a new
version takes a consistent pre-update snapshot **first** (no snapshot, no
update), then swaps the
container, waits for it to answer, and puts the old version back by
itself if the new one does not. You do nothing, and Profile → About
says which channel you are on, when the app last changed and when it was
last checked, read from two local files. The app itself never checks
anything over the network. If an update fails it says so there too: that
the update didn't go through, that you are still on the version you
had, that your data is safe, and that it tries again tonight.

The same place says whether the nightly backup is happening: **"Backup made
last night"**, on a normal night joined to the check as "Backup made last night
(updates checked last night)", or **"Last backup made on 22 November"** once the
newest one is more than three days old, or **"No backup yet"** with how to
start. When the newest backup is locked with a post-quantum key, the first line
says so: "Backup made last night with post-quantum encryption". If backups are
not on yet or have stopped, a card at the top of Profile says so as well. [Backups](backups.md#how-diaberry-tells-you) has the details.

On a Mac, one case cannot mend itself. launchd runs the timers with a PATH
that has no `docker` in it, and the helpers now add the usual places (Homebrew,
Docker Desktop, OrbStack) to their own. An install whose updater was already
failing for that reason cannot fetch the fix, because fetching it is the update
that fails. If About says "Last checked on" with a date more than three days
back, run `diaberry-update` once yourself from a shell, where `docker` is
found; from then on the timers work. The installer's own jobs now write to
`~/Library/Logs/diaberry-update.log` and `diaberry-backup.log`, which is where
to look first.

The `diaberry-*` commands below are kept current by the same run. They
live on the machine rather than in the app, and an updater that predates a
feature cannot report it, so each run takes the helpers out of the container it
just checked, replacing only the ones already installed and keeping the
previous copy beside them as `.bak`. If the machine will not let it write there
it says so and carries on updating.

```sh
diaberry-update --status      # what happened last, and when it runs
diaberry-update               # check and apply right now
diaberry-update --off         # opt out of automatic updates (--on undoes it)
diaberry-update --rollback    # yesterday's version and data, after a confirm
diaberry-update --seal        # is what is running carrying the project's signature?
diaberry-update --channel     # stable (the default) or edge
```

Migrations run on boot. There is no update button in the app, on purpose.

### Channels: stable, and edge for testers

**Stable is what you get, and what almost everyone should keep.** It is the
default, and it changes only when the maintainer ships a numbered release: a
version that has already run on edge (the maintainer's own diary follows it) and
is safe to apply unattended. Bug fixes do not arrive in it one at a time. They
wait for the next release. The one thing that may come ahead of the usual
rhythm is a security fix.

**Edge is for testers.** It is the next release before it is a release: every
commit that passed the project's checks, running on real diaries, which is the
only place a mistake in a new version shows before everyone else has it. Expect
it to change often and to be wrong sometimes. Do not follow edge with a diary
you would be upset to see misbehave for a day.

To become a tester:

1. Make sure the nightly backups are on (`diaberry-backup`), and that you have
   saved the recovery key. This is the one rule.
2. Install with `--channel=edge`
   (`curl -fsSL https://raw.githubusercontent.com/diaberry/diaberry/main/script/install | sudo bash -s -- --channel=edge`),
   or, on an install you already have, run `diaberry-update --channel edge`.
   Profile → About then reads "Edge version".
3. Use it as you normally would, and when something looks wrong, say so: the
   [issue tracker](https://github.com/diaberry/diaberry/issues) is the place.
   Say the version Profile → About shows and what you were doing, and leave out
   anything that is in your diary.

`diaberry-update --channel stable` takes you back. It swaps the program, not
your data: anything a newer edge version changed in your diary stays changed,
so keep the backups on while you test.

Switching channel happens in two steps. `diaberry-update --channel edge` changes
the setting and the channel Profile → About shows at once; the app itself moves
to the other image on the next update run, tonight's or `diaberry-update` now.

The branches those channels are built from, and how a change travels from the
maintainer's laptop to stable, are in the [maintainer's guide](maintainers.md#releasing).

### Sealed releases

Every Diaberry the project publishes is signed in its build with a key only
the maintainer holds, and your machine checks that signature **before it runs
anything new**: the installer before the first start, the updater before it
takes a snapshot or touches the running container. If the signature is not the
project's, nothing happens: the Diaberry you have keeps running, untouched, and
your data is not read, copied or moved. The check needs the internet (it asks
ghcr.io, where the signature is kept, and pulls a small signature checker from
there, pinned to one exact version) and uses no account of yours. It records
nothing about you.

What you may see, and what to do:

- **"Signature checked: this is the project's own build."** All as it should
  be. Nothing to do.
- **"Note: the new Diaberry has no valid signature from the project …
  DIABERRY_REQUIRE_SEAL=0 is set here, so this is only a note and the update
  goes ahead."** Someone put `DIABERRY_REQUIRE_SEAL=0` in this machine's
  `install.conf`, which turns the refusal off for this machine: the check
  reports and does not stop anything. Take the line out to have it refuse
  again.
- **"Not updating: the new Diaberry is not signed by the project, so I can't
  tell it is the real one."** The image the registry gave the machine has no
  signature from the project's key. You lose nothing: the current version keeps
  running and the updater tries again tonight. Most often this is a release
  that is only half published, and the next night fixes it. If it is still
  there after a day or two, ask on the issue tracker (Profile → *I need help*
  has the link) before doing anything else, and **do not switch the check off
  to get past it**: it is the one thing that says the update came from the
  project.
- **"Not updating: I couldn't check the new Diaberry's signature: …"** The
  check itself could not run, so nothing is known either way, and the update
  waits. The reason follows the colon. *Docker could not start the signature
  checker* usually means no connection to ghcr.io or a Docker that needs a
  sign-in it does not have; *the project's public key is missing* means
  `cosign.pub` is not beside `install.conf` (`/etc/diaberry` on Linux,
  `~/.config/diaberry` on a Mac). The updater takes it from the Diaberry that
  is running here the next time it can, so this mends itself on a normal
  machine; if it does not, copy the file `script/cosign.pub` from the
  project's page on GitHub to that place under the name `cosign.pub`. Run
  `diaberry-update` by hand to watch it and see the reason fresh.
- **The same refusal at install time ("Not installing …").** Nothing was
  started. The reasons are the same; run the same command again once the
  connection is back.

`diaberry-update --seal` asks the same question of what is running right now,
without updating anything, and exits non-zero when the answer is not "sealed",
which makes it usable from a script.

**If you built the image yourself** (see
[Other ways to install](other-installs.md#from-source-forks)), it carries no
signature of the project's and never will, and you opt out on purpose: run the
installer with `--allow-unsigned`, or put `DIABERRY_ALLOW_UNSIGNED=1` in
`install.conf` (the installer writes it for you when you pass the flag). Every
run then prints, loudly, that it is not checking who built the image. It is a
decision to take nobody's word for it, so use it only for an image whose
origin you know. It also applies to a copy someone gave you on a USB stick:
there is no signature on that either.

**On a Mac with a private image** the check cannot use a login that Docker
keeps in the Keychain from inside its own checker, so the check of a *private*
registry image can say it could not check. The project's own image is public
and is not affected; for a private one of your own, use the opt-out above.

### Two ways to end up with an install that looks fine and is not

**Let the installer make the install.** On Linux it needs root (it says
so and stops otherwise) because the config, the helpers and the timers
go in places a user cannot write. A container started by hand, or by a
deploy script of your own, skips all three: no `diaberry-*` commands, no
daily timer, and nothing writing the status file the app reads. It runs,
it serves, it updates when you remember to. Nothing warns you, and
Profile → About goes on reporting whatever the last thing to write that
file said, or, if nothing ever did, Stable, because that is the default
and not because anything checked. The tell is the third line: a copy
that something reports to has a "Checked" line under the version and the
date, and one with no "Checked" line has nothing reporting to it. A
"Last checked on" with a date more than three days back means the same
thing a little later: the daily timer is off, or has stopped firing.

**Run the installed `diaberry-update`, never a copy in a checkout.** The
helpers keep themselves current out of the image, and they can only do
that to the copy that was installed: one run from a clone refreshes
nothing and says nothing, and the clone then ages quietly while the app
reports what it writes as fact. If you are unsure which you have,
`command -v diaberry-update` is the answer.

If Diaberry needs flags of its own (a Docker network it has to join, an
extra mount), put them in `DIABERRY_RUN_ARGS` in `install.conf` rather
than in a wrapper around the updater. The updater rebuilds the container
from that line alone, so anything kept anywhere else is lost on the next
update and on every rollback.

### Commands for the operator

A migration that adds something derived (a new number worked out from
readings you already have) leaves the days before it holding a default,
and they correct themselves the next time anything touches them. To stop
waiting and do the lot in one go:

```sh
bin/rails diaberry:recompute_all
```

It reads nothing over the network and changes no readings; it only
rebuilds the daily summaries the diary and the reports are drawn from.

**Travelling or moving.** Profile → *My time zone* → *Change time zone*
tells Diaberry you are on another clock: a trip with an arrival and a
return, or a move. The days in between are filed and drawn in that place's
time; your readings themselves never change, so a trip can be edited or
removed at any time and the days go back. A move dated long ago re-sorts
its days in the background, and Profile says so while it does.

The one thing the app deliberately does not do is change your *home* for
all of history: the fix for an account that was set up with the wrong
zone. That stays a command:

```sh
bin/rails 'diaberry:timezone[Europe/Oslo]'
```

Every reading is filed under a day by the clock you were on at the time.
To check that every one of them is where that rule puts it, without
writing anything:

```sh
bin/rails zones:verify
```

On a healthy install it ends with *0 rows would move*.

## Pausing it

Diaberry is built to run around the clock on a small server, but it does
not have to. To stop it while the machine does something else, and to
bring it back:

```sh
diaberry-stop
diaberry-start
```

Nothing is lost while it is paused; the data sits in its volume, and
syncing simply catches up on return. A nightly update or backup that
finds the app paused fails quietly and runs again the next night it is
awake. (On a Mac, the nightly timers also only run while you are logged
in.)

## Uninstalling

Run `diaberry-uninstall`, or re-run the installer and pick Uninstall
from its menu. It removes the app, the timers and the `diaberry-*`
commands, then asks, in so many words, whether your data should go
too. Your data, your encryption secret and the downloaded image are
kept unless you type `delete-my-data`, so a reinstall finds you exactly
as you were. Unattended, `diaberry-uninstall --purge-data --yes`
deletes everything without questions.

## Reporting a problem

If something in Diaberry is broken, **Profile → I need help → Report a
problem** opens the bug form on GitHub with the version already filled in. The
"Something went wrong" page carries the same link, and so does a save on Profile
that the server answered with an error. Diaberry never opens it itself: your
browser does, only when you click.

- **It is a public bug tracker.** Anyone can read what you post, and it is kept
  by one person who reads it when they can. Nobody is on call and nothing is
  promised in return: it is for telling the project that something is broken, not
  for getting an answer. These pages are written down so that you can look
  things up yourself.
- **Say what happened and what you expected.** Which screen, what you pressed,
  and what you saw instead. The version is the first line of Profile → About,
  and `docker logs diaberry` has the server's side of it if you are comfortable
  reading that.
- **Never paste your data.** No readings, no screenshots of your diary, reports
  or Therapy sheet, no notes, and not your server's address. If a picture is the
  only way to show it, redraw it or crop it down to the one control.
- **A security problem is not a public issue.** Report it privately, as
  [SECURITY.md](../../SECURITY.md) describes.
