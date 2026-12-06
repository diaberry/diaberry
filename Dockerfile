# syntax=docker/dockerfile:1
# check=error=true

# This Dockerfile is designed for production, not development. The install
# script runs the published image; building and running by hand is:
# docker build -t diaberry .
# docker run -d -p 80:80 -e SECRET_KEY_BASE=<output of `openssl rand -hex 64`> --name diaberry diaberry

# For a containerized dev environment, see Dev Containers: https://guides.rubyonrails.org/getting_started_with_devcontainer.html

# Make sure RUBY_VERSION matches the Ruby version in .ruby-version
ARG RUBY_VERSION=3.4.13
FROM docker.io/library/ruby:$RUBY_VERSION-slim AS base

# Rails app lives here
WORKDIR /rails

# Install base packages. age is not among them: Debian's own is too old for
# bin/backup, and comes from the `age` stage below (SPEC §13.3).
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y curl libjemalloc2 libvips sqlite3 && \
    ln -s /usr/lib/$(uname -m)-linux-gnu/libjemalloc.so.2 /usr/local/lib/libjemalloc.so && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

# Set production environment variables and enable jemalloc for reduced memory usage and latency.
ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development" \
    LD_PRELOAD="/usr/local/lib/libjemalloc.so"

# Thruster fronts Puma, and by default gives a client 30 seconds to send a request
# and 30 to be answered. A backup is read whole inside one request (SPEC §8.12.5),
# and a 70 MB one sent at 12 Mbit/s was cut off at exactly 30 seconds with a 502.
# Ten minutes covers a slow line. Nothing else holds a connection that long: this
# instance has one person, and the wizard's gate and the passkey stand in front of
# every other way to send it a body.
ENV HTTP_READ_TIMEOUT="600" \
    HTTP_WRITE_TIMEOUT="600"

# Thruster's own access log writes the address of every request as it arrives:
# the share token in `/b/<token>/...`, the upload password in a v2 handshake path,
# and `?token=` / `?secret=` on the query. Rails scrubs all of those before it
# logs (SPEC §6.6), but Thruster sits in front of Rails and has no filter, so the
# only safe setting is off. Rails still logs every request, filtered.
ENV LOG_REQUESTS="0"

# age, which bin/backup encrypts with and which locks a downloaded backup with a
# password (SPEC §8.12.7): without it the script cannot encrypt, and
# an unencrypted archive of health data is not a backup anyone should be offered
# (SPEC §6.3, §13.3). It is the project's own release binary at an exact version,
# checked against a SHA-256 written here before anything is unpacked, and not
# Debian's package: Debian 13 ships age 1.2.1, which can only make classical
# X25519 keys, and a future quantum computer breaks those. Backups get copied off
# the machine and have to stay private for decades, so new keys are the hybrid
# post-quantum kind (`age-keygen -pq`, age 1.3 and later; SPEC §13.3).
#
# This stage is the one place the build downloads anything but gems and packages,
# and it is a build-time download only: the shipped app still makes no outbound
# requests, and only the binaries and the licence reach the final image.
#
# To move to another age: change AGE_VERSION and replace both checksums with the
# release's own (the digest GitHub shows beside each linux-amd64 and linux-arm64
# asset, or sha256sum of the file you downloaded). `AGE_PINS=1 bin/rails test
# test/models/dockerfile_age_test.rb` downloads both and compares. CI reads the
# amd64 pair from these lines, so keep them as they are, one per line.
FROM base AS age
ARG AGE_VERSION=1.4.0
ARG AGE_SHA256_AMD64=63d2f666efd5456eff86c956449ecb322f2b6eb6c5a5af4714ebb318650867cd
ARG AGE_SHA256_ARM64=2d6f8a8c3eb30f365103993601a71fce71e57eeccf6a4c43c42192f899eab436
RUN set -eu; \
    arch="$(dpkg --print-architecture)"; \
    case "$arch" in \
      amd64) sha256="$AGE_SHA256_AMD64" ;; \
      arm64) sha256="$AGE_SHA256_ARM64" ;; \
      *) echo "No age build is pinned for $arch" >&2; exit 1 ;; \
    esac; \
    curl -fsSL --retry 3 -o /tmp/age.tar.gz "https://github.com/FiloSottile/age/releases/download/v${AGE_VERSION}/age-v${AGE_VERSION}-linux-${arch}.tar.gz"; \
    echo "${sha256}  /tmp/age.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/age.tar.gz --no-same-owner -C /usr/local/bin --strip-components=1 age/age age/age-keygen age/age-plugin-batchpass; \
    mkdir -p /usr/share/doc/age; \
    tar -xzf /tmp/age.tar.gz --no-same-owner -C /usr/share/doc/age --strip-components=1 age/LICENSE; \
    rm /tmp/age.tar.gz; \
    test "$(age --version)" = "v${AGE_VERSION}"; \
    age-keygen -pq > /dev/null 2>&1; \
    printf 'build-proof' > /tmp/passphrase; \
    echo ok | AGE_PASSPHRASE_WORK_FACTOR=10 AGE_PASSPHRASE_FD=3 age -e -j batchpass 3< /tmp/passphrase \
      | AGE_PASSPHRASE_FD=3 age -d -j batchpass 3< /tmp/passphrase | grep -qx ok; \
    rm /tmp/passphrase

