# Upgrading notes

## Installs made before the single-secret boot

Older installs keep their encryption keys in Rails credentials, unlocked
by `RAILS_MASTER_KEY` and `config/master.key`. They keep working exactly
as they are — the credentials keys always win while they are present.

To move onto the one-secret scheme (one env var, no credentials, no
master key), follow the README section **"Leaving the master key
behind"**: back up, set `SECRET_KEY_BASE`, run
`bin/rails diaberry:rotate_keys`, then remove `RAILS_MASTER_KEY` and the
master key file and restart. The task refuses to run in a way that could
strand your data, and running it twice is harmless.

## Installs made with Kamal, or a plain `docker run`

Nothing breaks: the container keeps running and the volume keeps your
data. To adopt the official image, the automatic updates and the nightly
backups, run the install script on the same machine — it finds the
existing `diaberry_storage` volume and carries on with your data. Do the
key rotation above first if you still deploy with `RAILS_MASTER_KEY`.

## Installs updating to the adjustments lane (2.0)

One of this release's migrations widens the `treatments` CHECK constraint so a
temp target, an override and a profile switch can be stored as themselves.
SQLite cannot alter a constraint in place, so Rails rebuilds the table and
copies every row — the one slow step in the update, a few seconds on five
years of data. **Take the usual backup first** (README, *Backups*).

A second migration then reads every `kind: "other"` treatment again, so the
temp targets and overrides already in your diary become adjustments and show up
in the lane on days from before the update. It touches nothing else — not the
times, not the keys, not the documents — and running it twice is harmless:
`bin/rails diaberry:reclassify_adjustments` repeats it if the migration dies
halfway. Your day summaries are untouched and need no recompute.

The same release adds the four tables behind the Therapy tab. They are created
empty and nothing fills them: the sheet is kept by hand and never syncs, so
there is no import step, no back-fill and nothing to wait for. The tab appears
by itself once Diaberry knows which loop app you run — Profile → *Where my data
comes from* — and is simply absent in Sidecar mode.

## Installs updating to Patterns 3.0

This release adds one column to your day summaries: `hourly`, a small vector of
the 24 hours of each day (SPEC §3.7). It is what lets an experiment compare a
part of the day across six months without ever reading half a million raw
readings.

**There is nothing to run.** The column starts out empty, and a migration fills
it on the way through: every day summary is rebuilt from the readings already on
disk, newest first, because those are the days every screen and every experiment
reads. Tens of seconds at five years, instant on a fresh install. An update
never needs a human (SPEC §13.4).

Running it twice is harmless — a day that already has its vector is left alone —
so `bin/rails diaberry:recompute_all` repeats the pass if the migration dies
halfway. Until a day has been rebuilt it reads as a day the sensor did not
cover, which is exactly what the screens say about it.

This release also widens the `treatments` CHECK constraint a second time, so a
site change and a sensor start can be stored as themselves rather than as
`other`. As in 2.0, SQLite cannot alter a constraint in place: Rails rebuilds
the table and copies every row, a few seconds on five years of data. **Take the
usual backup first** (README, *Backups*).

The migration after it reads every `kind: "other"` treatment again, so the site
changes and sensor starts already in your diary become kit events and the two
rules that read them (SPEC §9) can see your history rather than only what
arrives from now on. It touches nothing else — not the times, not the keys, not
the documents — and running it twice is harmless:
`bin/rails diaberry:reclassify_kit_events` repeats it if the migration dies
halfway. Your day summaries are untouched and need no recompute.

Nothing else in this release needs anything from you. The Patterns tab rebuilds
itself from data you already have: the card, the days behind each pattern and
the eight new rules all read what is on disk, and experiments start empty
because an experiment is a change you decide to make.

## Installs updating to the full backup

**There is nothing to run.** No migration, no new table, nothing to back-fill.

**The JSON download is gone.** Profile → Export my data now has *Download CSV
files* and *Download a full backup*. The backup holds everything the JSON held
and all it left out (Therapy, experiments, the loop's own numbers with their
IDs, the ignored patterns, the reports' questions), as one file that a new
Diaberry can take in: on the first sign-up screen (*Import from backup*), or
from Profile → *Import from backup* on one you already use. Anything you wrote
to read the old JSON needs to read the CSV files instead, or the backup's
lines (README, *Taking your data with you*).

**The image now waits ten minutes for a large upload.** A backup is read whole
inside one request, and Thruster's default of 30 seconds cut off a 70 MB file
sent over an ordinary home line. The updater pulls the new image, which sets
`HTTP_READ_TIMEOUT` and `HTTP_WRITE_TIMEOUT` itself. **If you run without Docker,
or behind your own proxy, set them too:** the unit file or command line for
Thruster, and for nginx `client_max_body_size 600m;` with 600 s timeouts
(README, *Without Docker*). nginx refuses anything over 1 MB by default, photos
included.
