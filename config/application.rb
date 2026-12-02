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
require_relative "../lib/beacon/body_limit"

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

    # A photo goes down one URL, not two. Active Storage's default is a 302 to
    # a disk URL signed for five minutes, and the same response tells the
    # browser to keep that redirect for five minutes — two clocks started
    # together and run out together. A browser replaying the saved redirect a
    # moment late follows it to a signature that has already expired, Rails
    # answers 404, and the broken-image box sits in the header of an installed
    # app until someone reloads a page that never reloads. The proxy route
    # streams the bytes itself, from a URL with no expiry and a response the
    # browser may cache for good — which also means a resumed app that is a
    # second ahead of its network draws the photo from its own cache instead of
    # failing (SPEC §6.5).
    config.active_storage.resolve_model_to_route = :rails_storage_proxy

    # The doors refuse a body over two megabytes before anything reads it:
    # first in the stack, ahead of the middleware that would parse a form
    # body and the logger that would parse a JSON one (SPEC §5.10).
    config.middleware.insert_before 0, Beacon::BodyLimit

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