# Throw-away build stage to reduce size of final image
FROM base AS build

# Install packages needed to build gems. libssl-dev is required by the openssl
# gem, which arrives through webauthn -> cose -> openssl-signature_algorithm:
# without the headers its native extension cannot configure and the whole
# bundle install fails (SPEC §6.1 — passkeys are the only way in, so this is
# not an optional dependency).
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y build-essential git libvips libyaml-dev libssl-dev pkg-config && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

# Install application gems
COPY vendor/* ./vendor/
COPY Gemfile Gemfile.lock ./

RUN bundle install && \
    rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git && \
    # -j 1 disable parallel compilation to avoid a QEMU bug: https://github.com/rails/bootsnap/issues/495
    bundle exec bootsnap precompile -j 1 --gemfile

# Copy application code
COPY . .

# Precompile bootsnap code for faster boot times.
# -j 1 disable parallel compilation to avoid a QEMU bug: https://github.com/rails/bootsnap/issues/495
RUN bundle exec bootsnap precompile -j 1 app/ lib/

# Precompiling assets for production without requiring secret RAILS_MASTER_KEY
RUN SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile




# Final stage for app image
FROM base

# age, age-keygen and age-plugin-batchpass, and the licence that asks to travel
# with them. The plugin is how a locked backup is made and opened without a
# terminal (SPEC §8.12.7): age's own way to read a passphrase from a pipe.
COPY --from=age /usr/local/bin/age /usr/local/bin/age-keygen /usr/local/bin/age-plugin-batchpass /usr/local/bin/
COPY --from=age /usr/share/doc/age /usr/share/doc/age

# Run and own only the runtime files as a non-root user for security
RUN groupadd --system --gid 1000 rails && \
    useradd rails --uid 1000 --gid 1000 --create-home --shell /bin/bash
USER 1000:1000

# Copy built artifacts: gems, application
COPY --chown=rails:rails --from=build "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY --chown=rails:rails --from=build /rails /rails

# Backup and restore hooks, executed inside the container by the host
# (ONCE does this by contract; SPEC §13.3): pre-backup writes consistent
# SQLite snapshots into the volume, post-restore runs db:prepare.
COPY --chmod=0755 docker/hooks /hooks

# Entrypoint prepares the database.
ENTRYPOINT ["/rails/bin/docker-entrypoint"]

# The image reports its own health: plain `docker run` gets a healthy/
# unhealthy state with no orchestrator involved, and hosts that watch
# container health (ONCE among them) get it for free.
HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
  CMD curl -fsS http://localhost/up || exit 1

# Start server via Thruster by default, this can be overwritten at runtime
EXPOSE 80
CMD ["./bin/thrust", "./bin/rails", "server"]
