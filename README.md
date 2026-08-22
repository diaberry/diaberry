# Diaberry

A self-hosted diabetes diary. It connects to your existing Nightscout, pulls
readings and treatments on a slow schedule, and turns them into a diary, a set
of patterns worth noticing, and clinic-grade reports.

It is built for **exactly one person on exactly one machine**. There is no
sign-up for a second account, no multi-tenancy, and nothing leaves your server.

---

## What it does

| | |
|---|---|
| **Diary** | Every day as a cell: time in range, a coloured bar, the tags you put on it. Tap a day to read it hour by hour. |
| **Patterns** | What stands out, your day in four parts, your week, what your tags explain, and an hour-by-hour percentile chart. |
| **Appointments** | A list of what you want to ask, and an archive of past visits with the numbers frozen as you brought them. |
| **Reports** | A clinic summary or your full record, printed straight from the browser. The print stylesheet *is* the PDF. |

Glucose is stored in mg/dL and displayed in whichever unit you read. Every
screen works on a phone; it installs as a PWA.

---

## Requirements

- A small VPS or home server. 512 MB of RAM is enough.
- A domain name pointing at it, for TLS.
- Docker on the server (for the Kamal path), or Ruby 3.4 and a reverse proxy.
- An existing Nightscout instance. Diaberry only ever **reads** from it.

---

## Install

### With Kamal (recommended)

```sh
git clone <your fork> diaberry && cd diaberry

# Generate the keys that encrypt your data. Keep config/master.key safe.
bin/rails credentials:edit          # paste the output of db:encryption:init
bin/rails db:encryption:init

export DIABERRY_HOST=203.0.113.10
export DIABERRY_DOMAIN=diaberry.example.com
export DIABERRY_REGISTRY_USER=your-user
export KAMAL_REGISTRY_PASSWORD=...
export RAILS_MASTER_KEY=$(cat config/master.key)

bin/kamal setup
```

That builds the image, pushes it, starts one container running Puma with Solid
Queue inside it, and gets a Let's Encrypt certificate. Then open
`https://diaberry.example.com` and walk the six questions.

`APP_ORIGIN` is set from `DIABERRY_DOMAIN`. **Changing it later invalidates every
passkey**, because WebAuthn binds credentials to an origin. Pick the address you
intend to keep.

### Without Docker

Diaberry is an ordinary Rails 8 app. Install Ruby 3.4 with mise or rbenv, then:

```sh
bundle install
RAILS_ENV=production bin/rails db:prepare assets:precompile
RAILS_ENV=production SOLID_QUEUE_IN_PUMA=true APP_ORIGIN=https://your.domain \
  bin/thrust bin/rails server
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
EnvironmentFile=/srv/diaberry/.env      # RAILS_MASTER_KEY lives here, mode 0600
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
}
```

`config.assume_ssl` is on, so the proxy must set `X-Forwarded-Proto`.

---

## Getting in

Diaberry has **no passwords**. The only credential is a passkey, created during
setup and stored on your device.

**Register a second device.** It is the only way back in if you lose the first.
Profile → My passkeys → Add a passkey.

If every passkey is gone, run this on the server over SSH:

```sh
bin/kamal recovery          # or: bin/rails diaberry:recovery
```

It prints a single-use link, good for fifteen minutes, that opens the
add-a-passkey ceremony and nothing else. There is deliberately no way to do this
from the web — that would be a back door.

---

## Connecting Nightscout

The setup wizard asks for it. Afterwards: **Profile → Where my data comes from**.

Paste the address and your API secret (or an access token — Diaberry works out
which you gave it). Saving runs a live check, so a wrong secret is reported
there and then rather than discovered by a silent job twelve hours later.

The first import walks back 90 days. After that it syncs every twelve hours,
plus whenever you press **Refresh now**. Diaberry never writes to Nightscout.

Nightscout instances vary more than their docs suggest. Diaberry probes yours
once and adapts: which entries endpoint actually returns data, and whether the
date filters work at all. If they do not, it falls back to fetching one large
page and slicing it locally.

---

## Backups

Everything lives in one directory: `storage/`. The database, the uploaded
avatar, and the backups themselves.

