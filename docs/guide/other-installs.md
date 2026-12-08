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

This moved to [Small machines and Raspberry Pi](small-machines.md#the-lighter-layout-one-process-instead-of-six),
with how to turn it on in an install you already have.
