# Other ways to install

[Back to the README](../../README.md)

## From source (forks)

Build your own image and hand it to the same installer, and the updater
then follows *your* image:

```sh
docker build -t you/diaberry:latest .
sudo script/install --image=you/diaberry:latest --allow-unsigned
```

**`--allow-unsigned` is needed, on purpose.** The project's own images are
signed, and the installer and the updater refuse an image that is not signed by
the project ([sealed releases](operating.md#sealed-releases)). An image you
built yourself cannot carry that signature, so you say so once. The installer
records it in `install.conf` as `DIABERRY_ALLOW_UNSIGNED=1`, the updater honours
it, and each run says out loud that it is not checking who built the image,
the same way `BACKUP_ALLOW_PLAINTEXT` is loud. Leave it off for anything you
did not build.

## Without Docker

Diaberry is an ordinary Rails 8 app. Install Ruby 3.4 with mise or rbenv, then:

```sh
bundle install
export SECRET_KEY_BASE=$(openssl rand -hex 64)   # keep a copy off this machine
RAILS_ENV=production bin/rails db:prepare assets:precompile
RAILS_ENV=production SOLID_QUEUE_IN_PUMA=true APP_ORIGIN=https://your.domain \
  HTTP_READ_TIMEOUT=600 HTTP_WRITE_TIMEOUT=600 LOG_REQUESTS=0 bin/thrust bin/rails server
```

The two timeouts are for backups. A backup is read whole inside one request, and
Thruster's default of 30 seconds to send it and 30 to be answered cut off a 70 MB
file sent at 12 Mbit/s. `LOG_REQUESTS=0` turns off Thruster's own access log, which
writes the address of every request, share links and `?token=` included, and cannot
filter them; Diaberry's own log can, and does. The Docker image already sets all three.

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
Environment=LOG_REQUESTS=0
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

## Low-memory layout: one process instead of six

Out of the box Diaberry runs as six Ruby processes: the web server's manager and
its one worker, and four for the background work (the five-minute Nightscout
check, the history import, the nightly clean-up). On a machine that is short of
memory you can ask for one process that does all of it:

```
DIABERRY_LOW_MEMORY=1
```

**It is off unless you turn it on.** The installer never turns it on, an update
never does, and only `1`, `true`, `yes` or `on` count: `0`, `false` and an empty
value leave everything as it was.

**What it is for:** stretching a 1 GB machine. With a five-year diary (1,800 days),
the app's real memory use at rest went from about 280 MB to about 160 MB, and after
the screens had been opened a while from about 520 MB to about 360 MB. Pages were
as fast as before: opening the 90-day Patterns screen took the same time to within
the spread between runs (about 0.7 seconds either way), and so did every other
screen.

**What it is not:** a fix for 512 MB. A machine that small has no room for the
operating system and the screens either way (see "What it needs" in the
[operating guide](operating.md)).

**What it costs.** It was measured on a laptop-sized virtual machine, not on a
Raspberry Pi, so read these as the direction and not as promises:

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

**Turning it on.** In an install made by the install script, add the line to the
env file (`/etc/diaberry/env`; on a Mac `~/.config/diaberry/env`), then make the
container read it again. The next update that brings a new version does this by
itself. To do it now, remove the container with `docker rm -f diaberry` (your
diary lives in the Docker volume and is not touched) and run the install command
again: it keeps the line, and your secret, as written. Without Docker, set the
variable beside `SOLID_QUEUE_IN_PUMA` (in the systemd unit above, a line
`Environment=DIABERRY_LOW_MEMORY=1`) and restart. It only takes effect together
with `SOLID_QUEUE_IN_PUMA=true`; without that, it makes the web server a single
process and leaves the background work where you run it.

**Seeing that it took.** `docker logs diaberry | grep "Puma starting"` says
`Puma starting in single mode` (the default says `cluster mode`), and the line
`Started Supervisor(async)` replaces `Supervisor(fork)`. To go back, remove the
line and recreate the container the same way.

**Not tried:** a real Raspberry Pi (its slower processor and SD card), a 2 GB
machine, eight or more people at once while an import runs, the first import plus
heavy browsing on a whole 1 GB machine with this layout, and Default mode (your
phone uploading straight to Diaberry).
