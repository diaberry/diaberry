# Diaberry

A self-hosted diabetes diary. Your looping app — Trio, Loop, AndroidAPS —
uploads straight to it, the way it would to a Nightscout, and the apps your
family use to follow you read from it the same way. If you already run a
Nightscout, Diaberry can read that instead and never write to it. Either way it
turns your readings, treatments and your loop's own numbers into a diary, a set
of patterns worth noticing, and clinic-grade reports.

It is built for **exactly one person on exactly one machine**. There is no
sign-up for a second account, no multi-tenancy, and nothing leaves your server.

---

## What it does

| | |
|---|---|
| **Diary** | Every day as a cell: time in range, a coloured bar, the tags you put on it. Tap a day to read it hour by hour. |
| **Patterns** | How the period compares with the one before, what stands out and the days behind it, what you are testing, your day in four parts, your week, what your tags explain, and an hour-by-hour percentile chart. |
| **Therapy** | The settings your loop runs on, written down by hand, and a timeline of every change you have made to them. |
| **Appointments** | A list of what you want to ask, and an archive of past visits with the numbers frozen as you brought them. |
| **Reports** | A clinic summary or your full record, printed straight from the browser. The print stylesheet *is* the PDF. |
| **Your data, your door** | Your loop uploads to Diaberry directly, or Diaberry reads the Nightscout you already have. Followers — a partner's phone, a wall display, a watch — get their own address and password and see what your loop sent. Nothing leaves your server unless you hand someone a link. |

Glucose is stored in mg/dL and displayed in whichever unit you read. Every
screen works on a phone; it installs as a PWA.

**Patterns tries to be worth opening.** The card at the top says whether the
period went better, worse or much the same than the one before it, in one word
and three numbers. Under it are up to three things that stand out, and every one
of them opens: the days it was counted from, each with that day's trace and the
moment that mattered marked on it, and a grey line saying how many days it
*doesn't* describe. Nothing is a score and nothing grades you — a rule says the
moment, the count, and the one thing in front of it that you could change. When
it cannot find such a thing it says how often the pattern did not happen instead
of inventing a cause.

Under those you can start an **experiment**: one deliberate change, a part of the
day, and a fixed number of days. When the run ends Diaberry compares it against
the same number of days before it started and answers — and it will tell you
that a fortnight could not tell your change from an ordinary swing, because two
weeks of nights usually cannot. A verdict says the two percentages, how much of
the spread lay on each side of zero, and what run length would settle it. It is
not a p-value and it is not advice; it is arithmetic you can check, and the days
are all still there to look at.

If you log carbohydrates, Diaberry counts them: grams a day in the right rail,
and a chart of insulin and carbs still on board beside your day. It turns itself
on when it sees carbs in your last fortnight, and Profile → Carbohydrates
settles it either way for good.

The on-board numbers are your loop's own — the figures Trio, AAPS, iAPS or Loop
uploaded to Nightscout and dosed on at the time, not something Diaberry works
out for itself. So they are the numbers your pump app showed you, including the
ones below zero: an hour where your loop held insulin back reads as a debt, and
where it was switched off or your phone was out of range the line simply stops
rather than pretending. If you inject rather than loop, there is nothing to
draw, and the chart is not there at all.

They describe a day you have already had, and they are not a dose. Your pump or
loop is the only thing that knows what is in you now.

Under the day's glucose plot sits a thin row of dashed pills: every time you
told your loop to behave differently — a temporary target, an override or a
preset, a profile switch — spanning the hours it was running. Hover one and it
says what it was and what it changed. It needs nothing from you: your loop
already uploads these, and this is what turns a flat afternoon from a
coincidence into something you did.

The Therapy tab is your loop app's own settings tree — Trio's, Loop's or
AndroidAPS's, laid out and spelled the way the phone in your hand spells it —
and you keep it by hand. Diaberry cannot read your phone, and it never fills the
sheet in from anything your loop uploads. **Nothing on this page syncs, in
either direction, ever.** What the sheet is for is the timeline under it: tap a
row, change the value, say why in one line, save. Months later, when a fortnight
went unusually well, that timeline is what tells you what you changed before it.
The tab appears once Diaberry knows which app you run; in Sidecar mode, where it
only reads a Nightscout and never learns what is behind it, there is no tab.

---

## Requirements

- A small VPS or home server. 512 MB of RAM is enough. A Mac works too.
- A domain name pointing at it, **or** Tailscale — or neither, on localhost.
- Docker. The installer offers to install it for you — on Linux with
  Docker's own script, on a Mac with Homebrew (OrbStack) — and if it is
  merely not running, starts it for you (colima, OrbStack or Docker
  Desktop, whichever this Mac has).
- An existing Nightscout instance. Diaberry only ever **reads** from it.

---

## Install

One command, two questions, about a minute:

```sh
curl -fsSL https://raw.githubusercontent.com/diaberry/diaberry/main/script/install | sudo bash
```

(On a Mac, leave off the `sudo`.) The installer checks the machine and
asks how you will reach Diaberry:

1. **On a public domain** — you have a DNS name pointing at this server.
   One container gets its own Let's Encrypt certificate; no proxy to set
   up. It needs ports 80 and 443 to itself.
