# Diaberry — instructions for agents working on this app

Diaberry is a self-hosted, single-account diabetes diary: Ruby on Rails 8 + SQLite. It connects read-only to the user's own Nightscout instance, polls readings and treatments every five minutes with a six-hourly deep sweep behind it, and turns them into a diary, pattern insights, and clinic-grade printable reports. One person, one server, nothing leaves it.

## The two documents

- **`SPEC.md` is the specification** — architecture, schema, glucose math, the Nightscout protocol, the security model, and per-screen behavior. Read the relevant section before changing anything substantive. Code comments cite it as `SPEC §x.y`; its section numbers are stable — never renumber them, and update the document when the code and it drift.
- **`NIGHTSCOUT-DATA.md` is field-level evidence** — what a real Nightscout actually returns, probed against a live instance: collection shapes, cadence, retention, and which query filters silently do nothing. Read it before touching `Nightscout::*` or adding a collection. It records observations; SPEC records intent, and they disagree in places on purpose.
- **`BEACON-DATA.md` is the same kind of evidence for Diaberry's own two doors** — what Trio and Loop actually send to `/api/v1/*`, and what follower apps do with `/b/<token>/api/v1/*`. Read it before touching `Beacon::*`. It is a checklist until real phones have been pointed at it; nothing in it is measured until its box is ticked.
- **`README.md` is the operator's manual** — install, backups, recovery, updating, and the honest security posture. Keep it truthful when behavior changes.

## Working rules

- **Omakase Rails only.** Hotwire, importmap, Propshaft, Solid Queue/Cache, Minitest. The Gemfile beyond Rails defaults is deliberately tiny (SPEC §2); no new gems without a strong reason stated in the commit message. No monkey-patches, no private-API use — `bin/rails app:update` must stay trivial.
- **No external network dependencies in the shipped app.** Fonts are vendored in `app/assets/fonts/`, no CDNs, strict CSP (SPEC §6). The only outbound requests are to the user's Nightscout.
- **Glucose is stored canonically in mg/dL**; all display conversion goes through `Glucose::Units` (SPEC §4.1). Never format a glucose value inline.
- **IOB and COB are the loop's own numbers**, synced from Nightscout's `devicestatus` into `on_board_samples` (SPEC §5.8, §3.6b); never compute them locally. A day with no samples draws no on-board lane — there is no fallback formula, and reintroducing one would be a regression, not a feature.
- **Multi-day screens read the `day_stats` aggregate table, never raw readings** (SPEC §11). Raw readings are queried only for a single day or a ≤92-day percentile window. The app must stay fast with 5+ years of data.
- **Health data: every field is sensitive by default.** Encrypted columns are marked 🔒 in SPEC §3 (Active Record Encryption). Logs filter secrets and 🔒 params.
- **Develop against synthetic data**: `bin/rails dev:seed_synthetic DAYS=120`. Never require a live Nightscout to work on the app.
- **Domain logic lives in POROs** under `app/models/` namespaces (`Glucose::*`, `Charts::*`, `Nightscout::*`, `Insights::*`) — not in controllers, not in a `services/` drawer. Charts are server-rendered inline SVG; Stimulus controllers only read data attributes, never fetch.
- **Therapy is a hand-kept sheet; never sync it or pre-fill it from uploads.** `therapy_*` has no `synced_at`, no remote id and no column that could hold one (SPEC §8.11). Diaberry cannot read a phone's settings, and a page that pretended otherwise would be worse than one that admits it — not for Loop, not for AndroidAPS, not from a profile document that happens to carry basal rates.
- **Settings trees are data under `app/models/therapy/trees/`; add a row there, nowhere else.** The sheet, the editors, the seed, the first-run gate and the timeline all read the tree, so adding a setting to track is adding one line (SPEC §8.11.1). Row ids are keys in the database — renaming one orphans its value and its history.
- **Design tokens**: edit the seven files under `app/assets/stylesheets/tokens/`, then run `bin/rails tokens:bundle` to regenerate the `tokens.css` the page links — a test fails if the two drift.

## Testing & CI

- `bin/rails test` and `bin/rails test:system` must pass before any commit is considered done.
- `PERF=1 bin/rails test test/performance` runs the render/export budgets against a 5-year seed.
- CI runs rubocop-rails-omakase, brakeman, bundler-audit, importmap audit, and both test suites. Keep it green.
- Ruby is managed with mise (`.mise.toml`); if `bin/rails` picks up the system Ruby, prefix commands with `mise exec --`.
