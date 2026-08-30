require_relative "boot"

require "rails"
# Pick the frameworks you want:
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "active_storage/engine"
require "action_controller/railtie"
# require "action_mailer/railtie"
# require "action_mailbox/engine"
# require "action_text/engine"
require "action_view/railtie"
# require "action_cable/engine"
require "rails/test_unit/railtie"

# A middleware, so it is built before `lib/` is autoloadable.
require_relative "../lib/beacon/token_to_query"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Diaberry
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    # 66KB of CSS goes over the wire as 12KB. Thruster compresses in production
    # too, but this way it is the app's own behaviour and not the proxy's.
    config.middleware.use Rack::Deflater

    # A share token is a password that lives in the path, and Rails filters
    # query parameters rather than path segments. Inserted *before* the request
    # logger so nothing has written the token down by the time it runs
    # (SPEC §6.6).
    config.middleware.insert_before Rails::Rack::Logger, Beacon::TokenToQuery

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")
  end
end