2. **Over Tailscale** — private to your tailnet, nothing public at all;
   the safest default. Needs MagicDNS and HTTPS certificates enabled for
   the tailnet (Tailscale admin console → DNS). Because there is no
   public address — and no Certificate Transparency entry announcing
   one — the setup wizard is not link-gated in this mode. (If
   `tailscale serve` complains, its syntax changed around v1.60;
   `tailscale serve --help` shows what your build wants.)
3. **Just this machine** — trying it out on localhost. Passkeys work
   there; browsers treat localhost as a secure context.

The address you confirm is permanent: **changing it later invalidates
every passkey**, because WebAuthn binds credentials to an origin. Pick
the one you intend to keep.

The installer then generates your one secret, starts Diaberry, waits for
it to answer, turns on daily automatic updates and nightly backups, and
prints the link that opens the six-question wizard. Everything the
install *is* lives in three places: the container (disposable), the env
file (`/etc/diaberry/env`, or `~/.config/diaberry/env` on a Mac — your
secret), and the Docker volume `diaberry_storage` (your data).

**Why a link and not just the address.** Until the six questions are
answered there is no passkey, so the wizard would let *anyone* set the
account up — and a public hostname is not a secret, because Let's Encrypt
publishes every certificate to the Certificate Transparency logs and bots
watch them. Before the link is opened, strangers get a closed door. The
link stays good until the account is claimed, and it also waits in the
server log: `docker logs diaberry`.

**While this repository is private**, the one-liner above cannot fetch
anything and the image cannot be pulled anonymously. Private
distribution instead: copy the `script/` folder to the machine, sign
docker in with the download token you were given
(`echo TOKEN | docker login ghcr.io -u USER --password-stdin`), and run
`sudo script/install`. Everything after that is identical.

### From source (forks)

Build your own image and hand it to the same installer — the updater
then follows *your* image:

```sh
docker build -t you/diaberry:latest .
sudo script/install --image=you/diaberry:latest
```

### Without Docker

Diaberry is an ordinary Rails 8 app. Install Ruby 3.4 with mise or rbenv, then:

```sh
bundle install
export SECRET_KEY_BASE=$(openssl rand -hex 64)   # keep a copy off this machine
RAILS_ENV=production bin/rails db:prepare assets:precompile
RAILS_ENV=production SOLID_QUEUE_IN_PUMA=true APP_ORIGIN=https://your.domain \
  HTTP_READ_TIMEOUT=600 HTTP_WRITE_TIMEOUT=600 bin/thrust bin/rails server
```

The two timeouts are for backups. A backup is read whole inside one request, and
Thruster's default of 30 seconds to send it and 30 to be answered cut off a 70 MB
file sent at 12 Mbit/s. The Docker image already sets them.

The wizard is gated here too, so print the link before you open the app:

```sh
RAILS_ENV=production APP_ORIGIN=https://your.domain bin/rails diaberry:setup_link
```

A systemd unit and an nginx snippet:

```ini
# /etc/systemd/system/diaberry.service
[Unit]
Description=Diaberry
After=network.target

[Service]
Type=simple
User=diaberry
WorkingDirectory=/srv/diaberry
Environment=RAILS_ENV=production
Environment=SOLID_QUEUE_IN_PUMA=true
Environment=APP_ORIGIN=https://diaberry.example.com
Environment=HTTP_READ_TIMEOUT=600
Environment=HTTP_WRITE_TIMEOUT=600
EnvironmentFile=/srv/diaberry/.env      # SECRET_KEY_BASE lives here, mode 0600
ExecStart=/srv/diaberry/bin/thrust /srv/diaberry/bin/rails server
Restart=on-failure

[Install]
WantedBy=multi-user.target
```

```nginx
location / {
  proxy_pass http://127.0.0.1:3000;
  proxy_set_header Host $host;
  proxy_set_header X-Forwarded-Proto https;
  proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
  client_max_body_size 600m;
  proxy_read_timeout 600s;
  proxy_send_timeout 600s;
}
```

`config.assume_ssl` is on, so the proxy must set `X-Forwarded-Proto`. The last
three lines are for photos and backups: nginx refuses any upload over 1 MB unless
told otherwise, and gives up on a slow one after a minute.

---

## Setting up

The wizard asks what runs your insulin first, because that decides whether
Diaberry can be any use to you at all: it reads what a looping app uploads, and
there is nothing for it to read if you inject with pens. From there it is a
handful of questions and a passkey, and it hands over to a screen that tells
you honestly what has and has not arrived yet — with a way in either way.

If you use pens, the dead end links to a waitlist form. That form is external,
so Diaberry needs no mail server and keeps no address of yours; point it
somewhere else with `DIABERRY_PENS_WAITLIST_URL`.

---

## Getting in

Diaberry has **no passwords**. The only credential is a passkey, created during
setup and stored on your device.

**Register a second passkey.** Profile → My passkeys → Add a passkey. If your
passkeys sync — iCloud Keychain, Google Password Manager — the one you have is
already on your other devices, and a second is insurance against losing the
account they sync through. If they do not sync, it is the only way back in
short of a recovery link over SSH.

