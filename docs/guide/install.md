# Install on a server or a Mac

[Back to the README](../../README.md)

This is the main way to install Diaberry, for any Linux server or Mac with **2 GB
of memory or more**. In practice that is one of these:

- a **Mac mini** left on in a cupboard,
- a **rented server** (a VPS) from a provider such as Hetzner or DigitalOcean,
- a **home server**: a mini PC, or a virtual machine on a homelab.

Any provider or brand works; these are only examples. Less than 2 GB, or a
Raspberry Pi? Read [Small machines and Raspberry Pi](small-machines.md): it is
the same installer and the same command, with a lighter layout.

## Is my machine fine?

- **A 64-bit system.** Intel or AMD, or 64-bit ARM (an Apple-silicon Mac, a
  Raspberry Pi 3, 4 or 5 on the 64-bit system, an ARM server). Run `uname -m`:
  `x86_64`, `aarch64` and `arm64` are fine, `armv7l` is not. The installer stops
  and says so on a 32-bit system.
- **2 GB of memory or more.** Down to 1 GB works with the lighter layout.
- **Linux with systemd** (Debian, Ubuntu, Raspberry Pi OS and the like), or
  **macOS**. The installer uses systemd, or launchd on a Mac, for the daily
  update and the nightly backup.
- **A few gigabytes of free disk.** A five-year diary is about 300 MB; each
  nightly backup is about the same, and the last week of them is kept.
- **Docker.** If it is missing, the installer offers to install it (on a Mac,
  OrbStack through Homebrew).

## The install, and how you will reach it

One command, in a terminal on the machine (over SSH for a server):

```sh
curl -fsSL https://raw.githubusercontent.com/diaberry/diaberry/main/script/install | sudo bash
```

(On a Mac, leave off the `sudo`.) It asks how you will open Diaberry. What most
people pick:

- **A rented server:** a public domain, or Tailscale if you would rather have
  nothing public.
- **A Mac mini or a home server:** Tailscale. Nothing is opened on your router,
  and only your own devices can see it.
- **A laptop you are only trying it on:** just this machine.

The README explains the three. The address you confirm is permanent.

## An example of each

**A rented server.** Make a small Linux server (Debian or Ubuntu) with 2 GB or
more, and log in over SSH. For a public address, point a domain at the server
*before* you install; the installer checks it as well as it can, and Diaberry
gets its own certificate. Run the command and choose the public domain. Some
providers have a firewall of their own in front of the server: open ports 80 and
443 there too.

**A Mac mini at home.** Run the command without `sudo`. If Docker is missing, the
installer offers OrbStack. Choose Tailscale. Two things are the Mac's own to look
after: **turn off automatic sleep** in System Settings (a Mac that sleeps cannot
answer your phone), and set OrbStack to **start at login**, so Diaberry comes
back after a restart.

**A home server or a homelab machine.** Install a current Debian or Ubuntu
server, log in, run the command with `sudo` and choose Tailscale. If something
else already uses ports 80 and 443 (a reverse proxy, a NAS), the public domain
choice will not work, because Diaberry wants both ports to itself. Choose
Tailscale, or see [Other ways to install](other-installs.md) for running it behind
your own proxy.

## After it is installed

It ends with a private link to the setup wizard. Do the setup on a computer, and
then register a second passkey. [Setting up and signing in](signing-in.md) has
the rest.
