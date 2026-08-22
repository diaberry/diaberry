# Diaberry — instructions for agents working on this app

Diaberry is a self-hosted, single-account diabetes diary: Ruby on Rails 8 + SQLite. It connects read-only to the user's own Nightscout instance, syncs readings and treatments on a slow schedule, and turns them into a diary, pattern insights, and clinic-grade printable reports. One person, one server, nothing leaves it.

## The two documents

- **`PLAN.md` is the specification** — architecture, schema, glucose math, the Nightscout protocol, the security model, and per-screen behavior. Read the relevant section before changing anything substantive. Code comments cite it as `PLAN §x.y`; its section numbers are stable — never renumber them, and update the document when the code and it drift.
- **`README.md` is the operator's manual** — install, backups, recovery, updating, and the honest security posture. Keep it truthful when behavior changes.

## Working rules

- **Omakase Rails only.** Hotwire, importmap, Propshaft, Solid Queue/Cache, Minitest. The Gemfile beyond Rails defaults is deliberately tiny (PLAN §2); no new gems without a strong reason stated in the commit message. No monkey-patches, no private-API use — `bin/rails app:update` must stay trivial.
- **No external network dependencies in the shipped app.** Fonts are vendored in `app/assets/fonts/`, no CDNs, strict CSP (PLAN §6). The only outbound requests are to the user's Nightscout.
- **Glucose is stored canonically in mg/dL**; all display conversion goes through `Glucose::Units` (PLAN §4.1). Never format a glucose value inline.
- **Multi-day screens read the `day_stats` aggregate table, never raw readings** (PLAN §11). Raw readings are queried only for a single day or a ≤92-day percentile window. The app must stay fast with 5+ years of data.
- **Health data: every field is sensitive by default.** Encrypted columns are marked 🔒 in PLAN §3 (Active Record Encryption). Logs filter secrets and 🔒 params.
- **Develop against synthetic data**: `bin/rails dev:seed_synthetic DAYS=120`. Never require a live Nightscout to work on the app.
- **Domain logic lives in POROs** under `app/models/` namespaces (`Glucose::*`, `Charts::*`, `Nightscout::*`, `Insights::*`) — not in controllers, not in a `services/` drawer. Charts are server-rendered inline SVG; Stimulus controllers only read data attributes, never fetch.
- **Design tokens**: edit the seven files under `app/assets/stylesheets/tokens/`, then run `bin/rails tokens:bundle` to regenerate the `tokens.css` the page links — a test fails if the two drift.

## Testing & CI

- `bin/rails test` and `bin/rails test:system` must pass before any commit is considered done.
- `PERF=1 bin/rails test test/performance` runs the render/export budgets against a 5-year seed.
- CI runs rubocop-rails-omakase, brakeman, bundler-audit, importmap audit, and both test suites. Keep it green.
- Ruby is managed with mise (`.mise.toml`); if `bin/rails` picks up the system Ruby, prefix commands with `mise exec --`.