```sh
# once
age-keygen -o ~/diaberry-backup.key            # keep this OFF the server
export BACKUP_PUBKEY=age1...                   # the public half

# nightly
bin/backup
```

`bin/backup` takes a consistent SQLite snapshot (safe while the app is running),
tars it with the uploaded files, encrypts it to your age key, and keeps 30 days.
Copy `storage/backups/` off the box with rclone, scp or restic — the archives are
encrypted, so wherever they land is fine.

A cron line:

```
15 3 * * * cd /srv/diaberry && BACKUP_PUBKEY=age1... bin/backup >> log/backup.log 2>&1
```

### Restoring

```sh
bin/kamal app stop
BACKUP_IDENTITY=~/diaberry-backup.key bin/restore storage/backups/diaberry-2026-08-21.tar.age
bin/kamal app boot
```

The archive does **not** contain `config/master.key`. Without that key the
restored database is unreadable — your name, date of birth and Nightscout secret
stay encrypted. Keep the master key and the age private key somewhere that is
neither the server nor the backups.

---

## Updating

```sh
git pull
bin/kamal deploy
```

Migrations run on boot. There is no update button in the app, on purpose:
updates happen when you deploy. The version is shown in Profile → About.

Dependabot opens weekly pull requests for gems and actions. CI runs
rubocop-rails-omakase, Brakeman, bundler-audit, importmap audit, the test suite
and the system tests; the render and export budgets run nightly. Let it go green
before you deploy.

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
asked at each visit and what was agreed, and the questions frozen into a report.

**The readings themselves are not column-encrypted**, and that is a deliberate
trade. Encrypting half a million rows would break the SQL aggregation that keeps
every screen fast, for little gain once the identifying fields are sealed. They
are protected instead by file permissions, by the disk the server runs on
(use an encrypted volume), and by encrypted backups.

**In use.** Passkeys only. No passwords exist to phish or reuse. Sessions are
encrypted cookies, `Secure`, `HttpOnly`, `SameSite=Lax`, and expire absolutely
after 30 days. Rate limits on every sign-in and passkey endpoint. Authenticated
pages are revalidated rather than stored, so a signed-out browser cannot paint
your diary from its own cache.

**Nothing is sent anywhere.** No analytics, no CDNs, no telemetry, no error
reporting. The only outbound requests Diaberry ever makes are to the Nightscout
address you gave it.

### Why not end-to-end encryption

Diaberry does not offer E2EE, and could not without becoming a different
application. The server computes your time in range, your percentiles, your
insights, and renders your reports — it must be able to read the numbers. Doing
that in the browser instead would mean rebuilding the whole app as a JavaScript
client holding keys, and the Nightscout credentials would *still* have to live
server-side for the twelve-hourly sync to work at all.

The answer Diaberry gives instead is that **the server is yours**. Your data
never touches a third party. Combined with TLS in transit, encrypted identifying
fields and encrypted backups at rest, and passkey-gated access in use, that is
the strongest honest posture available without destroying the product.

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
ported from the design prototype, PRNG included, so a given date produces the
same day in both.

The seed creates the account but no passkey. Open the app and choose **Set up a
passkey** to claim it, or `bin/rails dev:reset` to empty everything and walk the
wizard from scratch. `bin/rails dev:clear_data` drops the synthetic readings but
keeps your account, which is what you want before connecting a real Nightscout.

```sh
bin/rails test                  # unit and integration
bin/rails test:system           # real browser, real WebAuthn ceremonies
PERF=1 bin/rails test test/performance   # five years of data: render and export budgets
bin/rubocop && bin/brakeman
```

`prototype/` holds the design prototype and is the source of truth for how
things look. `PLAN.md` is the full specification this was built from.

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

`diaberry.icon` is the Icon Composer source. `diaberry_icon.png` is what Icon
Composer renders out of it, and `app/assets/images/apple-touch-icon.png` is that
export at 512 square — which is what Safari links to.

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

To change the icon: edit the bundle in Icon Composer, export over
`diaberry_icon.png`, and re-run

```sh
sips -Z 512 diaberry_icon.png --out app/assets/images/apple-touch-icon.png
```
