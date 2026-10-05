# Security: what is actually true

[Back to the README](../../README.md)

Being precise about this matters more than sounding reassuring.

**In transit.** TLS everywhere, `force_ssl` with HSTS. A Content Security Policy
of `default-src 'none'` with no external hosts and no `unsafe-inline` anywhere:
fonts and JavaScript are vendored, and chart geometry lives in SVG attributes so
that no inline styles are needed.

**At rest.** The fields that turn "someone's CGM numbers" into "this identified
person's medical record" are encrypted with Active Record Encryption: your name,
your date of birth, the Nightscout URL and secret, your questions, what you
asked at each visit and what was agreed, the questions frozen into a report, the
names of the people you share with and the links that reach them, and the whole
of what your loop uploads about itself.

**Two more credentials, in Default mode.** The **upload password** your app
uses is never stored; what is kept is a hash of the two forms an app can send
it in, so a stolen database cannot be replayed as a login. Rotating it takes
effect immediately, and uploads stop until the new one is pasted in. **Share
tokens** are stored, encrypted, because the panel has to be able to show you an
address again; they are looked up by a hash of themselves. Neither is in your
export.

**The readings themselves are not column-encrypted**, and that is a deliberate
trade. Encrypting half a million rows would break the SQL aggregation that keeps
every screen fast, for little gain once the identifying fields are sealed. They
are protected instead by file permissions, by the disk the server runs on
(use an encrypted volume), and by encrypted backups.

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

**Three things ask for your passkey again**, even on a device that is already
signed in: downloading your data, removing a passkey, and deleting your
account. Someone holding your unlocked phone can look at your glucose; they
cannot walk off with five years of it, lock you out, or wipe you.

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

The encrypted off-box backups are the one control that still holds against the
last row. If you want to remove that row entirely, run Diaberry on hardware you
physically own (it needs 512 MB of RAM, so a mini PC or a Raspberry Pi behind
your own router will do) and reach it over Tailscale or WireGuard instead of a
public domain. Then there is no provider, and no public certificate announcing
the hostname either.

If you need a provider who genuinely cannot read your data, you need a different
architecture than this one.
