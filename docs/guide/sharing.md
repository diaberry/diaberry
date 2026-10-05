# Sharing: Who's looking out for me

[Back to the README](../../README.md)

Default mode only, because sharing needs an address of Diaberry's own to serve.
**Profile → Who's looking out for me** adds two kinds of link.

**A person** (a partner, a parent) gets an **invite**: one link you send
however you like. Opening it once gives them an address and a password to paste
into a follower app on their own phone. It expires in a week if nobody opens it,
and once opened it stays readable **on that phone for fifteen minutes** and
nowhere else, so a forwarded message is worth nothing.

**A device** (a display on the wall, a spare phone, a watch) gets the address
and the password directly, because that is what its settings screen asks for.
*Set it up from another device* turns them into a QR code or a link you can
message to yourself, so you never type either one.

The apps that have been tried: **Zukka** (iPhone), **Sweet Dreams** (iPhone),
**Nightwatch** (Android). Anything that supports "Nightscout" should work.

## What a share can and cannot do

Whoever holds a link can read your glucose, your insulin and your carbs.
**Your notes, your tags and your questions stay yours**. There is no route
that could serve them. Nothing they do can reach your pump, and they cannot see
when you look. Alarms come from their app, not from Diaberry, which raises none.

**A share link is like a house key: anyone holding it can look, and you can
change the lock in one tap.** The address *is* the password; that is what lets
a follower app need nothing but one string, and it is the trade you are making.
Turning a link off takes effect on the next request. A link that has fetched
nothing for thirty days turns itself off; so does a device link that never
connected in its first week.

## Reachability

The loop uploads from anywhere and the follower fetches from anywhere, so
sharing needs a **public HTTPS address**, or everyone involved on the same
tailnet. An install reachable only at `diaberry.localhost` can be followed from
that machine and nowhere else; the link mints fine and then answers nobody.
**The app does not warn you about this**: it can see the address it was given
and whether the setup gate is on, and that is not enough to tell a tailnet from
a laptop, so the sentence it used to print named a tailnet on machines that had
never heard of Tailscale. It is an install question, and this is the answer to
it.

**If someone depends on this link at night, run Diaberry somewhere that stays
up.** A diary that is offline for a day costs you nothing; a follower who
believes no news is good news is a different kind of thing entirely.

## What a reverse proxy sees

Diaberry keeps share tokens out of its own logs: they are moved into a
filtered query parameter before anything writes a line. **A reverse proxy in
front of it will not do that.** Nginx, Caddy and Cloudflare all log the full
request path by default, and the full path contains the token. If you put one
in front, either turn its access log off or filter `/b/` paths out of it.

Shares are not in your export, for the same reason: a copy of your data should
not be a working set of keys to it.