On a desktop browser Diaberry offers to put itself on your phone — a small card
in the bottom-left corner, and the same thing permanently in Profile. Scanning
its QR code opens nothing but this server's own address; nothing is sent
anywhere and the code is drawn on your own machine. The card asks three times —
a week apart, then a fortnight — and then never again on that browser. Both it
and the Profile section disappear once you have a second passkey, on the
reasoning that you have evidently already done it.

Removing a passkey signs out every other device at the same time, so if one is
lost or stolen, deleting its passkey really does cut it off. The device you are
holding stays signed in.

If every passkey is gone, run this on the server over SSH:

```sh
docker exec diaberry bin/rails diaberry:recovery
```

It prints a link that is good for fifteen minutes and **works exactly once** —
opening it spends it, and running the task again cancels any older link still
sitting in your scrollback. It signs you in as you, so add a passkey straight
away. There is deliberately no way to do this from the web; the task needs SSH,
which is already total access to the machine, so it widens nothing.

---

## Where the data comes from: Default and Sidecar

Diaberry can get your readings two ways, and **Profile → Where my data comes
from** switches between them at any time.

**Default** is the one to want. Diaberry *is* the Nightscout your looping app
uploads to — you paste an address and a password into Trio or Loop, turn Upload
on, and readings arrive within a few minutes of your app sending them. There is
no Nightscout in the picture at all. This is also the only mode that can share
with anyone, because sharing needs data of Diaberry's own to serve.

**AndroidAPS: the door is built, and not yet proven.** AAPS uploads over
Nightscout's API v3 rather than the v1 one Trio and Loop use, and Diaberry now
answers the whole of it. It is written from AAPS's own source and covered by
tests, but **no Android phone has ever been pointed at it**, so the setup wizard
still greys the AndroidAPS card and points you at Sidecar. If you want to try it
anyway, finish setup in Sidecar, then go to **Profile → Where my data comes
from** and press **Connect your AID app directly to Diaberry** — that puts you in
Default mode and gives you the address and password. In AAPS go to **Config
Builder → NSClient V3**, paste the address as the URL and the password as the
token, and **turn Use WebSockets off** — Diaberry has no websocket channel, and
with the setting on AAPS will not fall back to plain HTTP. Tell us how it goes;
that is what turns the card back on.

**Changed phones?** In **Profile → Where my data comes from → Manage**, *Set it
up from another device* turns the address and the password into a QR code or a
link, the same way the setup wizard does. Your password is never stored, so this
makes a new one and puts it in the code: the old phone stops uploading the
moment you press it, and the new one takes over once the code is scanned.

**Sidecar** reads a Nightscout you already run, every five minutes, and never
writes a thing to it. It is the way to try Diaberry without changing anything:
your setup keeps working exactly as it does now.

### Switching, either way

Going to Default gives you an upload password, shown once. Your Nightscout
connection is **kept, reading**, until your app's first upload arrives — then
both run together for a week, in case anything else still writes to that
Nightscout (a second uploader, a bridge, a pump service). After the week
Diaberry deletes the address and secret, which is why coming back to Sidecar
later means entering them again. **Stop reading now** in the Manage panel ends
the overlap early.

Going back to Sidecar keeps your upload password and your list of people and
devices; they simply stop being served until you switch back.

### What turning Nightscout off turns off

If you move to Default and stop running Nightscout, you also stop having: its
own reports and plugins, its careportal, its Dexcom and Libre bridge uploaders,
and its Tidepool feed. Diaberry replaces the diary and the sharing, not those.
If you use any of them, stay in Sidecar or keep both running.

### Connecting a Nightscout (Sidecar)

The setup wizard asks for it. Afterwards: **Profile → Where my data comes from
→ Manage**.

Paste the address and your API secret (or an access token — Diaberry works out
which you gave it). Saving runs a live check, so a wrong secret is reported
there and then rather than left for a background job to discover quietly.

The first import walks back 2 weeks, which is enough for the diary to be worth
opening and arrives in a couple of minutes. After that Diaberry checks every
**five minutes**, asking only for the quarter of an hour since the last check —
three small requests and a handful of documents, which is less than any follower
app already asks of your Nightscout. Between those checks it looks **once more
when your next reading is due** — five minutes after the last one, plus the
moment your phone takes to upload it — so a reading is on the diary within a
minute or so of reaching Nightscout rather than up to five minutes later. If the
reading is not there yet it tries again a minute later, twice, and then leaves
it to the regular check. Four times a day it does a deeper sweep
that re-reads the last six hours and your basal profiles, so anything your phone
uploaded late — an evening out of signal, say — is still picked up. Pressing
**Refresh now** runs that deeper sweep straight away.

If your Nightscout stops answering, Diaberry gives up gracefully: after three
failed checks in a row it drops to one attempt every half hour until it gets an
answer, then goes straight back to five minutes. The six-hourly sweep keeps
trying either way, and so does **Refresh now**. Diaberry never writes to
Nightscout.

Your loop's status is the one thing that first import cannot reach far back
into: Nightscout keeps it for about a month, where it keeps readings and
treatments for much longer. Diaberry holds on to every sample it has ever
fetched, so from the day you install it the record is complete — it is only the
days before that where the on-board chart may be missing. Nothing else is
affected; those days keep their glucose, their boluses and their basal.

Nightscout instances vary more than their docs suggest. Diaberry probes yours
once and adapts: which entries endpoint actually returns data, and whether the
date filters work at all. If they do not, it falls back to fetching one large
page and slicing it locally.

