# The Diaberry guide

The README covers what Diaberry is and how to get it running. These pages are the
detail, for when you need it.

| Page | What is in it |
|---|---|
| [Install on a server or a Mac](install.md) | The main way to install, for any Linux server or Mac with 2 GB or more: a rented server, a Mac mini, a home server. What to check first, how you will reach it, and an example of each. |
| [Small machines and Raspberry Pi](small-machines.md) | Machines with 1 to 2 GB of memory: which Raspberry Pis work, the 64-bit system, storage, and the lighter layout the installer offers. |
| [What Diaberry shows you, in detail](features.md) | Every screen, the careful version: what Patterns and experiments say and do not say, your loop's own numbers, and the Therapy sheet. |
| [Setting up and signing in](signing-in.md) | The first-run wizard, passkeys, a second passkey, and getting back in when every passkey is gone. |
| [Where the data comes from](data-sources.md) | Default and Sidecar in full: switching between them, what turning Nightscout off turns off, and how Sidecar polls. |
| [Sharing](sharing.md) | Follower links for people and devices, what a share can and cannot do, reachability, and what a reverse proxy sees. |
| [Backups, export and moving house](backups.md) | Going back to an earlier night, keeping a copy that survives a lost server (rsync and rclone, step by step), the password-locked full backup for moving to a new server, the backup key, and deleting your account. |
| [Updating and everyday operation](operating.md) | What the machine needs, automatic updates and rollback, the `diaberry-*` commands, pausing, uninstalling, and reporting a problem. |
| [Other ways to install](other-installs.md) | Building your own image, and running without Docker (systemd and nginx). |
| [Security: what is actually true](security.md) | What is encrypted and what is not, who can read your data, and why there is no end-to-end encryption. |
| [Maintainer's guide](maintainers.md) | Development, the branch and release flow, design tokens, and the home-screen icon. |

The app's specification is [`SPEC.md`](../../SPEC.md). The working rules for AI
coding agents are in [`AGENTS.md`](../../AGENTS.md). How to send a change is in
[`CONTRIBUTING.md`](../../CONTRIBUTING.md).
