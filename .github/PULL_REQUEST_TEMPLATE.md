<!-- Thank you. One logical change per pull request, opened against `edge`. CONTRIBUTING.md has the details. -->

## What changed, and why

## Before it is merged

- [ ] It is opened against `edge`, with no merge commit.
- [ ] Every commit is signed off (`git commit -s`): that is how you say you may send it in under the project's license (CONTRIBUTING.md, "Licensing of contributions").
- [ ] `bin/rails test`, `bin/rails test:system`, `bin/rubocop` and `bin/brakeman --no-pager` pass.
- [ ] `SPEC.md` is updated where behaviour changed (its section numbers are never renumbered).
- [ ] If a person running Diaberry would notice it, there is a line under `## Unreleased` in `CHANGELOG.md`.
- [ ] If it changes a screen the tour shows, the tour's saved screens are remade (`TOUR=write bin/rails test test/tour`).
- [ ] There is no real data in it: no readings, names, addresses or screenshots of a real diary.
- [ ] Any new gem or copied file has a license that fits inside the AGPL, named in the commit message, and a reason it is needed.
