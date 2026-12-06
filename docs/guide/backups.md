# Backups, export and moving house

[Back to the README](../../README.md)

Everything lives in one place: the `diaberry_storage` volume. The
database, the uploaded avatar, and the backups themselves.

The installer sets up a nightly backup timer, and ends by giving it the
one thing it cannot make for itself: a key. It generates an encryption
keypair, shows you the **recovery key a single time**, and waits for you to
press Enter once you have saved it in your password manager. The key is a
post-quantum one, so a copy of a backup that you keep somewhere else stays
private even against a future quantum computer. The key is not
stored on the server, and no backup can ever be opened without it. Then it
makes the first backup, so the install ends with one on disk and not a
promise of one. From then on the nightly timer takes a consistent SQLite
snapshot (safe while the app is running), tars it with the uploaded files,
encrypts it, and keeps the last week (`BACKUP_KEEP_DAYS` changes how long).

A key has to be shown to a person, because a recovery key in a timer's log
would be stored on the very server it protects. So there is one case the
installer cannot finish: a **scripted install** (`--yes`, no terminal) says in
its output that nightly backups are not on yet, and leaves them off. Run this
once, in a terminal, to do the step it skipped:

```sh
diaberry-backup
```

It does the same thing the installer would have: shows the key once, waits
for Enter, then makes the first backup. The installer's maintenance menu
("Show backup status") offers it too, which is also the way back if you
pressed Ctrl-C at the key step. Nothing is kept until you press Enter, so a
quit halfway only means the next run makes a fresh key.

### Moving an older install to a post-quantum key

An install made before post-quantum keys has a classical key. It still works,
and Diaberry never swaps it on its own, because the new private key has to be
shown to a person. When you are ready, run this on the server, in a terminal:

```sh
diaberry-backup --new-key
```

It shows the new key once, waits for Enter, then makes a backup with it. **Keep
your old key.** Backups made until now, and any copy you made elsewhere, still
open only with that one. The ones on the server are removed after a week; a copy
you made yourself stays locked with the old key for as long as it exists. The
server needs Diaberry's current version for this (`diaberry-update`).

### How Diaberry tells you

Backups that are not happening are easy not to notice, so Profile says so in
two places.

**Profile → About** has a backup line, under the update lines:

- **"Backup made last night (updates checked last night)"** is a normal night.
  The newest archive is less than three days old, and the nightly update check
  has run too, so both facts share one line. When the check has not run, it
  failed or is old, the update lines stand as they are and **"Backup made last
  night"** follows on a line of its own.
- **"Last backup made on 22 November"** means the newest archive is more than
  three days old. The nightly timer has stopped, or the app was paused, or the
  disk is full.
- **"No backup yet. Run diaberry-backup on the server to start nightly
  backups."** means there is no archive at all.

It says "made", not "backed up", because the archive is still on the same
disk as your diary until you copy it off (below).

