require "test_helper"

# `config/recurring.yml` drives the scheduler; `Nightscout::Sync::EVERY` is the
# same number where Ruby needs it — the loop light's Sidecar thresholds and the
# copy that tells a person how often Diaberry looks. Nothing enforces that they
# agree except this.
class Nightscout::SyncCadenceTest < ActiveSupport::TestCase
  test "the constant matches the schedule that actually runs" do
    schedule = YAML.load_file(Rails.root.join("config/recurring.yml"),
                              aliases: true).fetch("production")
                   .fetch("nightscout_sync").fetch("schedule")

    assert_equal "every #{(Nightscout::Sync::EVERY / 3600).to_i} hours", schedule,
                 "recurring.yml and Nightscout::Sync::EVERY disagree about the cadence"
  end

  # The words a person reads have to come from the same place as the thresholds,
  # or the copy outlives the schedule it describes.
  test "the copy that states the cadence agrees with it too" do
    hours = (Nightscout::Sync::EVERY / 3600).to_i

    %w[
      app/views/profile/_source_manage.html.erb
      app/views/profile/_sharing.html.erb
    ].each do |path|
      body = Rails.root.join(path).read
      assert_match(/every (#{hours}|six) hours/, body,
                   "#{path} no longer states the real cadence")
    end
  end
end
