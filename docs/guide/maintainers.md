# Maintainer's guide

[Back to the README](../../README.md)

## Development

```sh
bin/setup                       # or: bundle install && bin/rails db:prepare
bin/rails dev:seed_synthetic DAYS=120
bin/rails server
```

The synthetic seed writes real rows (readings, boluses, temp basals, tags), so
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

`bin/rails patterns:preview LENGTH=90` prints the whole tab as text (the card,
every pattern with its days, and the experiments) against whatever is in the
database. It is how the copy gets read over real numbers.

```sh
bin/rails test                  # unit and integration
bin/rails test:system           # real browser, real WebAuthn ceremonies
PERF=1 bin/rails test test/performance   # five years of data: render and export budgets
TOUR=write bin/rails test test/tour      # remake the first-run tour's saved screens
bin/rubocop && bin/brakeman
```

`PERF=1` also runs the **planted-effect suite**. It plants a change of a known
size in synthetic nights, fifty seeds at a time, and measures how often a
verdict finds it, and how often it claims one where nothing changed. It prints
the table and fails if the false-positive rate goes over a tenth, or if a
fifteen-point change stops being found at ninety days. A statistic nobody has
measured against a known answer is a statistic nobody should act on.

CI runs rubocop-rails-omakase, Brakeman, bundler-audit, importmap audit, the
test suite and the system tests; the render and export budgets run on every
push to `edge` and `main`. Dependabot opens a pull request when a dependency has a known security
advisory, not for every routine version bump. Let CI go green before you
deploy.

`SPEC.md` is the app's specification: schema, glucose math, security model,
per-screen behavior. Code comments cite it by section (`SPEC §4.1`).

