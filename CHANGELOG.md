# Changelog

Updates install themselves, so a version number never means "you have something to do". The first number goes up when Diaberry becomes something quite different, like a new way for your data to arrive. The middle number goes up when there is something new to use. The last number is for fixes, and for releases where nothing you would notice changed. More about this is in [the maintainer's guide](docs/guide/maintainers.md#choosing-the-number).

## Unreleased

### Added
- **Time machine, at the bottom of Patterns.** Every month you have, as far back as your diary goes, drawn as a snail with one turn for each year. See your time in range, your lows, your insulin or your carbs: the darker the month, the more of it. Press a month for its days, and a day to open it; the arrow on that day brings you back to where you were. On a phone, it is a box above the number boxes that opens it full screen. It does not tell you whether you got better. It shows you, and you decide.

### Changed
- **Patterns says things in fewer, plainer words.** "You go low at night more often when you are under 6.0 around 11 pm." "The same carbs raise you about twice as much at breakfast as at dinner." "Lunch raises you 2.2 less when you bolus ten minutes before." "Your pump sites work best on day one, 83% in range, and worst from day four, 69%." The numbers behind them are there when you open the pattern.
- **A preset is named only when it makes a difference.** Patterns now looks at the same time of day without it: "With Running on, you went low 5 out of 8 times. Without it, at the same time of day, never." If you go low as often without it, or use it every day, it says nothing.
- **Mornings that run high and mornings that climb are one pattern.** They were two ways to say the same thing. You see the one that can tell you more.
- **Lows that turn into highs say something useful without carbs logged.** "You were usually back in range after about 30 minutes, and then went up to about 12.4 mmol/L."

### Removed
- **Five patterns are gone: highs over four hours, weekends against weekdays, missing sensor data, insulin at night over time, and the first day of a sensor.** They added more to read than they told you. How much your sensor saw is still among the numbers beside the page.
- **Lines that count nothing, like "Zero mornings did not climb", are gone,** and so is the one about lows shorter than 15 minutes. Those short dips still don't count as lows in Patterns.

### Security
- **Updated Thruster, the small web server in front of Diaberry.** The old version was built with a release of the Go language that has six known flaws. They could let someone slow a server down or use up its memory, not read your data.

## 3.11.0 - 2026-12-26

### Added
- **A new pattern: highs that won't come down.** When you stay above 10.0 mmol/L (180 mg/dL) for over four hours, three times or more in a period, Patterns says how often: "Five times this month you stayed above 10.0 for over four hours". Open it to see when each one started and ended and how high it went. It needs nothing logged. If your own high limit is above 10.0, it uses yours. When Patterns also knows something else about your highs, like which part of the day they come in, that goes first and this one waits behind "See more".
- **A new pattern: high nights after a late bolus.** "On seven of nine high nights, your last big bolus (over 3 U) was after 8 pm." It counts only boluses you gave yourself, not your loop's, and leaves out small corrections and any bolus you took when you were already high. It stays quiet when your other nights look the same. If your loop does all the bolusing, you will not see it.

### Changed
- **If you log carbs, Patterns says in one place that your mornings run high and that breakfast rises more than your other meals.** Those were two patterns about the same part of the day. Now it is one: "13 of 14 mornings ran above range", and under it "Breakfast rises about twice as much as dinner for the same carbs". Lunch and dinner work the same way, "Ask my clinic" asks about both, and there is room for something else among the three. If you don't log carbs, nothing changes.

### Fixed
- **The pattern about new sensors no longer says a sensor "read about the same" when it did not.** If seven of your eight sensors read low at first and one read high, it now says "One sensor did not read low".

## 3.10.0 - 2026-12-26

### Added
- **A new pattern: your glucose in the evening, and the night after it.** When nights that start lower for you end in a low much more often than nights that start higher, Patterns says so, with the numbers: "When you were under 7.0 mmol/L around 11 pm, you went low that night six times out of ten". It needs nothing logged, and it stays quiet when your own nights do not show it.

### Changed
- **The pattern about your lows says what came before them, when it can.** If exercise, a preset, a big bolus or a lower evening came before at least half of your low days, that is what you see first. When the lows were is on the card at the top already, and that pattern waits behind "See more". Diaberry knows about exercise only from an override or temp target with a name like "Gym" or "Walk".
- **A quick dip is no longer a low in Patterns.** A low counts there when it lasted 15 minutes or went under 3.0 mmol/L (54 mg/dL), whether the pattern is about your low days or about lows after exercise, a preset or a big bolus. The one about your low days also says how many of them went that low. The card at the top, your diary and your percentages still count every reading.
- **Patterns now shows one thing about your lows, one about your highs, and one that is useful or good news.** It used to show the three with the highest score, and that was often the same three, while something like "Breakfast rises about twice as much as lunch" was found and never shown. Anything else it found is behind "See more". The patterns in a printed report are picked the same way.
- **Ignoring a pattern hides only that one.** If you ignored your mornings running high, Patterns used to say nothing about your afternoons either. Now they get their turn, from the next day; until then the spot stays empty. The same goes for lows: ignoring your night lows does not hide lows in the evening. Patterns you ignored before stay ignored.
- **The two patterns about lows are one.** When your lows are at night, it says first whether your loop had already cut your basal before them, and "Ask my clinic" asks about your overnight basal.
- **The two patterns about what happens after a low are one.** It says how many of your lows turned into a high within two hours, and how long you usually took to come back in range.
- **"Days swung more than 40% around their average" is gone from Patterns.** It could not say when or why, and the lows and highs behind those days have patterns of their own. Your variability is still among the numbers beside the page.
- **Patterns no longer repeats the card above it.** "More time in range than the 2 weeks before" was both the headline of the card and a pattern under it. It is only the headline now.
- **Two patterns need more than three times to speak up.** Three lows after a big bolus are a pattern out of ten boluses, and chance out of sixty. The one about big boluses and the one about lows that turn into highs now need at least one in five.
- **When your mornings run high because you were already climbing before breakfast, that is what you see first,** with how many mornings it was by 6 am. If your glucose is flat until breakfast, it still says how many mornings ran high.
- **"Your best stretch" comes last.** A long run of good days used to push out something you could use.
- **A weekday is called hard only when it really looks like one.** With four Mondays in a month, one is always the lowest by chance. Patterns now needs twelve weeks, and most of those Mondays have to have been harder, before it says so. You will see that pattern less often, and only over 90 days.

### Fixed
- **"Your best stretch" no longer counts across days you have hidden.** With days hidden by a tag it could say "9 days in a row" about nine days spread over twelve.
- **Patterns no longer says you ate nothing when you only logged nothing.** The pattern about mornings that climb says "no carbs and no bolus logged", and only on days you logged carbs. With carb counting off it leaves food out, and "Ask my clinic" no longer asks about your basal when breakfast could be the reason.
- **The pattern about bolusing before a meal says how much less you rose, which is what it measures.** It used to call that number a lower peak, and the real difference between the peaks could be something else.
- **"The loop still had insulin working" is said only when it was clearly more than usual for you at that hour,** and it tells you what usual is. There is nearly always some, so the old sentence was true on good days too.
- **"More insulin for the same numbers" is said about your nights only when the numbers really stayed the same.** It could also say it when your nights had gone up.
- **If you don't log carbs, Patterns no longer calls your meal boluses corrections.** With no carbs next to it, every bolus before a low was called a correction bolus. Now it says only "a bolus".
- **Patterns no longer says when you ate, because it does not know.** It knows when you logged carbs, so it says "15 minutes before the carbs you logged" instead of "15 minutes before eating".
- **The line under a pattern about lows counts the same lows as its title.** It could say "13 of your 17 low days were between 3 and 6 am" and then "On 16 of them".

## 3.9.0 - 2026-12-26

### Changed
- **A new override, temp target or Loop preset is set up first and goes on your timeline once, when you press Create.** After you have started tracking, adding one used to write a timeline line for every setting you filled in and offered "Save and monitor it" on each, to watch an override that had never run. Now a new one says "Setting up", its settings save with a plain Save, and nothing is logged until you press "Create Override" (or "Create Temp Target", "Create Preset"). "Add new" waits until you have created it or thrown it away. The timeline then says "Override · Sleep, Added", and taking one away says "Removed". Changing a finished one is logged, and can be monitored, like any other setting. Nothing changes before you start tracking, or for overrides you already have.
- **While an override is open on the Therapy page, its title row no longer repeats the numbers.** The settings are right there below it, so the row says only "Setting up" while it is new and nothing once it is built. Shut it again and the short summary, like "80% · 1 h", is back.
- **On the Therapy timeline, several changes to one override on the same day fold into one line.** Setting up Sleep, then changing three of its settings, used to be four lines in a row. Now it is "OVERRIDE · SLEEP, 3 changes", with the settings that moved written beneath, and a tap opens the lines one by one, each with its own reason. A single change is still a line of its own, and so are "Added" and "Removed".

### Fixed
- **Safari's new Adaptive Dark Mode no longer repaints Diaberry.** Safari on iOS 27.3 can darken a website that says it is light, and in doing so it changed the colours that mean low, in range and high, so a reading could look like something it was not. Diaberry now tells Safari to leave its colours alone, on every page, and keeps its warm light look on a phone that is set to dark. If you opened Diaberry on that update and the colours looked off, this is why; they are the real ones again. Diaberry still has no dark theme of its own.
- **On the Therapy timeline, a change to an override's setting says which override.** A line used to read "Duration 1 h → 7 h" with nothing to say whether it was Sleep's or Workout's. It now has the override's name above it, like "OVERRIDE · SLEEP", and a setting of your loop app's own has no label. Lines you already have are named where the override still exists, and the same name appears in the text of an experiment you start from such a change.
- **A duration on the Therapy page is typed as hours and minutes.** An override, a temp target or a Loop preset used to take only minutes, so a seven-hour sleep override meant working out 420 yourself. There are now two boxes, hours and minutes, and an empty one counts as zero: 7 hours is a 7, half an hour is a 30. Typing 90 minutes turns into 1 hr 30 min when you leave the box.
- **Trio's overrides are called overrides on the Therapy page.** Adding something under Adjustments offered "Adjustment" and "Temporary Target", words Trio does not use. It now offers "Override" and "Temp Target", the same as the tabs and buttons on your phone, and an override you already added is titled "Override · Name" from now on.

### Security
- **Seven security fixes in the software Diaberry is built on.** The one that matters most is in the web server, Puma: a single misbehaving visitor could have made Diaberry slow or unreachable for everyone else (GHSA-g9rf-rjhq-wqqj). Nokogiri, which reads web page code, had one where specially made input could slow it down (GHSA-v6f4-g4fj-6x42). The other five are in smaller parts. All seven are closed.

## 3.8.1 - 2026-12-14

### Changed
- **The README, the first page people see on GitHub, now says what Diaberry does in the same words as diaberry.org.** It starts with who Diaberry is for, sorts what it does by who it helps (you, your care team, the people who care about you), and shows three ways to get started: point-and-click on Railway, your own server, or a Raspberry Pi. Nothing in the app itself changed.

## 3.8.0 - 2026-12-09

### Added
- **The installer offers a lighter mode on small machines.** If it finds less than about 2 GB of memory, it asks whether to run Diaberry in a lighter mode that uses about 150 MB less. Before, you had to edit a settings file by hand. Bigger machines are not asked, and nothing changes for them.
- **Two install guides.** One for any server or Mac with 2 GB or more, with an example for a rented server, a Mac mini and a home server. One for small machines and the Raspberry Pi, with the 64-bit system, storage, and the lighter mode. The old section on the lighter mode moved into it.
- **A setup code, for hosts where you cannot read the server log.** On a one-click host such as Railway there is no terminal to find the setup link in, so the first page can ask for a code instead. You set `SETUP_CODE` (at least 16 characters) in the host's settings, paste it on the first page, and the setup opens for the same half hour as with a link. It stops working the moment the account exists. Installs made with the installer are not affected. A phone is now asked to use a computer before it is asked for the code, not after.
- **On Railway, Diaberry now makes its own nightly backup.** Railway's Hobby plan has no volume backups, so after you create your passkey Diaberry shows a backup key, once. Copy it into a password manager. Every night after that it makes a locked copy of your diary and keeps a week of them, and Profile shows when the last one was made, and says so if they stop. If you set Diaberry up before this existed, Profile has a button to make the key. Without the key the copies cannot be opened. They sit on the same disk as the diary, so they protect you from a mistake and not from losing the disk. Installs made with the installer are not affected.

### Changed
- **The key that opens your backups is now called the backup key**, everywhere: in the installer, in Profile and in the guides. Some places called it a recovery key before. It is the same key.
- **The installer now says when a system is 32-bit.** Diaberry runs on 64-bit systems only. On a Raspberry Pi with the 32-bit Raspberry Pi OS, the install used to fail at the download with a message from Docker that did not say why. It now stops and tells you to use the 64-bit version.
- The installer now shows how much memory it found.

## 3.7.0 - 2026-12-08

### Changed
- **An image the project did not sign is now refused.** Every image the project publishes is signed with its own key. The installer and the updater check that signature before they run anything new, and stop if it is missing or does not match. Your running Diaberry is left alone. If one machine cannot reach the signature, you can turn the refusal off for it by putting `DIABERRY_REQUIRE_SEAL=0` in its `install.conf`. The signature is a classical one, not post-quantum.

## 3.6.1 - 2026-12-07

### Changed
- **The licence is now AGPL-3.0-or-later**, in place of the O'Saasy License. It is a recognised open-source licence. You can use, change and share Diaberry. If you run a changed copy as a service for other people, you have to offer them your changes.
- From now on the release notes live in this file, and each release page on GitHub is made from it. The notes for the older versions were written afterwards, from the history.
- The README now says what Diaberry is: its own app that speaks Nightscout's language, so your loop and your follower apps can use it without changes. The technical notes no longer quote other projects' code. They describe it in words.
- The installer no longer says that Diaberry is "privately distributed". If the download is refused, it now says so plainly, and tells you how to sign out of an old, expired GitHub sign-in, or sign in to a private copy of the image.

### Fixed
- **Patterns no longer names a time of day that is not really a pattern.** The low-days card used to pick the part of the day with the most low days, even when that was only one of two. With one low day at lunchtime and one late at night, it could say "one of your two low days was between 11:00 and 12:00" and make that sound like a pattern. Now it names a time of day only when more than half of your low days are in it. Otherwise it says they came at different times of day.
- Deleting your account now also deletes the old copy of your diary that a restore keeps. Before, the screen said everything was gone while that copy was still on the disk. After a restore, you are now told where the old copy is, and that you can delete it once the restore looks right.

## 3.6.0 - 2026-12-07

### Added
- **You can lock a backup with a password.** When you download a full backup, Diaberry now asks you to choose one. It suggests a strong password you can copy, or you can type your own (16 characters or more). If you forget it, nobody can open the file, not even us. The lock is the standard tool `age`, so you can also open the file without Diaberry, with `age -d`. When you import a locked backup, Diaberry asks for the password, in Profile and in the setup wizard.
- **New backup keys use post-quantum encryption**, a newer kind of lock. Your nightly backups are locked with a key you were shown once when you set up backups. New keys are now the newer kind. Older keys keep working. To switch, run `diaberry-backup --new-key`. Profile tells you when this is possible. Keep your old key, because it is still needed to open the older backups. Profile → About says when your latest backup has the newer lock.
- **The connection to your Diaberry also uses post-quantum key exchange**, if your Diaberry has its own public address and your browser or app supports it. This was already on. A check now makes sure it stays on.
- **Releases are signed.** The project now signs every version. The installer and the updater check the signature before they run anything new. This version (3.6.0) was built before signing started, so it has no signature. For now, a missing signature only shows a note and the update goes ahead. Nothing is refused yet.
- **No more black screen on iPhone.** Opening Diaberry from the home screen now shows the paper colour and the berry. Before, the screen stayed black until the server answered, which could take up to half a minute.

### Changed
- The backups guide is rewritten around three plain questions. It says "post-quantum encryption" only where it is true: the backup keys, and the connection above.

## 3.5.0 - 2026-12-06

### Added
- **A guided tour after setup.** A moving cursor shows you seven screens on example data: the Diary, one day, Patterns, Therapy, Appointments, Reports and Sharing. You only watch. Nothing in it changes your own data. You can skip it, and it waits in Profile if you want it later.
- **A new setup screen.** While your first days load, you watch your Diary build itself, and then it opens.
- **Docs and bug reports from Profile.** There are two plain links: "Read the docs" and "Report a problem". The bug form opens with your Diaberry version and the screen name already filled in. It never includes your address, your data or anything else about you.
- **More in Profile → About.** It shows when this version first started and when Diaberry last checked for updates. If an update fails, it tells you what is safe.
- **Your backup recovery key is made at install.** The installer shows it once and runs the first backup. If you install without a terminal, it now tells you backups are not on yet, instead of quietly doing nothing.
- **A notice that Diaberry is not a medical device**, and whose product names it uses. It is under the Create button in setup and at the bottom of About.
- **A low-memory switch.** Setting `DIABERRY_LOW_MEMORY=1` runs Diaberry as one process instead of six, which uses less memory. It stays off unless you turn it on.
- All the error pages (page not found and so on) now look the same.

### Changed
- **Setup on a phone asks you to use a computer.** Nobody installs a server from a phone, and the wizard ends by making a passkey on a small screen. Signing in and everything after setup work on a phone as before.
- **Pens are not supported, and Diaberry now says so.** The waitlist and the promise of "maybe later" are gone.
- **Therapy tells Loop and AndroidAPS users that their settings list is still in beta.**
- **Diaberry needs 1 GB of memory or more.** The guides used to say 512 MB. We measured it: on a 453 MB machine the system shut Diaberry down within the first few pages. The installer now warns you below about 900 MB, but still installs.
- **Backups keep 7 nights instead of 30.** Each backup is a full copy of your diary, so the newest one already has everything. You can change it with `BACKUP_KEEP_DAYS`.
- The programming language Diaberry runs on (Ruby) is updated to 3.4.13. This closes seven security advisories from 18 November.

### Fixed
- **A long history import no longer starts over from today when one request fails.** On a shaky connection it never got far (about 20 of 1,800 days when one request in six failed). Now each request tries up to three times. If Nightscout still cannot be reached, the import waits and carries on from where it stopped, for up to three days.
- **An import that was killed halfway is noticed.** If the import was stopped (out of memory, power cut), Diaberry believed it was still running for six hours, and no new readings arrived meanwhile. Now it notices after 15 minutes and finishes the job.
- In Sidecar mode, loop status numbers that failed to download are now downloaded again next time, instead of being skipped.
- A failed backup no longer deletes a good backup made earlier the same day.
- Opening Patterns on 90 days no longer holds on to about 40 MB of memory for each web thread.

### Security
A review of the code in early December found the problems below. All of them are fixed in this version.
- Two upload addresses, which come with Rails' file storage, would accept files from anyone who could reach your server, with no limit on size or number. Diaberry does not use them. They now answer "not found".
- Diaberry used to read a huge request completely before refusing it. Now it refuses by the size the sender announces, before reading anything.
- If you changed your Nightscout address and left the secret field empty, the saved secret was sent to the new address. Now a saved secret is only ever sent to the address it was saved for.
- Making a new upload password only needed you to be signed in. Now it asks for your passkey, like downloading your data does.
- Adding a new passkey now needs approval from a passkey you already have.
- Passkey checks now confirm that the device really checked it was you (fingerprint, face or PIN), and not only that it was asked.
- Logs no longer contain your Nightscout address, your diagnosis date or file names. The access log of the web front end is off.
- A profile picture must be an image type Diaberry can draw. One image type (SVG) used to break every page that shows your picture.
- Updated libraries, including two that had critical advisories.

## 3.0.3 - 2026-11-20

### Security
- Updated the libraries Diaberry is built on. This closes all 44 warnings that GitHub's dependency scanner had open on the released version (1 critical, 6 high, 29 moderate, 8 low). The critical one was in Rails' file storage. We did not check whether it could actually be reached in Diaberry.

### Fixed
- Reading a backup file works again with the newer JSON library.
- The circle with your initials is centred properly.
- After switching update channels with `diaberry-update --channel`, About shows the new channel.

## 3.0.2 - 2026-10-25

### Changed
- **The summary card on Patterns is redrawn.** "Time high" replaces "ups and downs". The numbers sit on one line, with arrows. When there is not enough to compare, one message says why. A grey line tells you which trips and Therapy changes the period includes.
- The tiles on Patterns now cover the same hours as the patterns, the experiments and the sentences. Sensor wear counts every day that counts, on every screen that shows it. "An hour and a half" is now written that way, and not as "90 minutes".

### Fixed
- The "Low days" title now counts only the low days in the part of the day it names.
- Updating part of a page no longer makes the page jump back to the top.

### Security
- Updated one library (`crass`) to close a security problem (GHSA-pq4g-8rxf-4g29). Specially written CSS could get past a filter.
## 3.0.1 - 2026-10-06

Nothing changed in the app. One of our own tests failed in the evening, when Tokyo was already on the next day. It now passes at any hour.

## 3.0.0 - 2026-10-05

### Added
- **Patterns and experiments.** Patterns finds things in your days, like "your nights run high on Tuesdays". It always shows the days behind a claim, and how many there are. If you do not log carbs, it uses your loop's numbers instead. An experiment tells you whether a change you made worked. You pick the change, and later Diaberry tells you what happened and how sure it is, or says nothing when it cannot tell. (They first appeared in 2.0.0, and this version builds them out.)
- **Time zones and trips.** Tell Diaberry about a trip or a move, and your days are filed in the right time zone. A day is drawn at its real length, and reports and exports say which days were on another clock.
- **Full backups.** One file (`.berry`) holds everything you wrote, set or logged. Download it from Profile, and restore it from Profile or from the setup screen. You can also check a file without importing it. There is a zip of spreadsheets too, with your readings, treatments, insulin and carbs. Deleting your account now clears everything: the cache, the queue, the copies on the disk and the database files.
- **A 12-hour or 24-hour clock**, your choice, used everywhere.
- **A better day view on a phone.** There is a Diary button, a date chip and next and previous day, and the chart can be read with a finger. Swipe sideways to move between days. Phones held sideways and some iPhone quirks are fixed.
- **Loop and AndroidAPS can be chosen in setup**, next to Trio. Diaberry's doors for them were already built in 2.0.0, but setup kept them greyed out until now.
- **The Therapy sheets are redone.** Trio's follows the order of Trio's own screens, and its presets fold away. Loop and AndroidAPS have sheets that match what those phones show.
- **Add another phone** from Devices, with a QR code.
- **A README and a guide for people arriving for the first time**, with screenshots. `docs/guide/` is the manual for whoever runs Diaberry.
- The licence (O'Saasy), and the `CONTRIBUTING.md` and `SECURITY.md` files.

### Changed
- **The JSON download is gone.** The `.berry` full backup replaces it. The CSV download is now a zip.
- Most people can ignore this one. If you built Diaberry from the unreleased commits before 0.1.0 and still use the old credentials file, update to 0.1.0 (or any version up to 2.0.1) and run `diaberry:rotate_keys` first, then update to this version. The task is removed here. Every released version already starts from `SECRET_KEY_BASE`.
- Clean-up behind the scenes: the Kamal tool, unused code and unused design colours are removed.

## 2.0.1 - 2026-09-11

Nothing changed in the app. The README and the docs now open with what 2.0 is, the three branches (dev, edge and main) are written down, and every release now gets a page on GitHub.

## 2.0.0 - 2026-09-11

**Diaberry now has its own doors, so Nightscout is optional.**

### Added
- **Default mode: your loop uploads straight to Diaberry.** Diaberry answers like a Nightscout would, so your loop only needs a new address and one upload password. Trio works, and we tried it with a real Trio. Loop and AndroidAPS are shown in setup but greyed out, with a note that they are not available yet. Until they are, you can use Diaberry on the side of your Nightscout.
- **Follower apps can read from Diaberry.** You send a person a share link. They get a page and one address that follower apps accept. Diaberry understands versions 1 and 3 of the Nightscout reading API. Setup now asks first how your data comes in.
- **Sidecar mode** (reading from your own Nightscout, read-only) now checks every five minutes, and asks only for what it missed. The first import fetches two weeks. You choose whether you want more, when you connect and later in Profile.
- **One line tells you whether your data is arriving**, whichever way it comes in. The little loop light now sits on your avatar.
- **Therapy.** A sheet of your loop's settings, which you fill in yourself. It keeps a timeline of every change and your reason for it, and you can make presets. It is never filled in automatically from your phone.
- **A lane for adjustments** on the day view: temporary targets, overrides and profile switches. A flat afternoon now says why it was flat.
- **Patterns was rebuilt.** Its rules now count the days behind each claim, and experiments tell you whether a change you made worked.
- The Diary and the day view stay up to date while you have them open.

### Changed
- Setup asks the most important question first: how your data comes in. Instead of your type of diabetes, it asks when it started.
- Diaberry keeps the picture it draws, not the original photo from your phone, and you can remove it.

### Fixed
- Updating from 1.0.1 fills in the new day summaries by itself, so nobody has to do a step by hand.

## 1.0.1 - 2026-08-29

Nothing changed in the app. Two of our own automatic checks were failing for the wrong reasons. They are fixed.

## 1.0.0 - 2026-08-29

**The first version made for other people to install, and not only for its author.**

### Added
- **Insulin on board now comes from your loop.** Before, Diaberry made a guess by adding up your boluses. For people who use a loop, that guess was wrong. A loop gives most of its insulin through small basal changes, and sometimes it holds back so much that insulin on board goes below zero. Adding up boluses can never show that. Now Diaberry reads the real numbers from your Nightscout. A day without loop numbers shows no line at all, and not a made-up one. Nightscout only keeps these numbers for about a month, so the line fills in from the day you install Diaberry. Earlier days stay empty.
- **Carbs.** If you log carbs, you get a "grams a day" tile and a "carbs on board" line. Diaberry turns them on when it sees carbs logged in the last two weeks. You can also choose yourself in Profile → Carbohydrates, and once you have chosen, Diaberry never changes it back.
- **Put it on your phone.** A QR code, drawn by your own server and containing only its address, helps you do it. It asks three times, then stops, and it goes away once you have a second passkey.
- **An easier install.** On a Mac, the installer starts Docker for you (colima, OrbStack or Docker Desktop), and offers to install it if it is missing. A busy port is noticed when you are asked, not when it crashes. `diaberry-stop` and `diaberry-start` pause and resume Diaberry. Uninstall asks whether you also want to remove the data, the secret and the image. It keeps the secret with your data, so a reinstall can still read it.

### Changed
- **Nightscout comes in two kinds**: the original, and Nocturne, a rebuild. They answer the same addresses, but Nocturne ignores date filters. Diaberry now works with both. `lib/reference/NIGHTSCOUT-DATA.md` records exactly what each one returns.
- **Four syncs a day**, every six hours instead of twelve, so a late-morning appointment does not see data from the evening before. A routine sync now fetches only its recent window, and not the whole history.
- **Appointments follow your day.** There are two places to write, in the order you use them: what you want to ask before you go in, and what they told you after. The previous visit sits below, for reference. "Keep this visit" turns green once every question is ticked or you have written something.
- **A kept visit stays fixed.** It saves the real first and last day it covers (like "6 to 19 Aug", not "Last 2 weeks") and its time in range. Keeping a second visit on the same day updates today's. The last visit can now be opened in full and deleted. A question you ticked in the app prints as ticked.

### Upgrading
If you come from 0.1.0, there is nothing to do. If you deployed with `RAILS_MASTER_KEY`, with Kamal, or with a plain `docker run`, follow the steps in `UPGRADING.md` as it stands at this version's tag.

## 0.1.0 - 2026-08-23

The first tagged version: the whole app, ready to install.

### Added
- **The Diary**: a calendar of your days with time in range, a period you can change anywhere, and a side panel with the numbers that matter.
- **A page for each day**: glucose, bolus and basal on one time line. Point at an hour to read it out. On a phone, the chart can be read with a finger.
- **Tags** you can pick or paint onto a day, with a library of your own.
- **Patterns**: insights, your week, tags, and hour by hour.
- **Appointments**: the list, an archive, and visits you can reopen.
- **Reports**: a builder, a viewer, and a print layout that is the PDF.
- **Profile**, with export and erase.
- **Sign-in with passkeys** and a setup wizard. The recovery link works only once.
- **Nightscout sync.** It first asks what your Nightscout can do, then loads your history and keeps syncing.
- **Home-screen app on your phone**, with its own Apple icon.
- **One command and two questions to install**, from an official image, with nightly backups and a certificate that works on a tailnet.

### Security
- Your health data cannot be read by other users on the machine. A backup refuses to write your data unencrypted. Removing a passkey signs your other devices out. Actions that cannot be undone ask for your passkey again. A session shows up as a device you can see, and it ends when it says it will. One secret starts the app. A Diaberry with no account yet does not answer strangers.
