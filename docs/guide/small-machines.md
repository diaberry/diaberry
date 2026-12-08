# Small machines and Raspberry Pi

[Back to the README](../../README.md)

For a machine with **1 GB to about 2 GB of memory**: a Raspberry Pi 3, 4 or 5, or a
small rented server. It is the same installer and the same command as in
[Install on a server or a Mac](install.md). The difference is a lighter layout,
which the installer offers you when it sees a machine this size.

## Which machines

- **Raspberry Pi 3, 4 and 5:** yes, on the 64-bit Raspberry Pi OS.
- **A server with 1 GB:** yes.
- **Raspberry Pi Zero 2 W:** no. It has 512 MB, and a machine with 512 MB does
  not work: in our test the system killed the app again and again, and every
  page failed.
- **Raspberry Pi 1, 2 and the original Zero:** no. They are 32-bit only.

## Use the 64-bit system

Diaberry is built for 64-bit systems only. On a Pi that means the 64-bit
Raspberry Pi OS (the system that used to be called Raspbian); the Lite version,
with no desktop, is plenty. Raspberry Pi Imager lists it as "Raspberry Pi OS
(64-bit)". To check what a Pi is running now:

```sh
uname -m
```

`aarch64` is right. `armv7l` is the 32-bit system: write the 64-bit one to the
card and install again. The installer stops with a message instead of failing
later.

## Keep the diary off a worn-out SD card

Diaberry writes to its database every few minutes and takes a backup every night. A plain
SD card is slow for that and wears out. A USB SSD is the better home for it (on a
Pi 5, an NVMe drive). A five-year diary is about 300 MB and each nightly backup
about the same, so keep a copy somewhere else too: [Backups](backups.md) shows
how, step by step.

## Reach it with Tailscale

A Pi at home is best reached over Tailscale, the second choice in the installer.
Nothing is opened on your router, and only your own devices can see it.

## Install

The same command as the main guide, in a terminal on the Pi:

```sh
curl -fsSL https://raw.githubusercontent.com/diaberry/diaberry/main/script/install | sudo bash
```

On a machine with less than about 2 GB the installer says how much memory it
found and asks one question, **"Use the lighter mode?"**. Yes is the default, and
is what a Pi 3 or a 1 GB server wants. It is described below.

## The lighter layout: one process instead of six

Out of the box Diaberry runs as six Ruby processes: the web server's manager and
its one worker, and four for the background work (the five-minute Nightscout
check, the history import, the nightly clean-up). The lighter layout is one
process that does all of it, set by `DIABERRY_LOW_MEMORY=1` in the env file.

**The installer asks only a small machine.** A machine with 2 GB or more is never
asked, and an update never turns it on. Only `1`, `true`, `yes` or `on` count:
`0`, `false` and an empty value leave everything as it was.

**What it is for:** stretching a 1 GB machine. With a five-year diary (1,800 days),
the app's real memory use at rest went from about 280 MB to about 160 MB, and after
the screens had been opened a while from about 520 MB to about 360 MB. Pages were
as fast as before: opening the 90-day Patterns screen took the same time to within
the spread between runs (about 0.7 seconds either way), and so did every other
screen.

**What it is not:** a fix for 512 MB. A machine that small has no room for the
operating system and the screens either way (see "What it needs" in the
[operating guide](operating.md)).

**What it costs.** It was measured on a laptop-sized virtual machine, so read these
as the direction and not as promises:

- *The first import of your history gets slower while the app is in use.* The
  pages and the import now share one processor core instead of two. With one
  person browsing during a 1,800-day import it took 4 minutes 10 seconds instead
  of 3 minutes 45, and the slowest 90-day Patterns pages were about a quarter
  slower. With four people pressing the heaviest screens without stopping it
  took 13 minutes instead of 3.5, while the pages stayed within 17 % of
  their speed. Nothing breaks; leave the app alone for the few minutes the first
  import takes.
- *The five-minute check runs a little later when the app is busy:* about 3 seconds
  after its time during a heavy spell (once 16 seconds), instead of about 1. It
  never missed one in a 40-minute test.
- *If the system kills the app, it kills everything at once.* On the default layout
  a kill of the web server's worker, the bigger of the two, leaves the import
  running and the pages are back in a couple of seconds. With one process the
  import goes down with it. Docker starts the app again at once and nothing in
  your diary is lost. The app notices that the import stopped about a quarter of
  an hour later, and the next regular check carries it on from where it stopped
  (in one test run: going again 17 minutes after the kill, finished at 20); until then new
  readings and the history button wait. The default layout does the same if it is
  the job process that gets killed. Stopping on purpose (an update, a restart of
  the machine) is the same on both: the import carries on where it was.

**On a slow processor,** the 90-day Patterns screen is the one you will feel: about
15 seconds in a rough test that imitated one core of a Pi Zero 2 W, under a second on
a laptop. A Pi 4 or 5 should be faster than that test. The diary and a single day
stay quick.

## Already installed? Turn it on by hand

The installer only asks during a fresh install. In an install made earlier, add the
line to the env file (`/etc/diaberry/env`; on a Mac `~/.config/diaberry/env`), then
make the container read it again. The next update that brings a new version does
this by itself. To do it now, remove the container with `docker rm -f diaberry`
(your diary lives in the Docker volume and is not touched) and run the install
command again: it keeps the line, and your secret, as written. Without Docker, set
the variable beside `SOLID_QUEUE_IN_PUMA` (in the systemd unit in
[Other ways to install](other-installs.md), a line
`Environment=DIABERRY_LOW_MEMORY=1`) and restart. It only takes effect together
with `SOLID_QUEUE_IN_PUMA=true`; without that, it makes the web server a single
process and leaves the background work where you run it.

**Seeing that it took.** `docker logs diaberry | grep "Puma starting"` says
`Puma starting in single mode` (the default says `cluster mode`), and the line
`Started Supervisor(async)` replaces `Supervisor(fork)`. To go back, remove the
line and recreate the container the same way.

**Not tried:** a 2 GB machine, eight or more people at once while an import runs,
the first import plus heavy browsing on a whole 1 GB machine with this layout, and
Default mode (your phone uploading straight to Diaberry).
