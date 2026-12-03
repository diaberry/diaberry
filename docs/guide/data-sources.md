# Where the data comes from: Default and Sidecar

[Back to the README](../../README.md)

Diaberry can get your readings two ways, and **Profile → Where my data comes
from** switches between them at any time.

**Default** is the one to want. Diaberry *is* the Nightscout your looping app
uploads to. You paste an address and a password into Trio or Loop, turn Upload
on, and readings arrive within a few minutes of your app sending them. There is
no Nightscout in the picture at all. This is also the only mode that can share
with anyone, because sharing needs data of Diaberry's own to serve.

**AndroidAPS** uploads over Nightscout's API v3 rather than the v1 one Trio and
Loop use, and Diaberry answers the whole of it, as AAPS's own source defines it
(`lib/reference/BEACON-DATA.md` has the detail). In AAPS go to **Config Builder →
NSClient V3**, paste the address as the URL and the password as the token, and
**turn Use WebSockets off**: Diaberry has no websocket channel, and with the
setting on AAPS will not fall back to plain HTTP.

**Changed phones?** In **Profile → Where my data comes from → Manage**, *Set it
up from another device* turns the address and the password into a QR code or a
link, the same way the setup wizard does. Your password is never stored, so this
makes a new one and puts it in the code: the old phone stops uploading the
moment you press it, and the new one takes over once the code is scanned.

**Sidecar** reads a Nightscout you already run, every five minutes, and never
writes a thing to it. It is the way to try Diaberry without changing anything:
your setup keeps working exactly as it does now.

## Switching, either way

Going to Default gives you an upload password, shown once. Your Nightscout
connection is **kept, reading**, until your app's first upload arrives; then
both run together for a week, in case anything else still writes to that
Nightscout (a second uploader, a bridge, a pump service). After the week
Diaberry deletes the address and secret, which is why coming back to Sidecar
later means entering them again. **Stop reading now** in the Manage panel ends
the overlap early.

Going back to Sidecar keeps your upload password and your list of people and
devices; they simply stop being served until you switch back.

## What turning Nightscout off turns off

If you move to Default and stop running Nightscout, you also stop having: its
own reports and plugins, its careportal, and its Dexcom and Libre bridge
uploaders. Diaberry replaces the diary and the sharing, not those.
If you use any of them, stay in Sidecar or keep both running.

## Connecting a Nightscout (Sidecar)

The setup wizard asks for it. Afterwards: **Profile → Where my data comes from
→ Manage**.

Paste the address and your API secret (or an access token; Diaberry works out
which you gave it). Saving runs a live check, so a wrong secret is reported
there and then rather than left for a background job to discover quietly.

The first import walks back 2 weeks, which is enough for the diary to be worth
opening and arrives in a couple of minutes. After that Diaberry checks every
**five minutes**, asking only for the quarter of an hour since the last check:
three small requests and a handful of documents, which is less than any follower
app already asks of your Nightscout. Between those checks it looks **once more
when your next reading is due**: five minutes after the last one, plus the
moment your phone takes to upload it, so a reading is on the diary within a
minute or so of reaching Nightscout rather than up to five minutes later. If the
reading is not there yet it tries again a minute later, twice, and then leaves
it to the regular check. Four times a day it does a deeper sweep
that re-reads the last six hours and your basal profiles, so anything your phone
uploaded late (an evening out of signal, say) is still picked up. Pressing
**Refresh now** runs that deeper sweep straight away.

If your Nightscout stops answering, Diaberry gives up gracefully: after three
failed checks in a row it drops to one attempt every half hour until it gets an
answer, then goes straight back to five minutes. The six-hourly sweep keeps
trying either way, and so does **Refresh now**. Diaberry never writes to
Nightscout.

A long history import ("Everything I have" is well over a thousand requests)
does not start again from today when one of them fails. A request that gets no
answer, or an error from the server, is asked again twice, after two seconds and
after six. If your Nightscout still cannot be reached the import waits and
picks itself up from where it stopped, without anyone pressing anything: after
five minutes, then fifteen, forty-five, two hours, six, and then every twelve
hours, for up to three days. Meanwhile the screens say it is waiting rather than
failed. A wrong secret is not tried again on its own; nor is an address that
does not exist. If you have just put your Nightscout right, **Try now** (on the
setup screen, on the Diary while it waits, and in Profile) starts the next try
at once instead of waiting for it. When the three days are used up it says it
could not reach your Nightscout, and **Bring older history across** in Profile carries on from where
it got to, for up to a week, rather than from today. Changing the address or the
secret forgets that place, because it belongs to one Nightscout.

Your loop's status is the one thing that first import cannot reach far back
into: Nightscout keeps it for about a month, where it keeps readings and
treatments for much longer. Diaberry holds on to every sample it has ever
fetched, so from the day you install it the record is complete; it is only the
days before that where the on-board chart may be missing. Nothing else is
affected; those days keep their glucose, their boluses and their basal.

Nightscout instances vary more than their docs suggest. Diaberry probes yours
once and adapts: which entries endpoint actually returns data, and whether the
date filters work at all. If they do not, it falls back to fetching one large
page and slicing it locally.