---

## Sharing: Who's looking out for me

Default mode only, because sharing needs an address of Diaberry's own to serve.
**Profile → Who's looking out for me** adds two kinds of link.

**A person** — a partner, a parent — gets an **invite**: one link you send
however you like. Opening it once gives them an address and a password to paste
into a follower app on their own phone. It expires in a week if nobody opens it,
and once opened it stays readable **on that phone for fifteen minutes** and
nowhere else, so a forwarded message is worth nothing.

**A device** — a display on the wall, a spare phone, a watch — gets the address
and the password directly, because that is what its settings screen asks for.
*Set it up from another device* turns them into a QR code or a link you can
message to yourself, so you never type either one.

The apps that have been tried: **Zukka** (iPhone), **Sweet Dreams** (iPhone),
**Nightwatch** (Android). Anything that supports "Nightscout" should work.

### What a share can and cannot do

Whoever holds a link can read your glucose, your insulin and your carbs.
**Your notes, your tags and your questions stay yours** — there is no route
that could serve them. Nothing they do can reach your pump, and they cannot see
when you look. Alarms come from their app, not from Diaberry, which raises none.

**A share link is like a house key: anyone holding it can look, and you can
change the lock in one tap.** The address *is* the password — that is what lets
a follower app need nothing but one string, and it is the trade you are making.
Turning a link off takes effect on the next request. A link that has fetched
nothing for thirty days turns itself off; so does a device link that never
connected in its first week.

### Reachability

The loop uploads from anywhere and the follower fetches from anywhere, so
sharing needs a **public HTTPS address**, or everyone involved on the same
tailnet. An install reachable only at `diaberry.localhost` can be followed from
that machine and nowhere else — the link mints fine and then answers nobody.
**The app does not warn you about this**: it can see the address it was given
and whether the setup gate is on, and that is not enough to tell a tailnet from
a laptop, so the sentence it used to print named a tailnet on machines that had
never heard of Tailscale. It is an install question, and this is the answer to
it.

**If someone depends on this link at night, run Diaberry somewhere that stays
up.** A diary that is offline for a day costs you nothing; a follower who
believes no news is good news is a different kind of thing entirely.

### What a reverse proxy sees

Diaberry keeps share tokens out of its own logs — they are moved into a
filtered query parameter before anything writes a line. **A reverse proxy in
front of it will not do that.** Nginx, Caddy and Cloudflare all log the full
request path by default, and the full path contains the token. If you put one
in front, either turn its access log off or filter `/b/` paths out of it.

Shares are not in your export, for the same reason: a copy of your data should
not be a working set of keys to it.

---

## Backups

Everything lives in one place: the `diaberry_storage` volume. The
database, the uploaded avatar, and the backups themselves.

The installer sets up a nightly backup timer. What it needs from you is
one interactive run, once:

```sh
diaberry-backup
```

The first run generates an encryption keypair and prints the **recovery
key a single time** — save it in your password manager; it is not stored
on the server, and no backup can ever be opened without it. From then on
the nightly timer takes a consistent SQLite snapshot (safe while the app
is running), tars it with the uploaded files, encrypts it, and keeps 30
days.

**Without a key the backup refuses to run.** A backup script whose
failure mode is a silent, readable copy of your entire medical history is
not one worth having. If you genuinely want a plaintext archive,
`BACKUP_ALLOW_PLAINTEXT=1` on the underlying `bin/backup` says so out
loud:

```sh
docker exec -e BACKUP_ALLOW_PLAINTEXT=1 diaberry bin/backup
```

The archives land inside the volume, on the same disk as the database.
Copying them off the box is the half that makes them a backup — rclone,
scp or restic; they are encrypted, so wherever they land is fine:

```sh
docker cp diaberry:/rails/storage/backups ./diaberry-backups
```

### Restoring

Put the recovery key you saved into a file first — one
`AGE-SECRET-KEY-…` line, here called `~/diaberry-backup.key`. Then stop
the app, run the restore against the volume, and start it again:

```sh
docker stop diaberry
docker run --rm \
  -v diaberry_storage:/rails/storage \
  -v ~/diaberry-backup.key:/tmp/backup.key:ro \
  -e BACKUP_IDENTITY=/tmp/backup.key \
  --entrypoint bin/restore \
  ghcr.io/diaberry/diaberry:stable storage/backups/diaberry-2026-08-21.tar.age
docker start diaberry
```

The archive does **not** contain your `SECRET_KEY_BASE` (nor, on an install
predating it, `config/master.key`). Without that secret the restored database
is unreadable — your name, date of birth and Nightscout secret stay encrypted.
Keep it, and the age private key, somewhere that is neither the server nor the
backups.

### Taking your data with you

Profile → **Export my data** has two downloads, and each asks for your passkey.

- **Download CSV files** is a zip of spreadsheets for reading: readings,
  treatments, insulin and carbs, for as far back as you pick.
- **Download a full backup** is everything you wrote, set or logged, in one file
  called a `.berry`, always all of it: your readings, treatments and the loop's
  own numbers, your tags, questions, visits and reports, your Therapy sheets and
  their history, your experiments, the patterns you ignored, your time zones,
  your details and your photo. It is what a whole diary is made of, to bring to
  a new Diaberry.

