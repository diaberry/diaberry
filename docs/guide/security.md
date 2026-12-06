# Security: what is actually true

[Back to the README](../../README.md)

**How your data is stored.** Diaberry keeps two kinds of data and treats them
differently.

**Who you are, and what you write, is encrypted.** Before Diaberry writes any of
these to its database it scrambles them, and it unscrambles them only when it
needs to show them to you:

- your name, date of birth and diagnosis date;
- the Nightscout address and secret;
- everything you write: your questions, what you asked at each visit and what was
  agreed, your experiments, your Therapy settings and your reasons for changing
  them;
- the names of the people you share with, and the links that reach them;
- the whole of what your loop uploads about itself.

This is Rails' built-in Active Record Encryption. The key comes from one secret,
`SECRET_KEY_BASE`, which lives in the server's environment and not in the
database. So a copy of the database file alone cannot be read for these fields.
The file plus the secret can.

**Your numbers are stored as plain numbers.** Glucose readings, insulin and carbs
sit in the database unscrambled. That is a deliberate trade: Diaberry adds them up
across years of data to draw every screen, and encrypting half a million rows
would make that far slower. They are protected instead by file permissions, by the
disk the server runs on (use an encrypted volume), and by encrypted backups.

**What that adds up to.** Someone who gets a copy of the database sees a long list
of glucose numbers without your name, date of birth or notes next to them.
Someone who gets a copy of a backup sees nothing at all without your recovery key.

**On the wire.** TLS everywhere, `force_ssl` with HSTS. A Content Security Policy
of `default-src 'none'` with no external hosts and no `unsafe-inline` anywhere:
fonts and JavaScript are vendored, and chart geometry lives in SVG attributes so
that no inline styles are needed. Where the other end can do it, the connection
also uses the newer "post-quantum" way of agreeing its key, in public mode and
when Diaberry calls your Nightscout, so that what is recorded today cannot be read
by a quantum computer later; every release is tested to still do so, and an older
phone or uploader that cannot is let in the usual way, on purpose, because an
upload that stops is the worse failure.

**Post-quantum encryption, where it matters.** Someone could record what travels
over the internet, or copy a locked file, today, and wait for a quantum computer
that can open it. That risk is about *encryption*, and two places are covered:

- **The connection.** On a Diaberry with its own public address, and when
  Diaberry calls your Nightscout, the key is agreed with a hybrid post-quantum
  method (the new one runs next to the old one, so it is no weaker than the old
  one alone) whenever both ends can do it. Nothing to switch on. An older phone
  or uploader that cannot is let in the usual way, on purpose, because an upload
  that stops is the worse failure.
