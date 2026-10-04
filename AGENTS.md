# Diaberry — instructions for agents working on this app

Diaberry is a self-hosted, single-account diabetes diary: Ruby on Rails 8 + SQLite. Since 2.0 it has two doors of its own (SPEC §5.10, §5.11): in Default mode the user's AID uploads straight to it over the Nightscout API and follower apps read from it the same way; in Sidecar mode it connects read-only to the user's own Nightscout instead, polling readings and treatments every five minutes with a six-hourly deep sweep behind it. Either way the data becomes a diary, pattern insights, and clinic-grade printable reports. One person, one server, and nothing leaves it unless the user hands someone a link.

## The two documents

- **`SPEC.md` is the specification** — architecture, schema, glucose math, the Nightscout protocol, the security model, and per-screen behavior. Read the relevant section before changing anything substantive. Code comments cite it as `SPEC §x.y`; its section numbers are stable — never renumber them, and update the document when the code and it drift.
- **`lib/reference/NIGHTSCOUT-DATA.md` is field-level evidence** — what a real Nightscout actually returns, probed against a live instance: collection shapes, cadence, retention, and which query filters silently do nothing. Read it before touching `Nightscout::*` or adding a collection. It records observations; SPEC records intent, and they disagree in places on purpose.
- **`lib/reference/BEACON-DATA.md` is the same kind of evidence for Diaberry's own two doors** — what Trio, Loop and AndroidAPS actually send, and what follower apps do with what Diaberry answers. Read it before touching `Beacon::*`. Every statement in it names its evidence: a recorded request, or the client's own source file.
- **`README.md` is the operator's manual** — install, backups, recovery, updating, and the honest security posture. Keep it truthful when behavior changes.

## Working rules

- **Omakase Rails only.** Hotwire, importmap, Propshaft, Solid Queue/Cache, Minitest. The Gemfile beyond Rails defaults is deliberately tiny (SPEC §2); no new gems without a strong reason stated in the commit message. No monkey-patches, no private-API use — `bin/rails app:update` must stay trivial.
- **No external network dependencies in the shipped app.** Fonts are vendored in `app/assets/fonts/`, no CDNs, strict CSP (SPEC §6). The only outbound requests are to the user's Nightscout.
- **Glucose is stored canonically in mg/dL**; all display conversion goes through `Glucose::Units` (SPEC §4.1). Never format a glucose value inline.
- **IOB and COB are the loop's own numbers**, synced from Nightscout's `devicestatus` into `on_board_samples` (SPEC §5.8, §3.6b); never compute them locally. A day with no samples draws no on-board lane — there is no fallback formula, and reintroducing one would be a regression, not a feature.
- **Experiments read `day_stats.hourly` and nothing else** (SPEC §11 rule 2b). A 90-day run compares 180 days, twice what any screen may read, and the day vector answers time in range over the watched hours exactly.
- **Every Patterns string lives under `patterns.*` in `en.yml`; a test reads them for the forbidden words** (SPEC §9). A sentence built in Ruby is a sentence the copy laws cannot see. A string that interpolates a count has to agree with it — pluralise its own `%{noun}`, or give it i18n `one:`/`other:`.
- **A rule says the moment, the count and the lever, and its body counts what its title counts.** Levers go logged, then the loop's own numbers, then the denominator; when none fires, the body *is* the counterweight. Run `bin/rails patterns:preview` before believing a rule — hand-built fixtures put one low on each night, and real data does not.
- **Multi-day screens read the `day_stats` aggregate table, never raw readings** (SPEC §11). Raw readings are queried only for a single day or a ≤92-day percentile window. The app must stay fast with 5+ years of data.
- **Health data: every field is sensitive by default.** Encrypted columns are marked 🔒 in SPEC §3 (Active Record Encryption). Logs filter secrets and 🔒 params.
- **Develop against synthetic data**: `bin/rails dev:seed_synthetic DAYS=120`. Never require a live Nightscout to work on the app.
- **Domain logic lives in POROs** under `app/models/` namespaces (`Glucose::*`, `Charts::*`, `Nightscout::*`, `Insights::*`) — not in controllers, not in a `services/` drawer. Charts are server-rendered inline SVG; Stimulus controllers only read data attributes, never fetch.
- **Therapy is a hand-kept sheet; never sync it or pre-fill it from uploads.** `therapy_*` has no `synced_at`, no remote id and no column that could hold one (SPEC §8.11). Diaberry cannot read a phone's settings, and a page that pretended otherwise would be worse than one that admits it — not for Loop, not for AndroidAPS, not from a profile document that happens to carry basal rates.
- **Settings trees are data under `app/models/therapy/trees/`; add a row there, nowhere else.** The sheet, the editors, the seed, the first-run gate and the timeline all read the tree, so adding a setting to track is adding one line (SPEC §8.11.1). Row ids are keys in the database — renaming one orphans its value and its history.
- **Design tokens**: edit the seven files under `app/assets/stylesheets/tokens/`, then run `bin/rails tokens:bundle` to regenerate the `tokens.css` the page links — a test fails if the two drift.

## Testing & CI

- `bin/rails test` and `bin/rails test:system` must pass before any commit is considered done.
- **Three branches, one rule** (SPEC §13.4): `dev` is scratch with no CI, `edge` runs CI and becomes the `:edge` image, `main` is what Promote ships as `:stable`. Each only moves forward to a commit from the one below, by fast-forward — never a merge commit, never a cherry-pick. Work on `dev`; `git merge --ff-only dev` onto `edge` when the suite is green locally.
- `PERF=1 bin/rails test test/performance` runs the render/export budgets against a 5-year seed, the verdict job's budget, and the planted-effect suite (SPEC §12) — which prints the false-positive rate and fails if it goes over a tenth.
- **A rule must never scan the period to answer a question about an hour.** `Context` slices by day and binary-searches inside it (`readings_touching`, `low_episode_between`, `nearest_iob`); a `select` over `readings` inside a per-meal or per-episode loop is how two rules came to take thirty seconds each. A rule's `body` is lazy like its `evidence`: twenty-one run, three survive.
- **A perf budget only guards what its seed exercises.** The 5-year seed must keep logging meals and carrying on-board samples, or the rules with meal and loop levers return on their first line and the budget measures a page nobody sees.
- **The synthetic generator is pinned by checksum** (`test/models/synthetic_day_test.rb`): it draws from one RNG stream in a fixed order, so a draw added, removed or moved changes every reading after it. Change what a draw is *used for*, not how many there are — and if the digests must move, update them in the same commit and say what moved. Its cycles (six archetypes, five-day sites, eleven-day sensors) share no factors on purpose; a new one must not either, or a rule reads one cycle's effect as another's.
- CI runs rubocop-rails-omakase, brakeman, bundler-audit, importmap audit, and both test suites. Keep it green.
- Ruby is managed with mise (`.mise.toml`); if `bin/rails` picks up the system Ruby, prefix commands with `mise exec --`.
