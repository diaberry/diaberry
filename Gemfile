source "https://rubygems.org"

# Bundle edge Rails instead: gem "rails", github: "rails/rails", branch: "main"
gem "rails", "~> 8.1.3", ">= 8.1.3.1"
# The modern asset pipeline for Rails [https://github.com/rails/propshaft]
gem "propshaft"
# Use sqlite3 as the database for Active Record
gem "sqlite3", ">= 2.1"
# Use the Puma web server [https://github.com/puma/puma]
gem "puma", ">= 5.0"
# Use JavaScript with ESM import maps [https://github.com/rails/importmap-rails]
gem "importmap-rails"
# Hotwire's SPA-like page accelerator [https://turbo.hotwired.dev]
gem "turbo-rails"
# Hotwire's modest JavaScript framework [https://stimulus.hotwired.dev]
gem "stimulus-rails"

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem "tzinfo-data", platforms: %i[ windows jruby ]

# Use the database-backed adapters for Rails.cache and Active Job
gem "solid_cache"
gem "solid_queue"

# Reduces boot times through caching; required in config/boot.rb
gem "bootsnap", require: false

# Add HTTP asset caching/compression and X-Sendfile acceleration to Puma [https://github.com/basecamp/thruster/]
gem "thruster", require: false

# Use Active Storage variants [https://guides.rubyonrails.org/active_storage_overview.html#transforming-images]
# 2.x for GHSA-jm85-wxjw-3vv5 and GHSA-v99p-m5vm-fqqc (code and command execution
# through operation names). 2.x no longer pulls in a backend, so the one this app
# uses, libvips, is named on the next line; it was already in the bundle.
# `require: false`: loading ruby-vips needs the libvips library on the machine, and
# a laptop or a CI job that has only run `bundle install` has none. Avatar and
# image_processing load it when a photo is actually resized (see Avatar.resizes?).
gem "image_processing", "~> 2.2"
gem "ruby-vips", "~> 2.3", require: false

# Passkeys are the only way into Diaberry — no passwords exist anywhere (SPEC §6.1)
gem "webauthn", "~> 3.4"

# Draws the "add Diaberry to your phone" QR as inline SVG, server-side. Pure
# Ruby, and the alternative was a CDN image service or a JS library — both of
# which the CSP and the no-external-requests rule forbid outright (SPEC §2, §6.2)
gem "rqrcode", "~> 3.1"

# Streams the export zip out of Ruby one deflated entry at a time, so five years
# of readings never sit in memory (SPEC §8.8 item 6, §11.3). A correct streaming
# zip is a file format we should not own; no runtime dependencies, MIT.
gem "zip_kit", "~> 6.3"

group :development, :test do
  # See https://guides.rubyonrails.org/debugging_rails_applications.html#debugging-with-the-debug-gem
  gem "debug", platforms: %i[ mri windows ], require: "debug/prelude"

  # Audits gems for known security defects (use config/bundler-audit.yml to ignore issues)
  gem "bundler-audit", require: false

  # Static analysis for security vulnerabilities [https://brakemanscanner.org/]
  gem "brakeman", require: false

  # Omakase Ruby styling [https://github.com/rails/rubocop-rails-omakase/]
  gem "rubocop-rails-omakase", require: false

  # Stub Nightscout in tests — the app never talks to a real instance in CI
  gem "webmock", require: false
end

group :development do
  # Use console on exceptions pages [https://github.com/rails/web-console]
  gem "web-console"
end

group :test do
  # Use system testing [https://guides.rubyonrails.org/testing.html#system-testing]
  gem "capybara"
  gem "selenium-webdriver"

  # Reads the export zip back in the tests, as the oracle for what zip_kit wrote.
  # Already in the bundle through selenium-webdriver; named here so a change
  # there cannot take it away.
  gem "rubyzip", require: false

  # A real CSV parser to judge the export's hand-written quoting; Ruby 3.4 no
  # longer ships one. The app itself does not use it (Export::Row).
  gem "csv", require: false
end