**A card at the top of Profile** appears when backups are not on yet
("Nightly backups aren't on yet") or have stopped ("Backups have stopped",
with the date of the last one). While backups work, it also appears once if the
newest one was locked with a classical key ("Your backups can be made safer for
the future"), with the command above. **Close** hides it for a week, and then it
comes back, for as long as backups are not working: closing it is "not
today", never "never". It is on Profile only, and only for an install the
installer made, because that is where the `diaberry-backup` command it
points at exists. A container you started by hand shows neither the card nor
a "No backup yet" line, though it shows the normal backup line if it has
archives.

If **Backups have stopped** shows and running `diaberry-backup` by hand works,
the nightly job is what is failing. On Linux, `systemctl status
diaberry-backup.service` and `journalctl -u diaberry-backup.service` say why.
On a Mac, an install made by the current installer has its jobs write to
`~/Library/Logs/diaberry-backup.log` and `~/Library/Logs/diaberry-update.log`;
read the first. launchd gives a job a PATH with no `docker` in it, which the
helpers now allow for, and an install that was already stuck on that has one
step to take, in [Updating](operating.md#updating).

**Without a key the backup refuses to run.** A backup script whose
failure mode is a silent, readable copy of your entire medical history is
not one worth having. If you genuinely want a plaintext archive,
`BACKUP_ALLOW_PLAINTEXT=1` on the underlying `bin/backup` says so out
loud:

```sh
docker exec -e BACKUP_ALLOW_PLAINTEXT=1 diaberry bin/backup
```

**What a nightly archive is for.** Each one is a *complete* copy of your diary,
so the newest always holds everything up to last night and keeping fewer of
them never loses data. The older ones are for going back in time: if something
goes wrong and you only notice days later, one from before it is still there. A
week is plenty for that. A five-year diary makes archives of roughly 300 MB
each, and thirty of them would sit on the same disk as the diary. For taking
your whole diary with you, rely on the `.berry` further down instead: anyone
can open it on any server, and it does not need this server's secret.

The archives land inside the volume, on the same disk as the database.
Copying them off the box is the half that makes them a backup (rclone,
scp or restic). They are encrypted, so wherever they land is fine:

```sh
docker cp diaberry:/rails/storage/backups ./diaberry-backups
```

## Restoring

Put the recovery key you saved into a file first: one
`AGE-SECRET-KEY-…` line, here called `~/diaberry-backup.key`. If you moved to
a new key, the file can hold both, one on each line, and the restore tries each:
backups made before the move open only with the old one. Then stop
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

To open an archive yourself, outside Diaberry, you need age 1.3 or newer: an
older one cannot read a post-quantum key. The Diaberry image carries one.

The archive does **not** contain your `SECRET_KEY_BASE`. Without that secret
the restored database is unreadable: your name, date of birth and Nightscout
secret stay encrypted. Keep it, and the age private key, somewhere that is
neither the server nor the backups.

## Taking your data with you

Profile → **Export my data** has two downloads, and each asks for your passkey.

- **Download CSV files** is a zip of spreadsheets for reading: readings,
  treatments, insulin and carbs, for as far back as you pick. It holds
  `readings.csv`, `treatments.csv`, `insulin.csv`, `carbs.csv` and a `README.txt`
  that explains every column. `readings.csv` starts with
  `date,time,glucose,unit,timezone` (the clock each reading's date and time are
  written in), then `utc`, the exact instant; every other file ends the same way.
  A label that begins with `=`, `+`, `-` or `@` is written with an apostrophe in
  front so that a spreadsheet shows it and never runs it, and the pictures some
  AID presets carry in their names are left out (the app keeps the name as sent).
- **Download a full backup** is everything you wrote, set or logged, in one file
  called a `.berry`, always all of it: your readings, treatments and the loop's
  own numbers, your tags, questions, visits and reports, your Therapy sheets and
  their history, your experiments, the patterns you ignored, your time zones,
  your details and your photo. It is what a whole diary is made of, to bring to
  a new Diaberry. **It asks you for a password first, typed twice, and the file
  is locked with it.** Diaberry suggests a strong one that you can copy into a
  password manager, or you can type your own (at least 16 characters).
  **If you forget the password, nobody can open the file, not even Diaberry.**
  The CSV files are not locked.

A `.berry` is locked with [age](https://github.com/FiloSottile/age), the same
tool that locks the nightly backups, using your password, so it needs nothing of
Diaberry to open: `age -d diaberry-2026-09-30.berry > diaberry.berry.gz` asks
for the password, and under that is plain text under a gzip. `gunzip -c
diaberry.berry.gz | head` shows it, one JSON record a line, and SPEC §8.12 writes
the format down. The button calls it a backup because that is what it is to you:
the file to keep so you can get everything back. It is not the same thing as the
nightly backups this server makes (the first half of this page), which are a copy
of the disk that only opens with this server's secret key. A `.berry` can be
opened by anyone who has it and its password, on any server. **Keep it as you
would keep your data**, because that is what it is, and keep the password where
you will find it. A `.berry` made before passwords were added has no lock, and
still imports as it always did.

It leaves out the keys on purpose: your passkeys, follower links (and what you
named them), the upload password, which AID app you use, and the Nightscout
address and secret. After moving to a new server you pick your app and connect
again, point Trio, Loop or AndroidAPS and any follower apps at the new address,
and make follower links again.

## Moving house

To move a diary to a new server, or from your own Diaberry to a hosted one (or
back):

1. On the old Diaberry, Profile → Export my data → **Download a full backup**.
   Choose a password and keep it with the file somewhere safe: anyone who holds
   both can read your diary.
2. Set up the new Diaberry and open its sign-up link. On the first screen choose
   **Import from backup** and pick the file. It asks for the password, then reads
   the file before anything is kept, and you are shown what is in it: whose it is, the days its readings cover, and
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
anything. A locked file asks for its password first, and a wrong password changes
nothing.

**No reading, treatment or loop number is ever deleted by an import.** The
backup's are added beside what is already there, and anything the server already
had keeps its place, so data that arrived before the import is neither lost nor
doubled. If an import stops halfway, it can be run again and finishes.

**A large backup needs room to travel.** A five-year backup is about 30 MB, and
it is read whole, so the connection has to stay open while it is sent and
checked. The Docker image allows ten minutes for that. Behind your own proxy or
without Docker, see the timeouts in [Other ways to install](other-installs.md#without-docker).

For the operator, over SSH (prefix with `docker exec diaberry` in a container):

- `bin/rails berry:check FILE=diaberry-2026-09-30.berry` says what is in a file
  and whether Diaberry would take it, and changes nothing. It is how to tell that
  a file survived the download. For a locked file it asks for the password at the
  terminal, and where there is no terminal it tells you to run `age -d` yourself.
- `bin/rails berry:restore FILE=…` takes a file into the account there is, which
  has to exist first (finish the setup, then restore; in production add
  `CONFIRM=1`, because it replaces what you wrote).

## When you delete your account

Profile → **Delete your account** puts the server back to a fresh install, and
the copies of your data that sit in its volume go with it: every reading and
treatment, your Therapy sheet and its history, your experiments, the patterns
you ignored, your time zones, everything the app cached or queued, and the
database snapshots and backup archives kept in `storage/snapshots` and in
`storage/backups` (or wherever `BACKUP_DIR` points). It asks for the word
`DELETE` and your passkey, it cannot be undone, and nothing on the server is
kept back to undo it with, so download what you want first (Profile → Export my
data; the dialog offers a full backup too, above the word you type). The app
stays installed and takes this browser straight back to the sign-up. If a copy could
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
