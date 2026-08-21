# Diaberry — instructions for the building agent

You are building Diaberry, a self-hosted, single-account diabetes diary in Ruby on Rails + SQLite.

## Start here

1. **Read `PLAN.md` in full before writing any code.** It is the complete build specification: stack decisions, schema, glucose math, Nightscout integration, security model, per-screen specs, and the milestone order (M0–M11) with acceptance criteria.
2. The HTML prototype in `prototype/` (`onboarding.html`, `dashboard.html`, tokens under `prototype/_ds/.../tokens/`) is the **source of truth for visuals, copy, and interaction feel**. When PLAN.md and the prototype disagree on look or wording, the prototype wins. On behavior or data, PLAN.md wins.
3. To view the prototype: serve it over HTTP (e.g. `ruby -run -e httpd prototype/ -p 8000`) — `file://` does not work.

## Where the app lives

Build the Rails app **in this repository's root** (`rails new` output at the top level). Keep `prototype/`, `PLAN.md`, and this file in place — they are reference material, not app code. The `*.dc.html` files, `build-prototype.mjs`, `support.js`, and `vendor/` at the root are prototype tooling; leave them untouched and exclude them from the app's asset pipeline.

## Working rules

- Follow the milestone order in PLAN.md §14. Finish each milestone — tests green, feature demoable — before starting the next. Commit at least once per milestone with a message naming it (e.g. `M2: Nightscout client + sync`).
- Omakase Rails only: Hotwire, importmap, Propshaft, Solid Queue/Cache, Minitest. No extra gems beyond the short list in PLAN.md §2 without a strong reason stated in the commit message.
- No external network dependencies in the shipped app: fonts vendored, no CDNs, strict CSP (PLAN.md §6).
- Glucose is stored canonically in **mg/dL**; all display conversion goes through `Glucose::Units` (PLAN.md §4.1). Never format a glucose value inline.
- Multi-day screens read the `day_stats` aggregate table, never raw readings (PLAN.md §11). Raw readings are queried only for a single day or a ≤92-day percentile window.
- Develop against synthetic data: `bin/rails dev:seed_synthetic DAYS=120` (built in M1, PLAN.md §10.5). Never require a live Nightscout to work on the app.
- Health data app: treat every field as sensitive by default. Encrypted columns are marked 🔒 in PLAN.md §3 — implement Active Record Encryption from M1, not as an afterthought.

## Testing & CI

- `bin/rails test` and `bin/rails test:system` must pass at every milestone boundary.
- CI runs rubocop-rails-omakase, brakeman, bundler-audit, and the test suites (set up in M0). Keep it green.
