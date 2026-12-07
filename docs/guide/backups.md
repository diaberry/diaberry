# Backups, export and moving house

[Back to the README](../../README.md)

Everything Diaberry holds lives in one place: the `diaberry_storage` volume
(a folder that Docker looks after). Your diary, your photo and the backups
themselves are all inside it.

There are three different things you might want, and each has its own answer:

| You want to | What you use | Read |
|---|---|---|
| Go back to an earlier day, because something was changed or deleted by mistake | The nightly backups on the server | [I made a mistake](#i-made-a-mistake-take-me-back-to-last-tuesday) |
| Get your diary back after the server breaks or is lost | A copy of those backups kept somewhere else | [My server died](#my-server-died-or-i-lost-it) |
| Move your diary to a new server | The password-locked full backup, a `.berry` file | [I'm moving](#im-moving-to-a-new-server) |

Everything Diaberry makes for keeping is **locked**. The nightly backups are
locked with a recovery key that only you hold, and the full backup is locked
with a password that you choose. That is why a copy can sit on someone else's
computer: without your key or your password it is noise.

## I made a mistake: take me back to last Tuesday

This is what the nightly backups on the server are for. Every night Diaberry
makes a complete copy of your diary, locks it, and keeps the last week of them
on the server itself (`BACKUP_KEEP_DAYS` changes how long). If you notice on
Friday that something went wrong on Wednesday, the copy from Tuesday night is
still there.

Each one is a *complete* copy, so the newest always holds everything up to last
night and keeping fewer of them never loses data. The older ones are only for
going back in time, and a week is plenty for that. A five-year diary makes
archives of roughly 300 MB each, so a week of them is about 2 GB, and thirty of
them would be about 9 GB, on the same disk as the diary.

**By default these copies stay on the same disk as your diary.** That is right
for mistakes. It is no help if the disk, or the whole machine, is lost: for
that, see [My server died](#my-server-died-or-i-lost-it).

### How the nightly backups start

The installer sets up a nightly backup timer, and ends by giving it the
one thing it cannot make for itself: a key. It generates an encryption
keypair, shows you the **recovery key a single time**, and waits for you to
press Enter once you have saved it in your password manager. The key is not
stored on the server, and no backup can ever be opened without it. Then it
makes the first backup, so the install ends with one on disk and not a
promise of one. From then on the timer, which runs in the small hours (around
3 a.m. on the server's clock), takes a consistent SQLite snapshot (safe while
the app is running), tars it with the uploaded files, locks it, and keeps the
last week. More about the key is [further down](#the-backup-key).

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

### How Diaberry tells you

Backups that are not happening are easy not to notice, so Profile says so in
two places.

**Profile → About** has a backup line, under the update lines:

- **"Backup made last night (updates checked last night)"** is a normal night.
  The newest archive is less than three days old, and the nightly update check
  has run too, so both facts share one line. When the check has not run, it
  failed or is old, the update lines stand as they are and **"Backup made last
  night"** follows on a line of its own.
- **"Backup made last night with post-quantum encryption"** is the same line
  when the newest archive is locked with a post-quantum key
  ([The backup key](#the-backup-key)). With a classical key it says nothing about
  the key, and the card below offers the newer kind. Only a recent backup says
  it: an old one says when it was made and nothing more.
- **"Last backup made on 22 November"** means the newest archive is more than
  three days old. The nightly timer has stopped, or the app was paused, or the
  disk is full.
- **"No backup yet. Run diaberry-backup on the server to start nightly
  backups."** means there is no archive at all.

It says "made", not "backed up", because the archive is still on the same
disk as your diary until you copy it somewhere else
([My server died](#my-server-died-or-i-lost-it)).

**A card at the top of Profile** appears when backups are not on yet
("Nightly backups aren't on yet") or have stopped ("Backups have stopped",
with the date of the last one). While backups work, it also appears once if the
newest one was locked with an older kind of key ("Your backups can be made safer
for the future"), with the command in [The backup key](#the-backup-key).
**Close** hides it for a week, and then it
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
step to take, in [Updating](operating.md#updating). Nightly jobs on a Mac only
run while you are logged in and the Mac is awake.

### Going back to an earlier night

Do this on the machine that runs Diaberry.

1. **See which nights there are.**

   ```sh
   docker exec diaberry ls /rails/storage/backups
   ```

   Each file is named for the day it was made, like
   `diaberry-2026-08-21.tar.age`. It was made in the small hours of that day, so
   it holds everything up to the night before. The date in the name is in UTC,
   so on a server in another time zone it can be a day off from yours.

2. **Put your recovery key in a file.** Make a file called
   `diaberry-backup.key` in your home folder, with a text editor such as
   `nano ~/diaberry-backup.key`. It holds the key you saved at install: one
   `AGE-SECRET-KEY-…` line. If you have changed keys, put each one on a line of its
   own, and the restore tries each: a backup opens only with the key that locked
   it ([The backup key](#the-backup-key)). Delete the file when you are done, so
   the key does not stay on the server.

3. **Stop the app, run the restore against the volume, and start it again.**
   Change the file name to the night you chose. If you follow the edge channel,
   write `:edge` in place of `:stable`.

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

What to know about it:

- It puts that night's diary in place of today's. **Anything you added after
  that night is not in it.**
- It keeps the diary it replaced, beside the new one in the volume, as
  `production.sqlite3.before-restore-` and a number, in case going back was the
  mistake. The restore prints the file's name when it finishes. It is a whole
  copy of the diary you had, so **delete it once you are sure the restore is
  right**: start Diaberry again, then
  `docker exec diaberry rm /rails/storage/production.sqlite3.before-restore-1765123456`,
  with the name the restore printed. Deleting your account removes it too.
- If an archive made by an older version is put into a newer Diaberry, the
  newer one brings it up to date when it starts.
- If it says the archive could not be opened, it changed nothing. The usual
  reasons are a key that did not lock that archive (an old archive needs the
  old key), or an age older than 1.3. If Docker says it cannot read the key
  file, run `chmod a+r ~/diaberry-backup.key` for the minute the restore takes.
- To open an archive yourself, outside Diaberry, you need
  [age](https://github.com/FiloSottile/age) 1.3 or newer: an older one cannot
  read a post-quantum key. The Diaberry image carries one.

## My server died, or I lost it

The nightly backups are on the same disk as your diary. If that disk breaks, the
machine is wiped, or your hosting company closes your account, they go with it.
So keep a copy somewhere else. This is optional, and it is the one thing that
lets you get your diary back when the server itself is gone.

**It does not matter much where the copy goes, because the archives are
locked.** A cloud company, a storage box at home, a friend's computer: whoever
holds the file sees noise, and only your recovery key opens it. A new install's
key is built to hold up against a future quantum computer too, so a copy that
sits somewhere for years stays private ([The backup key](#the-backup-key)). What
matters is where you keep the **key**
([below](#three-things-people-get-wrong)).

Pick the way that suits you. Each is a one-time setup after which it runs by
itself:

- **[Pull them to your own computer](#pull-the-backups-to-your-own-computer-rsync-over-ssh)**
  or a storage box at home, which fetches them from the server on a schedule.
  Nothing to add to the server.
- **[Push them to cloud storage](#push-the-backups-to-cloud-storage-rclone)**,
  from the server, right after each nightly backup.
- **[By hand](#by-hand-now-and-then)**, whenever you remember.

If Diaberry runs on a Mac, [read this first](#if-diaberry-runs-on-a-mac): the
recipes work a little differently there.

None of this is Diaberry reaching out: the app never sends your backups
anywhere. These are jobs that you set up on the machines yourself, so you
decide where the files go.

No copy of the nightly backups? A `.berry` file that you downloaded earlier is
the next best thing: see [I'm moving to a new server](#im-moving-to-a-new-server).

### Pull the backups to your own computer (rsync over SSH)

Your computer reaches into the server on a schedule and takes whatever is new.
It is a good fit for a computer or a storage box at home that is switched on at
a regular time, and it needs nothing of Diaberry's installed on the server.

**What you need**

- A way in over SSH from your computer, **with a key and not a password**,
  so that a schedule can do it with nobody there to type.
- A login on the server that can read the volume. Docker keeps volumes in
  `/var/lib/docker`, which only `root` can open, and the folder inside is private
  to Diaberry. So the login has to be `root`, or a user that can run `sudo`
  without being asked for a password.
- `rsync` on both machines. A Mac and most Linux servers have it; if the server
  does not, `sudo apt install rsync` there.

**1. Check where the archives are on the server.**

```sh
docker volume inspect diaberry_storage --format '{{ .Mountpoint }}'
```

This usually prints `/var/lib/docker/volumes/diaberry_storage/_data`, and the
archives are in the `backups` folder below it. If it prints something else, use
that folder in the next steps.

**2. Make a key for this job, on your computer.**

```sh
ssh-keygen -t ed25519 -f ~/.ssh/diaberry-backup -N ""
ssh-copy-id -i ~/.ssh/diaberry-backup.pub you@your-server
```

The first line makes a key with no passphrase, so a schedule can use it. The
second puts its public half on the server, for your login there; it logs in the
way you already do, and may ask for your password once. Treat the file
`~/.ssh/diaberry-backup` like a house key: if that computer is ever lost, delete
its line from `~/.ssh/authorized_keys` on the server.

**3. Save the pull as a small script, on your computer.** Change `you@your-server`
to your own login and the server's address (the same ones you use with `ssh`)
before you paste it. If you log in as `root`, delete the `--rsync-path` line.

```sh
mkdir -p ~/diaberry-backups
cat > ~/pull-diaberry-backups.sh <<'EOF'
#!/bin/sh
SERVER=you@your-server
rsync -av \
  -e "ssh -i $HOME/.ssh/diaberry-backup -o BatchMode=yes" \
  --rsync-path="sudo rsync" \
  --exclude='.*' \
  "$SERVER:/var/lib/docker/volumes/diaberry_storage/_data/backups/" \
  "$HOME/diaberry-backups/"
EOF
chmod +x ~/pull-diaberry-backups.sh
```

What each line of the script does:

- `rsync -av` copies files and says what it copied. It only sends what is new or
  changed, so after the first run it is quick.
- `-e "ssh -i … -o BatchMode=yes"` goes over SSH with the key you just made, and
  never stops to ask a question that nobody is there to answer.
- `--rsync-path="sudo rsync"` runs rsync on the server as `root`, which is what
  can open the folder.
- `--exclude='.*'` skips hidden files. A backup that is still being written has a
  name that starts with a dot, and you do not want half of it.
- The next line is where to take them from: your login, the server, and the
  folder from step 1 (with `backups` on the end). The slash at the end means
  "what is inside it".
- The last line is where they land on your computer.

**4. Run it once by hand.**

```sh
~/pull-diaberry-backups.sh
ls -lh ~/diaberry-backups
```

The first time, SSH asks whether to trust the server: say yes. You should see
one file for each night the server has. If you see *a terminal is required* or
*a password is required*, your login cannot use `sudo` without a password: log in
as `root` instead, or see "If your login can't use `sudo`" below.

**5. Run it on a schedule.** On Linux, and on a Mac that uses cron, run
`crontab -e` and add this line:

```
30 6 * * * "$HOME/pull-diaberry-backups.sh" >> "$HOME/pull-diaberry-backups.log" 2>&1
```

It runs every day at 6:30 in the morning, by your computer's clock, and keeps
what it said in a log file. The server makes its backup at around 3 a.m. and
checks for updates at around 4 a.m., by its own clock, so pick a time a good
while after those. If the clock on the server is hours away from yours, a pull
that comes before the night's backup just brings the one before it, and the next
day's catches up. On a Mac, the way macOS prefers is a launchd job, which also
runs a missed one when the Mac wakes: the one in
[If Diaberry runs on a Mac](#if-diaberry-runs-on-a-mac) works for this script
too. Or run the script by hand now and then. A storage box at home that can run
a scheduled task can do the same with the same script.

If your computer is off one morning, nothing is lost: the next pull fetches
every night that is missing, because the server keeps a week.

**Good to know**

- Nothing is ever deleted from your computer by this. Your folder grows by one
  archive a night, so you keep as far back as you like, and you remove the old
  ones yourself. (To make it match the server instead, add `--delete` to the
  `rsync` line. Then a bad night on the server reaches your copy too.)
- **If your login can't use `sudo` without a password**, let Docker hand the
  files over first. The login only needs to be allowed to run `docker`. Replace
  the script with this one: it copies the archives into a folder in that login's
  home on the server, and then pulls from there. The price is a second set of
  archives on the server's disk.

  ```sh
  cat > ~/pull-diaberry-backups.sh <<'EOF'
  #!/bin/sh
  SERVER=you@your-server
  SSH="ssh -i $HOME/.ssh/diaberry-backup -o BatchMode=yes"
  $SSH "$SERVER" 'mkdir -p ~/diaberry-backups && docker cp diaberry:/rails/storage/backups/. ~/diaberry-backups/'
  rsync -av -e "$SSH" --exclude='.*' "$SERVER:diaberry-backups/" "$HOME/diaberry-backups/"
  EOF
  ```

### Push the backups to cloud storage (rclone)

[rclone](https://rclone.org) is a free tool that talks to almost every cloud
storage service (Backblaze B2, Amazon S3, Google Drive, Dropbox, OneDrive, or
another computer over SFTP). You set it up once on the server, and the server
sends each night's backup there when it has made it. These steps are for a Linux
server. The archives can only be read by `root`, so everything below is done as
`root`: `sudo -i` opens a root shell (skip it if you log in as `root`), and
`exit` leaves it.

**1. Install rclone on the server, and become root.**

```sh
sudo apt install rclone
sudo -i
```

On a server that does not use `apt`, [rclone's own install
page](https://rclone.org/install/) has the other ways.

**2. Tell rclone where to send them.** This asks a few questions: choose `n` for a
new remote, give it a name (the rest of this page uses `offsite`), pick your
storage service from the list, and follow the prompts. It saves what you answer
in `/root/.config/rclone/rclone.conf`.

```sh
rclone config
```

A service that wants you to sign in through a browser (Google Drive, Dropbox,
OneDrive) asks whether this machine has one: say no, and it tells you what to run
on your own computer to get the code to paste back. If the service lets you
make a key that can only write to one folder or bucket, use that one: it is all
the server needs.

**3. Try it by hand.**

```sh
rclone copy /var/lib/docker/volumes/diaberry_storage/_data/backups offsite:diaberry-backups --exclude='.*' -v
rclone ls offsite:diaberry-backups
```

The first line copies the archives to a folder called `diaberry-backups` on the
`offsite` remote (made if it is not there; on a service that works in buckets,
the name before the slash would be the bucket). `copy` only adds what is new or
changed, and never deletes anything over there. `--exclude='.*'` skips the
hidden half-written file that exists while a backup is being made. The second
line lists what arrived. If the folder from step 1 of the rsync recipe above was
a different one on your server, use that one.

**4. Run it after every nightly backup.** The nightly backup is a systemd job on
the server, called `diaberry-backup.service`. This adds the copy as a last step to it:

```sh
mkdir -p /etc/systemd/system/diaberry-backup.service.d
cat > /etc/systemd/system/diaberry-backup.service.d/offsite.conf <<'EOF'
[Service]
ExecStartPost=/usr/bin/rclone copy /var/lib/docker/volumes/diaberry_storage/_data/backups offsite:diaberry-backups --exclude=.* --config /root/.config/rclone/rclone.conf
EOF
systemctl daemon-reload
```

`ExecStartPost` is "and then, when that has worked, do this". If `command -v
rclone` prints a path other than `/usr/bin/rclone`, use that one. Try the whole
chain once now, read how it went, and leave the root shell:

```sh
systemctl start diaberry-backup.service
rclone ls offsite:diaberry-backups
journalctl -u diaberry-backup.service -n 20
exit
```

This is a separate file next to Diaberry's own, so an update of Diaberry leaves
it alone. It runs when the timer does: running `diaberry-backup` yourself does
not trigger it, so for a one-off copy, use the `rclone copy` line from step 3.
If the copy ever fails, the job shows as failed in `systemctl status
diaberry-backup.service`, even though the backup itself was made. A server
without systemd can use a line in root's crontab instead (`crontab -e` as
root), a good while after the backup: `30 5 * * * /usr/bin/rclone copy … --config
/root/.config/rclone/rclone.conf`, with the same folder, remote and flags.

### By hand, now and then

On the machine that runs Diaberry, copy the archives out of the container into a
folder:

```sh
mkdir -p ~/diaberry-backups
docker cp diaberry:/rails/storage/backups/. ~/diaberry-backups/
```

(Put `sudo` in front of `docker` if it asks for it.) This works on Linux and on
a Mac alike, and needs nothing beyond Docker. Then take the folder somewhere
else: onto a USB drive, or to your own computer with `scp -r
you@your-server:diaberry-backups ~/`. A copy made by hand is only as fresh as
the last time you did it, so pick a day (the first of the month, say) and put it
in your calendar.

### If Diaberry runs on a Mac

Docker on a Mac runs inside a small hidden Linux machine, and the volume lives
in there. There is no folder on your Mac to point `rsync` or `rclone` at, which
is why the recipes above need a Linux server. On a Mac, use `docker cp`, and
send the copy somewhere that is not this Mac. A copy in your home folder is on
the same disk as the diary and protects nothing, so put the folder on an
external drive, in a folder that iCloud Drive, Dropbox or a similar service
syncs (the files are locked, so that is fine), or hand it on with `rclone copy
~/diaberry-backups offsite:diaberry-backups` (rclone is `brew install rclone`).

To make it happen every morning, save the copy as a script:

```sh
cat > ~/copy-diaberry-backups.sh <<'EOF'
#!/bin/sh
# launchd's PATH has no docker in it, so add the usual places for it.
PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:$HOME/.orbstack/bin:$HOME/.docker/bin"
mkdir -p "$HOME/diaberry-backups"
docker cp diaberry:/rails/storage/backups/. "$HOME/diaberry-backups/"
# Add the line that sends the folder somewhere else here, if you use one.
EOF
chmod +x ~/copy-diaberry-backups.sh
```

Then have launchd (the Mac's own scheduler, which also runs a missed job when
the Mac wakes up) run it at 6:30 each morning. Change the first line to
`$HOME/pull-diaberry-backups.sh` if this Mac is the one pulling from a server
instead:

```sh
SCRIPT="$HOME/copy-diaberry-backups.sh"

cat > ~/Library/LaunchAgents/local.diaberry-offsite.plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>local.diaberry-offsite</string>
  <key>ProgramArguments</key>
  <array><string>$SCRIPT</string></array>
  <key>StartCalendarInterval</key>
  <dict><key>Hour</key><integer>6</integer>
        <key>Minute</key><integer>30</integer></dict>
  <key>StandardOutPath</key><string>$HOME/Library/Logs/diaberry-offsite.log</string>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/diaberry-offsite.log</string>
</dict></plist>
EOF
launchctl load ~/Library/LaunchAgents/local.diaberry-offsite.plist
```

The Mac's own nightly backup is made at around 3 a.m., and only while you are
logged in and the Mac is awake (see [How Diaberry tells you](#how-diaberry-tells-you)).

### Three things people get wrong

**1. Keeping the key next to the copies.** A copy is locked, and the key opens
it. If the key sits in the same cloud account or the same folder as the copies,
the lock is only as good as that account. Keep the recovery key in your
password manager, which is where the installer asked you to put it, and nowhere
near the copies. If you have changed keys, keep all of them.

**2. Never trying one.** Every backup plan fails the same way: on the day you need
it, you find the key does not match, or the copy is empty, or nobody remembers
the steps. Do it once, while nothing is wrong. Take one archive from your copy
(not from the server) and look inside it with your key. This changes nothing
anywhere. On a computer with Docker, from the folder that holds the copy and
the key file:

```sh
docker run --rm --user "$(id -u):$(id -g)" \
  -v "$PWD/diaberry-backup.key":/key:ro -v "$PWD/diaberry-backups":/backups:ro \
  --entrypoint sh ghcr.io/diaberry/diaberry:stable \
  -c 'age -d -i /key /backups/diaberry-2026-08-21.tar.age | tar -tf -'
```

(Or, with [age](https://github.com/FiloSottile/age) 1.3 or newer on your
computer: `age -d -i diaberry-backup.key diaberry-backups/diaberry-2026-08-21.tar.age | tar -tf -`.)
A list that includes `diaberry.sqlite3` means that archive is whole and
that the key is the right one. For a full rehearsal, do the steps in
[Bringing it back on a new machine](#bringing-it-back-on-a-new-machine) on a
spare computer.

**3. Forgetting the boot secret.** The nightly backups do **not** contain your
`SECRET_KEY_BASE`, the secret that Diaberry's server starts with and that locks
the private parts of your diary: your name, date of birth, everything you wrote
and your Nightscout secret. Without it, the private parts of a restored diary
stay locked for good, and nobody, Diaberry included, can open them. It is not
the recovery key, and it is not in any backup. Copy it into your password manager once; it does not
change. It is in the file the installer made: `/etc/diaberry/env` on Linux (only
`root` can read it), `~/.config/diaberry/env` on a Mac.

```sh
sudo grep '^SECRET_KEY_BASE=' /etc/diaberry/env
```

(On a Mac, leave off `sudo`, and use the other path.) If you started the container
yourself, it is the value you gave it.

Also keep the **address** you chose at install. Passkeys are tied to it, so a new
server has to answer at the same address, or your passkeys will not work. That
is not the end of the road: [signing-in.md](signing-in.md#getting-in) has the
recovery link that gets you in without one.

### Bringing it back on a new machine

This is what the day looks like, once the old server is gone. You need: the
copy of an archive, your recovery key, your boot secret, and the address.

1. **Get a machine with Docker**, and point your address at it, if it is a
   domain.
2. **Put the old boot secret in place before you install.** The installer finds
   it and keeps it. (On a Mac, the folder is `~/.config/diaberry`, and leave off
   `sudo`.)

   ```sh
   sudo mkdir -p /etc/diaberry
   echo 'SECRET_KEY_BASE=paste-your-old-secret-here' | sudo tee /etc/diaberry/env >/dev/null
   sudo chmod 600 /etc/diaberry/env
   ```

3. **Install Diaberry as usual** ([the README](../../README.md#get-started)) and give
   it the same address. The installer says it *found your encryption secret from
   last time*, and then shows a new recovery key. Save that one too, next to the
   old one: the old key opens the old archives, the new key opens what this
   machine makes from now on.
4. **Put your copy and the key on this machine.** Say the archives are in
   `~/diaberry-backups`, and the key is in `~/diaberry-backup.key` (one
   `AGE-SECRET-KEY-…` line, or several).
5. **Restore.** It is the restore from
   [Going back to an earlier night](#going-back-to-an-earlier-night), except
   that the archive is a folder you mount and not one in the volume:

   ```sh
   docker stop diaberry
   docker run --rm \
     -v diaberry_storage:/rails/storage \
     -v ~/diaberry-backup.key:/tmp/backup.key:ro \
     -v ~/diaberry-backups:/backups:ro \
     -e BACKUP_IDENTITY=/tmp/backup.key \
     --entrypoint bin/restore \
     ghcr.io/diaberry/diaberry:stable /backups/diaberry-2026-08-21.tar.age
   docker start diaberry
   rm ~/diaberry-backup.key
   ```

6. **Sign in** at the address with your passkey. Then check a few days, and
   point Trio, Loop or AndroidAPS and any follower apps at the address if it
   changed.

## I'm moving to a new server

This is what the **full backup** is for: a single file, locked with a password,
that takes your whole diary to a new Diaberry (a new server, your own Diaberry
to a hosted one or back, or a new domain).

Profile → **Export my data** has two downloads, and each asks for your passkey.

- **Download a full backup** is everything you wrote, set or logged, in one file
  called a `.berry`, always all of it: your readings, treatments and the loop's
  own numbers, your tags, questions, visits and reports, your Therapy sheets and
  their history, your experiments, the patterns you ignored, your time zones,
  your details and your photo. It is what a whole diary is made of, to bring to
  a new Diaberry. **It asks you for a password first, typed twice, and the file
  is locked with it.** Diaberry suggests a strong one that you can copy into a
  password manager, or you can type your own (at least 16 characters).
  **If you forget the password, nobody can open the file, not even Diaberry.**
- **Download CSV files** is a zip of spreadsheets for reading, not for moving:
  readings, treatments, insulin and carbs, for as far back as you pick.
  **They are not locked**, so anyone who gets them can read them. It holds
  `readings.csv`, `treatments.csv`, `insulin.csv`, `carbs.csv` and a `README.txt`
  that explains every column. `readings.csv` starts with
  `date,time,glucose,unit,timezone` (the clock each reading's date and time are
  written in), then `utc`, the exact instant; every other file ends the same way.
  A label that begins with `=`, `+`, `-` or `@` is written with an apostrophe in
  front so that a spreadsheet shows it and never runs it, and the pictures some
  AID presets carry in their names are left out (the app keeps the name as sent).

A `.berry` is locked with [age](https://github.com/FiloSottile/age), the same
tool that locks the nightly backups, using your password, so it needs nothing of
Diaberry to open: `age -d diaberry-2026-09-30.berry > diaberry.berry.gz` asks
for the password, and under that is plain text under a gzip. `gunzip -c
diaberry.berry.gz | head` shows it, one JSON record a line, and SPEC §8.12 writes
the format down. The button calls it a backup because that is what it is to you:
the file to keep so you can get everything back. It is not the same thing as the
nightly backups above, which are a copy of the disk: they need your recovery key
to open and this server's boot secret to be read in full. A `.berry` can be
opened by anyone who has it and its password, on any server. **Keep it as you
would keep your data**, because that is what it is, and keep the password where
you will find it. A `.berry` made before passwords were added has no lock, and
still imports as it always did.

It leaves out the keys on purpose: your passkeys, follower links (and what you
named them), the upload password, which AID app you use, and the Nightscout
address and secret. After moving to a new server you pick your app and connect
again, point Trio, Loop or AndroidAPS and any follower apps at the new address,
and make follower links again. It is a download you make yourself, so it is only
as fresh as the day you made it. It is a good thing to download now and then
and keep somewhere safe, but it does not replace the nightly backups.

### Moving, step by step

To move a diary to a new server, or from your own Diaberry to a hosted one (or
back):

1. On the old Diaberry, Profile → Export my data → **Download a full backup**.
   Choose a password and keep it with the file somewhere safe: anyone who holds
   both can read your diary.
2. Set up the new Diaberry and open its sign-up link. On the first screen choose
   **Import from backup** and pick the file. It asks for the password, then reads
   the file before anything is kept, and you are shown what is in it: whose it
   is, the days its readings cover, and how many readings, visits, reports and
   experiments.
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

## The backup key

The nightly backups are locked with a key pair. The **public half** sits on the
server, in the same env file as the boot secret, and can only lock, never open.
The **private half**, the recovery key, is shown to you once and not stored
anywhere, and it is the only thing that opens a backup. Lose it, and the
backups it locked cannot be opened by anyone.

**New installs get a post-quantum key.** Locks in common use today could one day
be broken by a large quantum computer, and a locked copy that sits in the cloud
for years can be saved now and opened then. The newer kind, made with `age-keygen
-pq`, holds up against that, and costs you nothing: a backup locked with it has
post-quantum encryption. An older install has a classical key. It still works, and Diaberry never swaps it by itself, because a
new private key has to be shown to a person. When you are ready, run this on the
server, in a terminal:

```sh
diaberry-backup --new-key
```

It shows the new key once, waits for Enter, then makes a backup with it. The
server needs Diaberry's current version for this (`diaberry-update`). Profile
offers it too, in a card, while your newest backup is locked with a classical key.
Once it has worked, Profile → About says so: "Backup made last night with
post-quantum encryption".

**Keep your old key.** Backups made until now, and any copy you made elsewhere,
still open only with that one. The ones on the server are removed after a week;
a copy you made yourself stays locked with the old key for as long as it exists.
When you restore, one key file can hold both keys, one on each line, and the
restore tries each (`~/diaberry-backup.key` in the steps above).

**Without a key the backup refuses to run.** A backup script whose failure
mode is a silent, readable copy of your entire medical history is not one worth
having. If you genuinely want a plaintext archive, `BACKUP_ALLOW_PLAINTEXT=1` on
the underlying `bin/backup` says so out loud:

```sh
docker exec -e BACKUP_ALLOW_PLAINTEXT=1 diaberry bin/backup
```

## When you delete your account

Profile → **Delete your account** puts the server back to a fresh install, and
the copies of your data that sit in its volume go with it: every reading and
treatment, your Therapy sheet and its history, your experiments, the patterns
you ignored, your time zones, everything the app cached or queued, and the
database snapshots and backup archives kept in `storage/snapshots` and in
`storage/backups` (or wherever `BACKUP_DIR` points), and the old diary a
restore kept aside (`production.sqlite3.before-restore-` and a number). It asks for the word
`DELETE` and your passkey, it cannot be undone, and nothing on the server is
kept back to undo it with, so download what you want first (Profile → Export my
data; the dialog offers a full backup too, above the word you type). The app
stays installed and takes this browser straight back to the sign-up. If a copy
could not be removed, the screen after it says which.

What it cannot reach is yours to delete:

- **Backups you copied off the server.** Whatever your rsync pull, your rclone
  job, `docker cp` or a copy by hand put somewhere else is outside the
  container. They are locked, and they are still your whole history.
- **The host's own disk.** A snapshot of the machine or of its volume, taken by
  your provider or your backup software, is not something Diaberry can see.
- **Logs.** `docker logs diaberry` is kept by Docker on the host, not in the
  volume. It lists each request with its date and address; what you typed is
  filtered out, but the lines are not erased.
