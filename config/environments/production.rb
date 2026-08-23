require "active_support/core_ext/integer/time"

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot for better performance and memory savings (ignored by Rake tasks).
  config.eager_load = true

  # Full error reports are disabled.
  config.consider_all_requests_local = false

  # Turn on fragment caching in view templates.
  config.action_controller.perform_caching = true

  # Cache assets for far-future expiry since they are all digest stamped.
  config.public_file_server.headers = { "cache-control" => "public, max-age=#{1.year.to_i}" }

  # Enable serving of images, stylesheets, and JavaScripts from an asset server.
  # config.asset_host = "http://assets.example.com"

  # Store uploaded files on the local file system (see config/storage.yml for options).
  config.active_storage.service = :local

  # TLS is terminated in front of the app (Thruster with TLS_DOMAIN,
  # tailscale serve, or a reverse proxy), so Rails is told requests arrived over
  # HTTPS and insists they do — health data never travels in the clear, and
  # HSTS comes with force_ssl (SPEC §6.2). The one exception is an APP_ORIGIN
  # that is explicitly plain http: the installer's just-this-machine mode.
  # Passkeys still work there because browsers treat localhost as a secure
  # context — and they are also why nothing beyond localhost should ever be
  # plain http. With SSL assumed unconditionally, that mode generated
  # https:// redirects onto a port serving plain http, which no browser can
  # follow.
  plain_http = ENV["APP_ORIGIN"].to_s.start_with?("http://")
  config.assume_ssl = !plain_http
  config.force_ssl = !plain_http

  # Skip http-to-https redirect for the default health check endpoint.
  # config.ssl_options = { redirect: { exclude: ->(request) { request.path == "/up" } } }

  # Log to STDOUT with the current request id as a default log tag.
  config.log_tags = [ :request_id ]
  config.logger   = ActiveSupport::TaggedLogging.logger(STDOUT)

  # Change to "debug" to log everything (including potentially personally-identifiable information!).
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")

  # Prevent health checks from clogging up the logs.
  config.silence_healthcheck_path = "/up"

  # Don't log any deprecations.
  config.active_support.report_deprecations = false

  # Replace the default in-process memory cache store with a durable alternative.
  config.cache_store = :solid_cache_store

  # Replace the default in-process and non-durable queuing backend for Active Job.
  config.active_job.queue_adapter = :solid_queue
  config.solid_queue.connects_to = { database: { writing: :queue } }

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false

  # Only use :id for inspections in production.
  config.active_record.attributes_for_inspect = [ :id ]

  # DNS-rebinding protection, for free: the one legitimate host is already in
  # APP_ORIGIN (it has to be — WebAuthn binds the passkeys to it).
  if ENV["APP_ORIGIN"].present?
    config.hosts = [ URI.parse(ENV["APP_ORIGIN"]).host ].compact
    # The image's own HEALTHCHECK hits /up from inside, without the domain.
    config.host_authorization = { exclude: ->(request) { request.path == "/up" } }
  end
end
