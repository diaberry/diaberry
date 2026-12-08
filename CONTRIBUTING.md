# Contributing to Diaberry

Diaberry holds a person's glucose data and medical notes, so changes are reviewed with care. Small, focused pull requests are the easiest to review and the most likely to be merged.

For anything larger than a small fix, please **open an issue first** and say what you want to change and why. It saves you from building something that does not fit.

Security problems do **not** go in issues or pull requests: see [SECURITY.md](SECURITY.md).

Everyone taking part is expected to follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## Reporting a problem

Found a bug? In the app, **Profile → About → Report a problem** opens the bug form with the version already filled in; on GitHub, choose *New issue* and then *Report a problem*. The form is for bugs. There are two more: *Suggest a change* for something missing, and *Trio, Loop or AAPS feedback* for where Diaberry and a loop app do not agree. How-to questions are what the [handbook](https://diaberry.org/handbook) is for, and nobody is on call: Diaberry is maintained by one person, and issues are read on a best-effort basis. [SUPPORT.md](SUPPORT.md) says where each kind of question belongs.

Issues are public. Never paste readings, screenshots of your data, or your server's address into one. A security problem stays private; see [SECURITY.md](SECURITY.md).

## Setting up

You need Ruby 3.4 (see `.ruby-version`; mise or rbenv both work), SQLite, and, for the browser tests, Google Chrome. libvips is needed for the profile photo features; without it a few tests skip. The backup tests that run the real scripts need age 1.3 or newer (`brew install age`; the image ships the version pinned in the `Dockerfile`) and skip, saying so, without it.

```sh
bin/setup                                  # installs gems, prepares the database, starts the server
bin/rails dev:seed_synthetic DAYS=120      # fills the app with synthetic days
bin/rails server
```

You never need a real Nightscout, a phone or real data to work on the app. Develop against the synthetic data above.

## Running the checks

Everything below must pass before a pull request is merged. CI runs all of it on every pull request except the performance check, which runs on pushes to `edge` and `main`.

```sh
bin/rails test                             # unit and integration tests
bin/rails test:system                      # a real browser, real WebAuthn ceremonies
bin/rubocop                                # style (rubocop-rails-omakase)
bin/brakeman --no-pager                    # security scan
PERF=1 bin/rails test test/performance     # only needed when you touch multi-day screens or their queries
```

## The rules that matter most

The full list is in [AGENTS.md](AGENTS.md), which is written for AI coding agents and reads just as well for people, and [SPEC.md](SPEC.md) is the specification (architecture, schema, glucose math, security model, per-screen behaviour). Code comments cite it by section ("SPEC §4.1"). When your change alters behaviour, update SPEC in the same pull request, and never renumber its sections. The short version:

- **Plain Rails.** Hotwire, importmap, Propshaft, Solid Queue and Cache, Minitest. No new gems without a strong reason written in the commit message. No monkey-patches, no private APIs.
- **No external network requests in the shipped app.** Fonts and JavaScript are vendored; there are no CDNs. The only outbound requests are to the user's own Nightscout.
- **Glucose is stored in mg/dL**, and every display conversion goes through `Glucose::Units`. Never format a glucose value inline.
- **IOB and COB are the loop's own numbers**, read from Nightscout's `devicestatus`; never compute them locally.
- **Multi-day screens read the `day_stats` table, never raw readings.** The app has to stay fast with five years of data.
- **Domain logic lives in plain Ruby objects** under `app/models/` namespaces, not in controllers. Charts are server-rendered SVG.
- **Every field is sensitive health data.** Encrypted columns are marked in SPEC §3. Never put real personal data in tests, fixtures, comments or commit messages; use invented names.
- **Design tokens:** edit the files under `app/assets/stylesheets/tokens/`, then run `bin/rails tokens:bundle`. A test fails if the two drift.

If you work with an AI coding agent, point it at [AGENTS.md](AGENTS.md) before it touches anything: that file is where the project's working rules live in the form agents read.

## Who decides

Diaberry is kept by one person, [@miamolvik](https://github.com/miamolvik), who decides what is merged and what is released. A change that breaks the rules in [AGENTS.md](AGENTS.md) or [SPEC.md](SPEC.md) is not merged, however useful it is. Only the maintainer approves a release.

You can take on more over time. Someone who sends careful, useful changes for several months may be invited to help sort issues, and later to review and merge pull requests. What counts is the quality and thoughtfulness of what you send, not how much you send or how often you comment. It makes no difference whether you wrote a change by hand or with an AI coding agent: either way it is yours, and you answer for it. Approving releases is not part of this: that stays with the maintainer.

Diaberry is free software under the AGPL, so you can always fork it and carry on your own way.

## Branches and pull requests

Three branches, one rule: a branch only moves forward to a commit from the branch above it, by fast-forward.

- `dev` is for testing outside production: the maintainer's scratch branch, run on a laptop with synthetic data. No CI, no image, and nobody's real diary ever runs it.
- `edge` is for testing in production, by testers. It runs CI and is built into the `:edge` image, which testers' real installs follow. Want to be one? See [Channels](docs/guide/operating.md#channels-stable-and-edge-for-testers).
- `main` is `:stable`, what everyone gets by default. The maintainer promotes it from `edge` and nothing is committed to it directly. Bug fixes do not go straight into it: they travel `dev` → `edge` and ship in the next release. Only a security fix is released ahead of that rhythm.

**Open your pull request against `edge`.** Keep it to one logical change, with a message that says what changed and why. Do not add a merge commit; rebase onto `edge` if it has moved.

If your change is something a person running Diaberry would notice, add a line for it under `## Unreleased` in [CHANGELOG.md](CHANGELOG.md), in plain words about what they will see. The maintainer will tidy the wording when the version is cut.

## Licensing of contributions

Diaberry is free software under the [GNU Affero General Public License, version 3 or any later version](LICENSE). By submitting a contribution you agree that it is licensed under the same terms. You keep the copyright in it, and nothing more is asked of you: there is no contributor license agreement and no copyright assignment.

**Sign off your commits.** In place of an agreement, the project uses the [Developer Certificate of Origin](https://developercertificate.org/): a short statement that you wrote the change, or have the right to send it in under the project's license. You make it by signing off each commit. `git commit -s` adds a line, `Signed-off-by: Your Name <you@example.com>`, with the name and email you commit under; it does not have to be your legal name. If you forgot, `git rebase --signoff edge` adds it to every commit on your branch. A pull request with unsigned commits is asked to add the sign-off before it is merged.