The first-run tour plays on saved copies of the app's own screens
(`app/views/tour/screens/`, §8.13), made by a test over fixed example data and
never edited by hand. When you change a screen the tour shows (the Diary, a
single day, Patterns, Therapy, Appointments, Reports, Profile's sharing), the
suite fails with the one command that remakes them; run it, read what moved
and commit it with the change.

### Releasing

Three branches, two image tags, one rule: a branch only ever moves forward
to a commit from the branch above it, by fast-forward. Nothing is merged
with a merge commit and nothing is cherry-picked, so each branch is always
an ancestor of the one above and they cannot drift.

`dev` is for testing outside production: commit and break things freely, on
your laptop, against synthetic data. No CI runs on it and no image is built
from it; nothing outside your laptop sees it, and no real diary ever runs it.
Run `bin/rails test` before you move on, because the next lane is the first
place the whole suite runs.

`edge` is for testing in production, by testers. Every CI-green push
auto-builds the official image for amd64 and arm64 and pushes it to
`ghcr.io/diaberry/diaberry:edge`, so the `:edge` image mirrors the `edge`
branch. The maintainer's own install follows it, and so does anyone who has
chosen to become a tester (see
[Channels](operating.md#channels-stable-and-edge-for-testers) for what they
are told), so experiments hurt their author first and a few willing people
next, never everyone. It moves when `dev` is ready:

```sh
git checkout edge && git merge --ff-only dev && git push
```

If `edge` got a commit of its own meanwhile, rebase first
(`git checkout dev && git rebase edge`) and then merge as above.

`main` is the shipped truth, and `:stable` is what everyone gets by default.
Nothing is committed to it directly: the Promote workflow moves it forward to
the tested edge commit, whole, so a visitor reading main reads exactly the
code `:stable` users run. A feature that is not ready stays on `dev` or in an
unmerged PR to `edge`; that is the only holding-back mechanism.

**Stable does not take fixes one at a time.** A bug fix is made on `dev`,
proves itself on `edge`, and ships in the next release with everything else
that proved itself. The one thing released ahead of that rhythm is a security
fix, and it travels the same road, only sooner: there is no hotfix branch and
no cherry-pick onto `main`, because that would break the one rule above.
Since Promote ships the whole of edge HEAD, a security release carries
whatever else is on `edge` at that moment. So keep unfinished work on `dev`
and off `edge`, always, and a security fix is ready to go the day it is
written.

To ship:

1. Bump `VERSION` in the last commit you want shipped, and get it onto edge.
   The same commit writes the release notes: in `CHANGELOG.md`, turn
   `## Unreleased` into `## X.Y.Z - <date>` and put a fresh, empty
   `## Unreleased` above it. A test fails a bump that has no section, and
   Promote refuses one (see [Writing the notes](#writing-the-notes)).
2. Let CI go green; `:edge` publishes itself, and an edge-channel install
   picks it up overnight.
3. When it has proven itself, run the **Promote** workflow (Actions →
   Promote → Run workflow, or `gh workflow run promote.yml`). It refuses
   unless `:edge` was built from edge HEAD, tags `v<VERSION>`, fast-forwards
   main, and retags the very digest that ran on edge as `:<VERSION>` and
   `:stable` (a retag, never a rebuild, so stable is byte for byte what
   was tested). It then publishes the GitHub Release for the tag, marked
   Latest, with that version's section of `CHANGELOG.md` as its notes and a
   link to every change since the previous tag. Once images
   are sealed it also refuses an `:edge` that does not verify, and reads both
   new tags back afterwards; the order for switching that on, and the key you
   make first, are under [Sealing releases](#sealing-releases) — **read it
   before the first Promote that follows this change**.

One GitHub quirk to know: the image build is triggered *by CI finishing*,
and GitHub reads the rules for that kind of trigger from the default
branch, `main`, not from the branch that was pushed. So a change to
which branches build the image only takes effect after the next Promote
lands it on main. Until then the build silently does not fire, and
Promote refuses because `:edge` is stale. The one-time way through is to
make `edge` the default branch, rerun CI, promote, and set main back.

`:stable` is a promise, not a default: it means **safe to apply
unattended**. Migrations run on boot and must stay forward-only, idempotent
and free of manual steps; a release that needs a human is not a release
this project can ship. `:<version>` tags are immutable; `:edge` and
`:stable` move.

Two bits of one-time setup remain, for the day main gets a real ruleset.
First, protect main with a ruleset. Second,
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

#### Choosing the number

Every update is applied unattended on every number, so the number never says
"you have something to do". It says how much changed:

- **First number**: Diaberry became something noticeably different. A new way
  for data to come in, a new way to take it out, a screen people used and
  will not find. Rare; each one is a story the notes can tell in a sentence.
- **Middle number**: something new to use, or something that behaves
  differently. Most releases are this.
- **Last number**: fixes, security updates, and releases whose changes nobody
  would see (a test, the docs). Say so in one line: "No change to the app."

Numbers are never reused or rewound, and a version that was never tagged is
never talked about as if it shipped (3.0.4 was a typo for 3.0.2). Skipping
ahead is allowed (3.0.3 went to 3.5.0), but do not skip to make a release
sound bigger than it was.

#### Writing the notes

`CHANGELOG.md` is the one place release notes live, and the GitHub Release for
a version is its section, word for word. GitHub's own generated notes list
merged pull requests; work here lands as commits, so they came out empty.

- **Write for the person who runs it**, not for the person who built it: what
  they will see, what they can now do, what changed under them. Not commit
  subjects. "Tour: a smaller, finer arrow" is not a note; "A guided tour after
  setup" is.
- **Say it the way you would to a friend.** Short sentences, one idea each,
  "you" and "your". If a sentence needs the codebase to make sense (a table
  name, a class, "reconstruction", "watermark"), say what it means for the
  person instead. A product word the app itself shows (Sidecar, Therapy,
  Patterns) is fine. Read it aloud: if you would not say it, rewrite it.
- **Keep a line under `## Unreleased` in the same commit as any change a
  person would notice**, while you still remember why. Then a release is
  turning that heading into the version's, not an afternoon of reading `git log`.
- **Group under Added, Changed, Fixed, Security** (and Removed when something
  is taken away), in that order, leaving out any that are empty. Bold the
  lead of a big item. Say plainly when something needs a person's attention.
- **Security fixes always go under Security**, saying what the weakness was
  and that it is closed. Name an advisory when there is one.
- **Never put anything about a person or an instance in them.** The notes are
  public, and so is the page they make.

Like every workflow change, Promote's use of the changelog takes effect only
once a Promote has landed it on `main`, and a dispatch from `main` runs main's
copy. The first release after this was introduced therefore still gets GitHub's
generated page; replace its text afterwards:

```sh
script/release-notes X.Y.Z | gh release edit vX.Y.Z --notes-file -
```

The same line fills in the page of any older version.

### Sealing releases

Every image CI builds is signed with a key only you hold, and every install
checks that signature before it runs anything new (SPEC §13.5). The key is made
by you, once, and never lives in the repository except its public half. Until
you have done the steps below, **the Docker workflow fails on purpose, in its
first step, with a message that says what is missing**: nothing unsigned gets
published as `:edge` by accident.

What it is, in one breath: [cosign](https://docs.sigstore.dev/) signs the
image's digest with your key; the signature is stored next to the image in
ghcr.io; hosts and Promote check it with the public key. It is *key-based and
leaves no public record*: no keyless (OIDC) signing and no Sigstore
transparency log, because both would write this repository's identity into a
log that is public for ever. No workflow has an `id-token` permission, and a
test fails if one gets it.

#### What you do, once (about ten minutes)

Do this on your own machine, in an empty folder, with Docker running.

1. **Make the key pair.** It asks for a password twice; choose a long one and
   keep it in your password manager. This uses the same checker image the hosts
   use, so nothing needs installing (`brew install cosign` and running
   `cosign generate-key-pair` is the same thing):

   ```sh
   mkdir sealing-keys && cd sealing-keys
   docker run --rm -it --user "$(id -u):$(id -g)" -v "$PWD:/keys" -w /keys \
     ghcr.io/sigstore/cosign/cosign:v3.1.6@sha256:7d08ec40d6f6fd9ced81a498c367ee6d4dd90d73218f58a791f78661bdbef769 \
     generate-key-pair
   ```

   You now have `cosign.key` (the **private** key, encrypted with your
   password: never commit it, never paste it anywhere but step 2) and
   `cosign.pub` (the public key, which is meant to be public). The pair is
   P-256, the only kind `generate-key-pair` makes.

2. **Give GitHub the private half.** Both are repository secrets, set from
   inside a clone of the repository:

   ```sh
   gh secret set COSIGN_PRIVATE_KEY < cosign.key
   gh secret set COSIGN_PASSWORD
   ```

   The second command asks for the password, so it never touches your shell
   history. These are the only two secrets signing uses.

3. **Commit the public half, at the path the scripts expect:**

   ```sh
   cp cosign.pub /path/to/diaberry/script/cosign.pub
   ```

   Commit it on `dev` like any other change and take it to `edge` the usual
   way. It ships inside the image, which is how an install later picks up a new
   key (below).

4. **Put the private key and the password somewhere that is not this
   machine** (the password manager holds both), then delete the folder:
   `rm -r sealing-keys`. GitHub keeps the working copy; you keep the one that
   survives a lost laptop. If both are lost, see *Lost or leaked key* below.

That is all. The next push to `edge` that turns CI green builds the image, signs
it, reads the signature back with `script/cosign.pub`, and only then moves
`:edge`. A key that does not match its public half fails there, in the Docker
workflow, in plain words, and `:edge` stays where it was.

#### The first two releases (read this before the first Promote)

The Docker workflow runs from `main`, not from the branch you pushed (see the
quirk under *Releasing*), and so does Promote when it is run from `main`. So
the signing steps only start working once a Promote has put them on `main`.
That gives a fixed order, and it is why signing cannot be switched on in one
step without risking every install:

1. **Release one (say 3.6.0) is the last unsigned release.** Do the four steps
   above, bump `VERSION`, take it through `edge` as usual (CI builds `:edge`
   with the *old* workflow: it is unsigned), and run **Promote from `main`,
   the default** (do *not* pick `edge` in the branch box: that would use the
   new Promote, which correctly refuses an unsigned `:edge`). This puts the new
   workflows, the new host scripts and the key on `main`. Hosts update to it as
   usual. Its scripts check the signature and *only report what they find* (the
   line `SEAL_REQUIRED_DEFAULT=0` at the top of the seal section in
   `script/update` and `script/install`), so no install refuses an image that was
   never signed.
2. **Prove it once, before refusing anything.** Push any small commit to `edge`.
   The new Docker workflow now runs: watch it go green, then on your own
   (edge-channel) machine run `diaberry-update` and then
   `diaberry-update --seal`. It must say *Sealed: the Diaberry running here
   carries the project's signature.* If you want to see a refusal, put
   `DIABERRY_REQUIRE_SEAL=1` in `/etc/diaberry/install.conf` (a Mac:
   `~/.config/diaberry/install.conf`) and update again; take the line out when
   you are done.
3. **Release two is the first sealed release, and the one that turns refusal
   on.** In the same commit as its `VERSION` bump, change `SEAL_REQUIRED_DEFAULT=0`
   to `1` in **both** `script/update` and `script/install` (a test checks they
   agree), and take the "From the first sealed release on" and "Until then the check
   only reports" clauses out of the README's *Security, in short* and out of the
   *Sealed releases* paragraph of `docs/guide/security.md`, and the "for now this
   is only a note" bullet out of `docs/guide/operating.md` (*Sealed releases*). Take it through
   `edge`, and run Promote from `main`: it now verifies `:edge` first and refuses
   to promote anything that is not sealed. Installs that updated to release one
   check release two with the checking updater, pass it, and from then on refuse
   anything unsigned.

The shortcut, if you would rather do one release: make `edge` the default
branch for the length of one Promote (the same one-time trick as under
*Releasing*), so the new workflows apply at once, and ship with the flag already
at `1`. It is shorter and it skips step 2's proof that signing works end to
end, which is why it is not the recommended order.

#### What to expect from then on

Nothing changes in your routine: push to `edge`, let CI go green, Promote. If a
secret is missing or the key does not match, the Docker workflow's first step or
its read-back step says so and `:edge` does not move. If Promote refuses, it
says whether the digest is unsigned or the tag it just made does not read back
as the same image.

**Rotating the key.** Installs trust the public key they hold, and only take a
new one from an image the *old* key had already signed (the updater replaces
`cosign.pub` after, and only after, a check that passed). So a rotation is a
*transition release signed with both keys*: make the new pair, commit the new
`script/cosign.pub`, add a second `cosign sign` step with the old private key
to the Docker workflow for one release (cosign puts both signatures on the same
digest, and a host passes if either matches its key), ship it, wait until
installs have taken it, then drop the old key. This is not automated, because
it should happen about never.

**Lost or leaked key.** If you lose the private key, nothing already installed
breaks: images stay valid, and the updater keeps checking with the public key
it holds, so the *next* signed release is the problem. Make a new pair and
commit its public half. Installs will refuse the new image, because it is not
signed with a key they hold; the fix for each is to replace `cosign.pub` beside
`install.conf` (`/etc/diaberry`, or `~/.config/diaberry` on a Mac) with the new
public key by hand, taken from the repository's `script/cosign.pub` and not from
the image, or to install again from scratch with the current installer, which
does the same. If the key was *leaked*, assume someone can sign as you: do the
same, tell users plainly, and delete the old secret from GitHub.

**If ghcr.io ever refuses the signature on push**, cosign 3 stores a newer
bundle format and a registry that does not accept it gives an error at the
sign step. The fallback cosign documents is `--new-bundle-format=false` on that
one `cosign sign` call, and on the `verify` calls too if the read-back then
fails. Nothing else changes. Whether any of that is needed has not been seen on
ghcr.io: no signed build has been made yet, and the first one is the test.

**What it does not do.** A signature says "the project's CI built and signed
this", not "this has no bugs", and the key sits in GitHub's secrets, so someone
who takes over the repository or the CI account can sign as the project. It
protects the path *between* your CI and a host: a replaced image in the
registry, a tampered mirror, a retagged `:stable`. P-256 is not
post-quantum; cosign does not offer ML-DSA keys yet, and when it does the key
is replaced the way *Rotating the key* describes.

### Design tokens

The seven files under `app/assets/stylesheets/tokens/` are the ones to edit. The page links
`tokens.css`, which is the seven concatenated:

```sh
bin/rails tokens:bundle
```

A test fails if the two drift apart. It is one file because seven
render-blocking requests for 10KB is six too many.

### The Apple home-screen icon

`diaberry.icon` is the Icon Composer source, and
`app/assets/images/apple-touch-icon.png` is Icon Composer's render of it at
512 square, which is what Safari links to.

On iOS 26 and macOS Tahoe, a home-screen web app gets the Liquid Glass
treatment only if an `apple-touch-icon` link is in the `<head>`; icons declared
in `manifest.json` alone keep the default style. So the link is Apple's route
in, and every other platform carries on using the manifest icons.

There is no import path for a `.icon` bundle: Xcode compiles those into a
native app, and the OS composites the layers at runtime. A web app can only
hand Apple a single ordinary image, so the icon here is Composer's flat render.
Basecamp's PWA does the same thing (one `apple-touch-icon` link, one 512 PNG
with the shading baked in), which is the closest thing to a reference
implementation that exists.

To change the icon: edit `diaberry.icon` in Icon Composer, export a PNG, and

```sh
sips -Z 512 your-export.png --out app/assets/images/apple-touch-icon.png
```
