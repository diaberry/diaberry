ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require "webmock/minitest"

# Diaberry never talks to the outside world in tests. Nightscout is stubbed
# per test; anything unstubbed is a bug worth failing on.
WebMock.disable_net_connect!(allow_localhost: true)

module ActiveSupport
  class TestCase
    parallelize(workers: :number_of_processors)

    fixtures :all

    # The one account, built the way onboarding builds it.
    def create_user(**overrides)
      User.create!({
        name: "Mia Molvik",
        date_of_birth: Date.new(2001, 3, 14),
        diabetes_type: "t1",
        diagnosis_year: 2025,
        units: "mmol",
        low_mgdl: 70.0,
        high_mgdl: 180.0,
        timezone: "Europe/Oslo"
      }.merge(overrides))
    end

    def with_user(**overrides)
      user = User.sole_user || create_user(**overrides)
      Current.user = user
      user
    end

    # Freeze "today" so window labels and partial-day logic are testable.
    def travel_to_reference_day(&block)
      travel_to Time.utc(2026, 8, 19, 15, 30), &block
    end
  end
end

module ActionDispatch
  class IntegrationTest
    # Bypasses the passkey ceremony: puts a verified session in the jar.
    def sign_in_as(user)
      post session_path, params: { test_user_id: user.id }
      follow_redirect! if response.redirect?
    end
  end
end