A `.berry` is plain text under a gzip. `gunzip -c diaberry-2026-09-30.berry |
head` shows it, one JSON record a line, and SPEC §8.12 writes the format down.
The button calls it a backup because that is what it is to you: the file to
keep so you can get everything back. It is not the same thing as the nightly
backups this server makes (see *Backups*), which are a copy of the disk that only
opens with this server's secret key. A `.berry` can be opened by anyone who has
it, on any server. **Keep it as you would keep your data**, because that is what
it is.

It leaves out the keys on purpose: your passkeys, follower links (and what you
named them), the upload password, which AID app you use, and the Nightscout
address and secret. After moving to a new server you pick your app and connect
again, point Trio, Loop or AndroidAPS and any follower apps at the new address,
and make follower links again.

### Moving house

To move a diary to a new server, or from your own Diaberry to a hosted one (or
back):

1. On the old Diaberry, Profile → Export my data → **Download a full backup**.
   Keep the file somewhere safe: anyone who holds it can read your diary.
2. Set up the new Diaberry and open its sign-up link. On the first screen choose
   **Import from backup** and pick the file. It is read before anything is kept,
   and you are shown what is in it: whose it is, the days its readings cover, and
   how many readings, visits, reports and experiments.
3. The sign-up leaves out what the file already answers (your name, dates,
   units, range and time zone) and the history. It still asks which app you use
   and how it connects, because those belong to the new server and not to the
   file, and it makes a new passkey.
4. The last screen shows the history coming across. Five years of data takes
   about a minute and a half.
5. Point Trio, Loop or AndroidAPS at the new address, and make follower links
   again. Neither is in the file.

A Diaberry you already use can take a backup too: **Profile → Import from
backup**. It replaces your details, photo, tags, questions, visits, reports,
experiments, ignored patterns, time zones and Therapy sheets with the backup's.
Because that is a lot to replace, it reads the file first, tells you what is in
it, and asks you to type `REPLACE` and confirm with your device before it does
anything.

**No reading, treatment or loop number is ever deleted by an import.** The
backup's are added beside what is already there, and anything the server already
had keeps its place, so data that arrived before the import is neither lost nor
doubled. If an import stops halfway, it can be run again and finishes.

**A large backup needs room to travel.** A five-year backup is about 30 MB, and
it is read whole, so the connection has to stay open while it is sent and
checked. The Docker image allows ten minutes for that. Behind your own proxy or
without Docker, see the timeouts in *Without Docker* above.

For the operator, over SSH (prefix with `docker exec diaberry` in a container):

- `bin/rails berry:check FILE=diaberry-2026-09-30.berry` says what is in a file
  and whether Diaberry would take it, and changes nothing. It is how to tell that
  a file survived the download.
- `bin/rails berry:restore FILE=…` takes a file into the account there is, which
  has to exist first (finish the setup, then restore; in production add
  `CONFIRM=1`, because it replaces what you wrote).

### When you delete your account

Profile → **Delete your account** puts the server back to a fresh install, and
the copies of your data that sit in its volume go with it: every reading and
treatment, your Therapy sheet and its history, your experiments, the patterns
you ignored, your time zones, everything the app cached or queued, and the
database snapshots and backup archives kept in `storage/snapshots` and in
`storage/backups` (or wherever `BACKUP_DIR` points). It asks for the word
`DELETE` and your passkey, it cannot be undone, and nothing on the server is
kept back to undo it with, so download what you want first (Profile → Export my data; the dialog offers a full backup too, above the word you type). The app stays
installed and takes this browser straight back to the sign-up. If a copy could
not be removed, the screen after it says which.

What it cannot reach is yours to delete:

- **Backups you copied off the server.** Whatever `docker cp`, rclone, scp or
  restic put somewhere else is outside the container. They are encrypted, and
  they are still your whole history.
- **The host's own disk.** A snapshot of the machine or of its volume, taken by
  your provider or your backup software, is not something Diaberry can see.
- **Logs.** `docker logs diaberry` is kept by Docker on the host, not in the
  volume. It lists each request with its date and address; what you typed is
  filtered out, but the lines are not erased.

---

## Updating

Installs made by the install script update themselves: a daily timer
pulls the release channel, and on a new version takes a consistent
pre-update snapshot **first** — no snapshot, no update — then swaps the
container, waits for it to answer, and puts the old version back by
itself if the new one does not. You do nothing, and Profile → About
says which channel you are on and when the app last changed, read from
two local files — the app itself never checks anything over the network.
If an update fails it says so there too, and that it will retry tonight.

The five `diaberry-*` commands below are kept current by the same run.
They live on the machine rather than in the app, and until this they
stayed at whatever version installed them — so a machine set up a year
ago kept a year-old updater, and an updater that predates a thing cannot
report it. That is why About said *Stable version* on some edge machines:
the helper was older than the channel it was being asked about. Each run
now takes the helpers out of the container it just checked, replacing
only the ones already installed and keeping the previous copy beside them
as `.bak`. If the machine will not let it write there it says so and
carries on updating.

