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
(`app/views/tour/screens/`, §8.13), made by a test over a fixed example week and
never edited by hand. When you change a screen the tour shows (the Diary, a
single day, Patterns, Therapy, Appointments, Reports, Profile's sharing), the
suite fails with the one command that remakes them; run it, read what moved
and commit it with the change.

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
so the `:edge` image mirrors the `edge` branch, which is the channel the maintainer's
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
that is not ready stays on `dev` or in an unmerged PR to `edge`; that is
the only holding-back mechanism.

To ship:

1. Bump `VERSION` in the last commit you want shipped, and get it onto edge.
2. Let CI go green; `:edge` publishes itself, and an edge-channel install
   picks it up overnight.
3. When it has proven itself, run the **Promote** workflow (Actions →
   Promote → Run workflow, or `gh workflow run promote.yml`). It refuses
   unless `:edge` was built from edge HEAD, tags `v<VERSION>`, fast-forwards
   main, and retags the very digest that ran on edge as `:<VERSION>` and
   `:stable` (a retag, never a rebuild, so stable is byte for byte what
   was tested). It then publishes the GitHub Release for the tag, notes
   generated from the commits since the last one, marked Latest.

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
First, protect main. Note GitHub does not enforce rulesets on a free-plan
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
