# While the app is unclaimed, every boot prints the way in to the server log
# (SPEC §6.1) — `docker logs diaberry` is the first thing anyone tries. Only
# when actually serving: rake tasks and consoles boot the same initializers,
# and assets:precompile runs before a database exists at all. Never let this
# line be the reason a boot fails.
Rails.application.config.after_initialize do
  next unless Rails.env.production?
  next unless defined?(Rails::Server)

  begin
    SetupLink.announce(Rails.logger)
  rescue StandardError
    nil
  end
end