```sh
diaberry-update --status      # what happened last, and when it runs
diaberry-update               # check and apply right now
diaberry-update --off         # opt out of automatic updates (--on undoes it)
diaberry-update --rollback    # yesterday's version and data, after a confirm
diaberry-update --channel     # stable (the default) or edge
```

`stable` means releases judged safe to apply unattended; `edge` is every
green commit, the maintainer's own channel (see Releasing). Migrations
run on boot. There is no update button in the app, on purpose.

### Two ways to end up with an install that looks fine and is not

**Let the installer make the install.** On Linux it needs root — it says
so and stops otherwise — because the config, the helpers and the timers
go in places a user cannot write. A container started by hand, or by a
deploy script of your own, skips all three: no `diaberry-*` commands, no
daily timer, and nothing writing the status file the app reads. It runs,
it serves, it updates when you remember to. Nothing warns you, and
Profile → About goes on reporting whatever the last thing to write that
file said — which, if nothing ever did, is a version and a channel that
were true once.

**Run the installed `diaberry-update`, never a copy in a checkout.** The
helpers keep themselves current out of the image, and they can only do
that to the copy that was installed: one run from a clone refreshes
nothing and says nothing, and the clone then ages quietly while the app
reports what it writes as fact. If you are unsure which you have,
`command -v diaberry-update` is the answer.

If Diaberry needs flags of its own — a Docker network it has to join, an
extra mount — put them in `DIABERRY_RUN_ARGS` in `install.conf` rather
than in a wrapper around the updater. The updater rebuilds the container
from that line alone, so anything kept anywhere else is lost on the next
update and on every rollback.

A migration that adds something derived — a new number worked out from
readings you already have — leaves the days before it holding a default,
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
all of history — the fix for an account that was set up with the wrong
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

On a healthy install it ends with *0 rows would move*. The update that
brought the rule in re-filed one hour a year for the few places whose
clocks go back at midnight (Santiago, Asunción, Beirut, Cairo, Tehran);
for everyone else it moved nothing.

The same update gave the CSV export a last column, `timezone`, naming the
clock each reading's date and time are written in. It goes last, so a
spreadsheet that reads the first four columns reads them as before.

The CSV download has since become a zip: a `README.txt` and four spreadsheets,
`readings.csv`, `treatments.csv`, `insulin.csv` and `carbs.csv`, so doses and
meals can leave in a spreadsheet as well. `readings.csv` still starts with the
five columns it always had (`date,time,glucose,unit,timezone`), so a sheet
built on the old file keeps working; a sixth column, `utc`, the exact instant,
comes after them, and every other file ends the same way. A label that begins
with `=`, `+`, `-` or `@` is written with an apostrophe in front so that a
spreadsheet shows it and never runs it, and the pictures some AID presets carry
in their names are left out of the export (the app keeps the name as sent). The
`README.txt` inside the zip explains every column.

The JSON download is gone. Its place is the `.berry` file (see *Taking your data
with you*), which holds all of what the JSON did and everything it left out. The
CSV files are the way to read your readings, doses and meals in a spreadsheet.

### Leaving the master key behind

Installs made before the single-secret boot keep their encryption keys in
Rails credentials, unlocked by `RAILS_MASTER_KEY` and `config/master.key`.
They keep working as they are — the credentials keys always win while they
are present. To move such an install onto the one-secret scheme:

```sh
# In a container, prefix each command with: docker exec [-e …] diaberry
bin/backup                                        # first, always
export SECRET_KEY_BASE=$(openssl rand -hex 64)    # the app's one secret from now on
bin/rails diaberry:rotate_keys
```

(In a container that means adding `SECRET_KEY_BASE` to the container's
environment — the installer's env file, or your `docker run` flags — and
then `docker exec diaberry bin/rails diaberry:rotate_keys`.)

The task re-encrypts every encrypted column, in one transaction, with keys
derived from `SECRET_KEY_BASE` — it refuses to run without that variable set,
so the new keys can never silently depend on the credentials you are retiring.
Then finish what it tells you to: remove `RAILS_MASTER_KEY` from the app's
environment, move `config/master.key` off the server, and restart. From then
on `SECRET_KEY_BASE` is the value your backups are useless without — keep it
somewhere that is neither the server nor the backups, exactly as you kept the
master key.

Dependabot opens a pull request when a dependency has a known security
advisory, not for every routine version bump. CI runs
rubocop-rails-omakase, Brakeman, bundler-audit, importmap audit, the test suite
and the system tests; the render and export budgets run nightly. Let it go green
before you deploy.

---

## Pausing it

Diaberry is built to run around the clock on a small server, but it does
not have to. To stop it while the machine does something else, and to
bring it back:

```sh
diaberry-stop
diaberry-start
```

Nothing is lost while it is paused — the data sits in its volume, and
syncing simply catches up on return. A nightly update or backup that
finds the app paused fails quietly and runs again the next night it is
awake. (On a Mac, the nightly timers also only run while you are logged
in.)

---

## Uninstalling

Run `diaberry-uninstall`, or re-run the installer and pick Uninstall
from its menu. It removes the app, the timers and the `diaberry-*`
commands, then asks — in so many words — whether your data should go
too. Your data, your encryption secret and the downloaded image are
kept unless you type `delete-my-data`, so a reinstall finds you exactly
as you were. Unattended, `diaberry-uninstall --purge-data --yes`
deletes everything without questions.

