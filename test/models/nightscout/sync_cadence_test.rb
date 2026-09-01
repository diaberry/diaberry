require "test_helper"

# `config/recurring.yml` drives the scheduler; `Nightscout::Sync::EVERY` and
# `SWEEP_EVERY` are the same two numbers where Ruby needs it — the loop light's
# Sidecar thresholds and the copy that tells a person how often Diaberry looks.
# Nothing enforces that they agree except this.
class Nightscout::SyncCadenceTest < ActiveSupport::TestCase
  def entry(name)
    YAML.load_file(Rails.root.join("config/recurring.yml"), aliases: true)
        .fetch("production").fetch(name)
  end

  test "the fast poll matches the schedule that actually runs" do
    assert_equal "every #{(Nightscout::Sync::EVERY / 60).to_i} minutes",
                 entry("nightscout_sync").fetch("schedule"),
                 "recurring.yml and Nightscout::Sync::EVERY disagree about the cadence"
  end

  # The deep sweep is the other half of the schedule: it is what catches a
  # phone that was offline all evening, and it has its own constant for the
  # same reason the fast one does.
  test "the deep sweep matches its constant, and asks for a deep run" do
    sweep = entry("nightscout_sweep")

    assert_equal "every #{(Nightscout::Sync::SWEEP_EVERY / 3600).to_i} hours",
                 sweep.fetch("schedule"),
                 "recurring.yml and Nightscout::Sync::SWEEP_EVERY disagree"
    assert_equal [ "deep" ], sweep.fetch("args"),
                 "the sweep entry has to ask for the deep run, or it is a second fast poll"
    assert_equal "SyncNightscoutJob", sweep.fetch("class")
  end

  # The words a person reads have to come from the same place as the thresholds,
  # or the copy outlives the schedule it describes.
  test "the copy that states the cadence agrees with it too" do
    minutes = (Nightscout::Sync::EVERY / 60).to_i

    %w[
      app/views/profile/_source_manage.html.erb
      app/views/profile/_sharing.html.erb
    ].each do |path|
      body = Rails.root.join(path).read
      assert_match(/every (#{minutes}|five) minutes/, body,
                   "#{path} no longer states the real cadence")
    end
  end
end
