require "test_helper"

# What a backup chosen on the welcome screen does to the wizard's state
# (SPEC §8.1): which steps it answers, what it fills in, and what it never does.
class Onboarding::StateBackupTest < ActiveSupport::TestCase
  MADE = Time.utc(2026, 9, 30, 12)

  def summary
    @summary ||= begin
      build_a_small_diary
      lines = written_berry_lines(now: MADE)
      Berry::Check.call(berry_source(lines))
    end
  end

  def blob
    @blob ||= ActiveStorage::Blob.create_and_upload!(io: StringIO.new("x"), filename: "diaberry.berry",
                                                     content_type: "application/octet-stream")
  end

  def staged(**attributes)
    Onboarding::State.new(attributes).tap { it.stage_berry(blob, summary) }
  end

  test "with no backup the path is exactly what it was, and the new step is not on it" do
    state = Onboarding::State.new
    sidecar = Onboarding::State.new(source_mode: "sidecar")
    default = Onboarding::State.new(source_mode: "default", ns_used: "yes")

    assert_not state.berry_staged?
    assert_not_includes state.visible_steps, "berry"
    assert_equal %w[welcome intro treatment aid connect name photo dob diagnosed units target account setup], sidecar.visible_steps
    assert_equal %w[welcome intro treatment aid connect nsq import name photo dob diagnosed units target account setup], default.visible_steps
  end

  test "a backup answers the questions it can, and the history, and leaves the ones about this server" do
    %w[sidecar default].each do |mode|
      state = staged(source_mode: mode, ns_used: "yes")

      assert_equal %w[welcome berry treatment aid connect account setup], state.visible_steps, mode
    end
  end

  test "it never touches the choice of app, the mode or the connection" do
    state = staged

    [ :aid_app, :source_mode, :upload_credential_id, :ns_used, :import_range, :nightscout_url, :nightscout_secret,
      :nightscout_auth_kind, :nightscout_status, :treatment ].each do |attribute|
      assert_nil state.public_send(attribute), attribute
    end
    assert_not state.complete?("treatment")
    assert_not state.complete?("aid")
    assert_not state.complete?("connect")
  end

  test "pens still end it: a dead end stays a dead end with a backup in hand" do
    state = staged(treatment: "mdi")

    assert_equal "mdi", state.visible_steps.last
  end

  test "what the backup says is what the wizard holds, for the account to be made from" do
    state = staged

    assert_equal "Mia Molvik", state.name
    assert_equal Date.new(2001, 3, 14), state.date_of_birth
    assert_equal Date.new(2015, 1, 1), state.diagnosed_on
    assert_equal "mmol", state.units
    assert_equal "24h", state.clock_choice
    assert_equal [ 70.0, 180.0 ], [ state.low_mgdl, state.high_mgdl ]
    assert_equal "Europe/Oslo", state.home_zone
    assert_equal "Oslo", state.home_city
    assert state.ready_to_create?, "an account can be made without the name step"
  end

  test "the home is the profile's, whatever the phone says" do
    state = staged(timezone: "America/New_York")

    assert_equal "Europe/Oslo", Onboarding::Completion.new(state, credential: nil, challenge: nil).send(:resolved_timezone)
  end

  test "a backup without a date of birth leaves none, and nothing is invented" do
    summary.profile["date_of_birth"] = nil
    summary.profile["diagnosed_on"] = nil
    state = staged

    assert_nil state.date_of_birth
    assert_nil state.diagnosed_on
    assert_not state.date_of_birth_given?
  end

  test "the step is complete once a backup is chosen, and not before" do
    assert_not Onboarding::State.new.complete?("berry")
    assert staged.complete?("berry")
  end

  test "what is kept is a signed id and a small summary, which a cookie survives" do
    state = staged

    assert_equal blob, state.berry_blob
    assert_equal summary, state.berry
    json = JSON.generate(state.to_h)
    assert_operator json.bytesize, :<, 3.kilobytes, "a session cookie is 4 KB for everything"
    assert_equal summary, Onboarding::State.new(JSON.parse(json)).berry
  end

  test "a file that is no longer there is not found" do
    state = staged
    ActiveStorage::Blob.where(id: blob.id).delete_all

    assert_nil state.berry_blob
    assert state.berry_staged?, "staged is what the session says; the controller checks the file"
  end

  test "forgetting a backup leaves the wizard as it would be had none been chosen" do
    state = staged(timezone: "Europe/Berlin", treatment: "aid", source_mode: "default")
    state.forget_berry!

    assert_not state.berry_staged?
    assert_nil state.berry_summary
    assert_nil state.name
    assert_nil state.date_of_birth
    assert_equal Glucose::Units::MMOL, state.units
    assert_equal [ 70.0, 180.0 ], [ state.low_mgdl, state.high_mgdl ]
    assert_nil state.home_zone
    assert_equal "aid", state.treatment, "what was answered on this server's own steps stays"
    assert_equal "default", state.source_mode
    assert_includes state.visible_steps, "intro"
    assert_not_includes state.visible_steps, "berry"
  end

  # The ring sweeps over the whole list, so a step added to it must not move the
  # ring for any step that was already there.
  test "the progress ring is where it was for every step that was already there" do
    was = %w[welcome intro treatment mdi aid connect nsq import name photo dob diagnosed units target account setup]
    state = Onboarding::State.new

    was.each do |step|
      index = was.index(step)
      start = was.index("treatment")
      expected = index < start ? 0.0 : (index - start).to_f / (was.length - 1 - start)

      assert_in_delta expected, state.progress(step), 1e-9, step
    end
    assert_equal 0.0, state.progress("berry")
  end
end