---

## Security: what is actually true

Being precise about this matters more than sounding reassuring.

**In transit.** TLS everywhere, `force_ssl` with HSTS. A Content Security Policy
of `default-src 'none'` with no external hosts and no `unsafe-inline` anywhere —
fonts and JavaScript are vendored, and chart geometry lives in SVG attributes so
that no inline styles are needed.

**At rest.** The fields that turn "someone's CGM numbers" into "this identified
person's medical record" are encrypted with Active Record Encryption: your name,
your date of birth, the Nightscout URL and secret, your questions, what you
asked at each visit and what was agreed, the questions frozen into a report, the
names of the people you share with and the links that reach them, and the whole
of what your loop uploads about itself.

**Two more credentials, in Default mode.** The **upload password** your app
uses is never stored — what is kept is a hash of the two forms an app can send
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
session — what it was read with, the address it came from, when it last asked
for a page — with **Revoke** on each one and **Sign out my other devices** under
the list. Revoking takes effect on that device's very next request, whatever its
cookie says. Removing a passkey signs out the sessions that credential opened,
and only those.

One honest limit, and it is worth knowing before you need it: a passkey stored
in iCloud Keychain is *one* credential shared across all your Apple devices, not
one per device. Deleting it locks you out too, and a new one syncs straight back
to the missing device. So the order that actually works is: **revoke the device
here first, then erase it or remove it from your Apple ID** — the second step is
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
machine itself is lost — that is what full-disk encryption on your laptop is
for.

**Nothing is sent anywhere.** No analytics, no CDNs, no telemetry, no error
reporting. The only outbound requests Diaberry ever makes are to the Nightscout
address you gave it.

### Why not end-to-end encryption

Diaberry does not offer E2EE, and could not without becoming a different
application. The server computes your time in range, your percentiles, your
insights, and renders your reports — it must be able to read the numbers. Doing
that in the browser instead would mean rebuilding the whole app as a JavaScript
client holding keys, and the Nightscout credentials would *still* have to live
server-side for the scheduled sync to work at all.

The answer Diaberry gives instead is that **the server is yours**. Your data
never touches a third party. Combined with TLS in transit, encrypted identifying
fields and encrypted backups at rest, and passkey-gated access in use, that is
the strongest honest posture available without destroying the product.

### What "encrypted at rest" does not cover

`SECRET_KEY_BASE` derives the keys that unlock your encrypted fields (on an
install predating it, `RAILS_MASTER_KEY` unlocks the credentials that hold
them), and it lives in the environment of a container running on the same
machine as the database it decrypts. It has to — the server cannot work out
your time in range without reading your numbers.

So the encryption protects you against someone who gets the disk **without** the
key: a stolen or decommissioned volume, or a backup that leaks. It does not
protect you against anyone who can act as the server. On a VPS, the parties who
could realistically take the disk — root on the box, or your hosting provider
taking a volume or memory snapshot — take the key in the same motion.

|                                             |          |
|---------------------------------------------|----------|
| A stranger on the internet                  | No       |
| Someone who steals the powered-off disk     | No       |
| Someone who gets hold of your backups       | No       |
| Anyone with root on the server              | **Yes**  |
| Your hosting provider                       | **Yes**  |

Putting the server on a tailnet removes the first row completely — there is no
public address to find — but it changes nothing below it. It is still someone
else's machine.

The encrypted off-box backups are the one control that still holds against the
last row. If you want to remove that row entirely, run Diaberry on hardware you
physically own — it needs 512 MB of RAM, so a mini PC or a Raspberry Pi behind
your own router will do — and reach it over Tailscale or WireGuard instead of a
public domain. Then there is no provider, and no public certificate announcing
the hostname either.

If you need a provider who genuinely cannot read your data, you need a different
architecture than this one.

---

## Development

```sh
bin/setup                       # or: bundle install && bin/rails db:prepare
bin/rails dev:seed_synthetic DAYS=120
bin/rails server
```

The synthetic seed writes real rows — readings, boluses, temp basals, tags — so
every screen is developable without a live Nightscout. Its day generator is
deterministic, PRNG included, so a given date always produces the same day.

The seed creates the account but no passkey. Open the app and choose **Set up a
passkey** to claim it, or `bin/rails dev:reset` to empty everything and walk the
wizard from scratch. `bin/rails dev:clear_data` drops the synthetic readings but
keeps your account, which is what you want before connecting a real Nightscout.

`bin/rails dev:seed_synthetic SCENARIO=night_fix DAYS=180` plants a real change
instead: a share of nights that run high, halved on a chosen day, with one
30-day experiment running over it. `ExperimentVerdictJob.perform_now` then
produces a verdict from the data rather than from a fixture, which is the only
honest way to look at that screen.

`bin/rails patterns:preview LENGTH=90` prints the whole tab as text — the card,
every pattern with its days, and the experiments — against whatever is in the
database. It is how the copy gets read over real numbers.

```sh
bin/rails test                  # unit and integration
bin/rails test:system           # real browser, real WebAuthn ceremonies
PERF=1 bin/rails test test/performance   # five years of data: render and export budgets
bin/rubocop && bin/brakeman
```

