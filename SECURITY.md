# Security policy

Diaberry stores a person's glucose readings and medical notes, so security reports are taken seriously.

## Reporting a vulnerability

**Please report it privately. Do not open a public issue, pull request or discussion for a security problem.**

Use GitHub's private vulnerability reporting: on the repository page open the **Security** tab and choose **Report a vulnerability**. That reaches the maintainer without making the report public.

If that option is not available to you, open an issue titled "Security contact request" that says only that you have a security report. Put no technical detail in it. The maintainer will reply with a private way to send it.

Please include what you found, how to reproduce it, which version or image tag you tested (`:stable`, `:edge` or a version number) and what you think the impact is.

**Never include real patient data** in a report, and please test only against your own instance, never someone else's.

## What to expect

Diaberry is maintained by one person. Reports are handled on a best-effort basis: you should get an acknowledgement, a fix or a clear answer, and credit if you want it. No response-time promise is made.

## Which versions are supported

Fixes go into the current release (`:stable`) and `:edge`. Older releases are not patched; updating is the fix. Installs made with the official installer update themselves daily unless you turned that off.

## What is in scope

The Diaberry application, its installer and helper scripts, and the Docker image built from this repository.

Out of scope: vulnerabilities in Nightscout, Trio, Loop, AndroidAPS, Tailscale or other software Diaberry talks to (report those to their own projects), and attacks that need physical access to an unlocked device or server.

## What Diaberry does and does not protect

The guide page [**"Security: what is actually true"**](docs/guide/security.md) describes exactly what is encrypted, what is not, and why. Please read it first: some limits are deliberate and documented, for example that glucose readings are not column-encrypted. A report that shows the documentation is wrong, or that a documented protection does not hold, is exactly what this policy is for.