- **The nightly backups.** New installs lock them with a post-quantum key. An
  older install keeps its classical key until you run `diaberry-backup
  --new-key` ([the backup key](backups.md#the-backup-key)). When the newest
  backup is locked the new way, Profile → About says so: "Backup made last night
  with post-quantum encryption".

**What is not post-quantum, and why that is acceptable for now.** Passkeys, the
HTTPS certificate and the signature on releases are classical, because the
industry does not offer post-quantum versions of them yet. They are signatures:
they prove who you are, or who built something, at the moment they are checked.
A quantum computer built in ten years cannot go back and use them against
traffic recorded today, the way it could open a stored secret. So the "copy it
now, open it later" risk is about encryption, which is covered above, and these
move to post-quantum versions when those exist. Diaberry makes no post-quantum
claim for the encryption of your fields inside the database, or for the
password lock on a `.berry` download.

**Sealed releases.** From the first sealed release on, every image the project
publishes is signed in its build with a key only the maintainer holds, and the
installer and the updater check that signature before they run anything new, so
an image that was swapped in the registry, or a tag moved to something else, is
refused and your running Diaberry is left alone; until that release the check
only reports. It uses the project's own key and no public log, so it records
nothing about you or the maintainer. It shows who
built an image, not that the code is free of bugs, and the signing key sits in
the project's GitHub secrets. The checker itself is a small container pulled
from the same registry (ghcr.io) as the app, pinned to one exact version; that
is one more thing the *machine* asks the internet for, never the app. More in
[Updating](operating.md#sealed-releases).

**Two more credentials, in Default mode.** The **upload password** your app
uses is never stored; what is kept is a hash of the two forms an app can send
it in, so a stolen database cannot be replayed as a login. Rotating it takes
effect immediately, and uploads stop until the new one is pasted in. **Share
tokens** are stored, encrypted, because the panel has to be able to show you an
address again; they are looked up by a hash of themselves. Neither is in your
export.

**In use.** Passkeys only. No passwords exist to phish or reuse. A sign-in lasts
30 days: the cookie is `Secure`, `HttpOnly`, `SameSite=Lax` and carries nothing
but a token, and the session it names is a row the server can see and delete.

**If a device is lost or stolen.** Profile → **Devices signed in** lists every
session (what it was read with, the address it came from, when it last asked
for a page) with **Revoke** on each one and **Sign out my other devices** under
the list. Revoking takes effect on that device's very next request, whatever its
cookie says. Removing a passkey signs out the sessions that credential opened,
and only those.

One honest limit, and it is worth knowing before you need it: a passkey stored
in iCloud Keychain is *one* credential shared across all your Apple devices, not
one per device. Deleting it locks you out too, and a new one syncs straight back
to the missing device. So the order that actually works is: **revoke the device
here first, then erase it or remove it from your Apple ID**. The second step is
the only one that takes the synced passkey away, and Diaberry cannot do it for
you.

**Five things ask for your passkey again**, even on a device that is already
signed in: downloading your data, adding or removing a passkey, deleting your
account, and making a new upload password (the one your AID app uploads with,
which can also read everything back). Someone holding your unlocked phone can
look at your glucose; they cannot walk off with five years of it, add a passkey
of their own that stays after you sign them out, lock you out, wipe you, or give
themselves a password that reads it from anywhere. The one exception is a
recovery link, whose device may have no working passkey to ask: see
[signing in](signing-in.md).

Rate limits on every sign-in and passkey endpoint, and the setup wizard needs a
link minted over SSH before it will open at all.

Authenticated pages are marked `private, must-revalidate`: the browser must ask
before showing one again, so it cannot paint your diary after you have signed
out. It may still keep the page in its own on-disk cache, which matters if the
machine itself is lost; that is what full-disk encryption on your laptop is
for.

**Nothing is sent anywhere.** No analytics, no CDNs, no telemetry, no error
reporting. The only outbound requests Diaberry ever makes are to the Nightscout
address you gave it.

The first-run tour (Profile → *Restart the tour*) adds nothing to this. It is
played on saved copies of Diaberry's own screens, over made-up days, in a frame
that the browser is told may not send a form or make a request. Nothing in it is
saved, and the one thing it keeps is that it is over.

Two links in Profile → I need help lead out, to the handbook and to the issue
form on GitHub. Diaberry never requests them: your browser does, only if you
click one, in a new tab, and it does not tell the other site where your server is (the
links carry `noopener noreferrer`). The issue form is opened with two things
filled in, the version Profile → About shows and the word *Profile*, and nothing
else. The "Something went wrong" page and a save on Profile that the server
answered with an error carry the same second link, so that a problem can be
reported from where it happened.

## Why not end-to-end encryption

Diaberry does not offer E2EE, and could not without becoming a different
application. The server computes your time in range, your percentiles, your
insights, and renders your reports; it must be able to read the numbers. Doing
that in the browser instead would mean rebuilding the whole app as a JavaScript
client holding keys, and the Nightscout credentials would *still* have to live
server-side for the scheduled sync to work at all.

The answer Diaberry gives instead is that **the server is yours**. Your data
never touches a third party. Combined with TLS in transit, encrypted identifying
fields and encrypted backups at rest, and passkey-gated access in use, that is
the strongest honest posture available without destroying the product.

## What "encrypted at rest" does not cover

`SECRET_KEY_BASE` derives the keys that unlock your encrypted fields, and it
lives in the environment of a container running on the same machine as the
database it decrypts. It has to: the server cannot work out your time in
range without reading your numbers.

So the encryption protects you against someone who gets the disk **without** the
key: a stolen or decommissioned volume, or a backup that leaks. It does not
protect you against anyone who can act as the server. On a VPS, the parties who
could realistically take the disk (root on the box, or your hosting provider
taking a volume or memory snapshot) take the key in the same motion.

|                                             |          |
|---------------------------------------------|----------|
| A stranger on the internet                  | No       |
| Someone who steals the powered-off disk     | No       |
| Someone who gets hold of your backups       | No       |
| Anyone with root on the server              | **Yes**  |
| Your hosting provider                       | **Yes**  |

Putting the server on a tailnet removes the first row completely (there is no
public address to find) but it changes nothing below it. It is still someone
else's machine.

Encrypted backups that you have copied off the server (the [backups guide](backups.md)
says how) are the one control that still holds against the last row. If you want
to remove that row entirely, run Diaberry on hardware you physically own (it needs 1 GB of RAM or more, so a mini PC or a Raspberry Pi with
that much memory, behind your own router, will do) and reach it over Tailscale or WireGuard instead of a
public domain. Then there is no provider, and no public certificate announcing
the hostname either.

If you need a provider who genuinely cannot read your data, you need a different
architecture than this one.