`PERF=1` also runs the **planted-effect suite**. It plants a change of a known
size in synthetic nights, fifty seeds at a time, and measures how often a
verdict finds it — and how often it claims one where nothing changed. It prints
the table and fails if the false-positive rate goes over a tenth, or if a
fifteen-point change stops being found at ninety days. A statistic nobody has
measured against a known answer is a statistic nobody should act on.

`SPEC.md` is the app's specification — schema, glucose math, security model,
per-screen behavior. Code comments cite it by section (`SPEC §4.1`).

### Releasing

Three branches, two image tags, one rule: a branch only ever moves forward
to a commit from the branch above it, by fast-forward. Nothing is merged
with a merge commit and nothing is cherry-picked, so each branch is always
an ancestor of the one above and they cannot drift.

`dev` is scratch: commit and break things freely. No CI runs on it and no
image is built from it; nothing outside your laptop sees it. Run
`bin/rails test` before you move on, because the next lane is the first
place the whole suite runs.

`edge` is the tested workshop. Every CI-green push auto-builds the official
image for amd64 and arm64 and pushes it to `ghcr.io/diaberry/diaberry:edge`,
so the `:edge` image mirrors the `edge` branch — the channel the maintainer's
own install follows, so experiments hurt their author first. It moves when
`dev` is ready:

```sh
git checkout edge && git merge --ff-only dev && git push
```

If `edge` got a commit of its own meanwhile, rebase first
(`git checkout dev && git rebase edge`) and then merge as above.

`main` is the shipped truth. Nothing is committed to it directly: the
Promote workflow moves it forward to the tested edge commit, whole, so a
visitor reading main reads exactly the code `:stable` users run. A feature
that is not ready stays on `dev` or in an unmerged PR to `edge` — that is
the only holding-back mechanism.

To ship:

1. Bump `VERSION` in the last commit you want shipped, and get it onto edge.
2. Let CI go green; `:edge` publishes itself, and an edge-channel install
   picks it up overnight.
3. When it has proven itself, run the **Promote** workflow (Actions →
   Promote → Run workflow, or `gh workflow run promote.yml`). It refuses
   unless `:edge` was built from edge HEAD, tags `v<VERSION>`, fast-forwards
   main, and retags the very digest that ran on edge as `:<VERSION>` and
   `:stable` — a retag, never a rebuild, so stable is byte for byte what
   was tested. It then publishes the GitHub Release for the tag, notes
   generated from the commits since the last one, marked Latest.

One GitHub quirk to know: the image build is triggered *by CI finishing*,
and GitHub reads the rules for that kind of trigger from the default
branch, `main` — not from the branch that was pushed. So a change to
which branches build the image only takes effect after the next Promote
lands it on main. Until then the build silently does not fire, and
Promote refuses because `:edge` is stale. The one-time way through is to
make `edge` the default branch, rerun CI, promote, and set main back.

`:stable` is a promise, not a default: it means **safe to apply
unattended**. Migrations run on boot and must stay forward-only, idempotent
and free of manual steps — a release that needs a human is not a release
this project can ship. `:<version>` tags are immutable; `:edge` and
`:stable` move.

Two bits of one-time setup remain, for the day main gets a real ruleset.
First, protect main — note GitHub does not enforce rulesets on a free-plan
*private* repo, so this only bites once the repo is public or in a paid
organization. Second,
because a personal account cannot put GitHub's own Actions app on a
ruleset's bypass list, Promote pushes past the protection with
`PROMOTE_TOKEN`: a fine-grained personal access token (Contents: read and
write, this repository only) saved as a repository secret, with the
ruleset bypassing the repository admin role. Until that secret exists,
Promote uses the default token, which an unprotected main accepts.
Fine-grained tokens expire after at most a year; when Promote fails asking
for the token, mint a new one and update the secret.

The image is also ONCE-compatible (port 80, `/up`, data in the mounted
storage volume, boots from an injected `SECRET_KEY_BASE`, backup and
restore hooks), if you already run ONCE.

### Design tokens

The seven files under `app/assets/stylesheets/tokens/` are the design system's,
and they are the ones to edit. The page links `tokens.css`, which is the seven
concatenated:

```sh
bin/rails tokens:bundle
```

A test fails if the two drift apart. It is one file because seven
render-blocking requests for 10KB is six too many.

### The Apple home-screen icon

`diaberry.icon` is the Icon Composer source, and
`app/assets/images/apple-touch-icon.png` is Icon Composer's render of it at
512 square — which is what Safari links to.

On iOS 26 and macOS Tahoe, a home-screen web app gets the Liquid Glass
treatment only if an `apple-touch-icon` link is in the `<head>`; icons declared
in `manifest.json` alone keep the default style. So the link is Apple's route
in, and every other platform carries on using the manifest icons.

There is no import path for a `.icon` bundle: Xcode compiles those into a
native app, and the OS composites the layers at runtime. A web app can only
hand Apple a single ordinary image, so the icon here is Composer's flat render.
Basecamp's PWA does the same thing — one `apple-touch-icon` link, one 512 PNG
with the shading baked in — which is the closest thing to a reference
implementation that exists.

To change the icon: edit `diaberry.icon` in Icon Composer, export a PNG, and

```sh
sips -Z 512 your-export.png --out app/assets/images/apple-touch-icon.png
```
