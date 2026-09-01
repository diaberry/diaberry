require "test_helper"

class Beacon::SourceStateTest < ActiveSupport::TestCase
  setup { @user = create_user }

  test "a green light in Default mode names the app and says nothing more" do
    state = with_light(:green) { |light| Beacon::SourceState.for(default_mode, light: light) }

    assert_equal :ok, state.state
    assert_equal "Trio", state.name
    assert_nil state.sub_line
    assert_equal "Arriving", state.icon_aria
  end

  test "an amber light asks for ten minutes" do
    state = with_light(:amber) { |light| Beacon::SourceState.for(default_mode, light: light) }

    assert_equal :waiting, state.state
    assert_equal "Nothing new for a few minutes. Give it up to 10.", state.sub_line
    assert_equal "Waiting", state.icon_aria
  end

  test "a red light says how long nothing has arrived" do
    state = with_light(:red) { |light| Beacon::SourceState.for(default_mode, light: light) }

    assert_equal :none, state.state
    assert_equal "No data for more than 10 minutes.", state.sub_line
    assert_equal "Nothing arriving", state.icon_aria

    # No readings at all is the same answer on this line: nothing is arriving.
    assert_equal :none, Beacon::SourceState.for(default_mode).state
  end

  test "Sidecar names no host" do
    connection = @user.create_nightscout_connection!(url: "https://mia-cgm.example.com",
                                                     api_secret: "secret", status: "ok")

    %i[green amber red].each do |light|
      state = with_light(light) { |reading| Beacon::SourceState.for(@user, light: reading) }

      assert_equal "Following Nightscout", state.name
      assert_no_match(/mia-cgm/, state.name.to_s)
      assert_no_match(/mia-cgm/, state.sub_line.to_s)
    end

    assert_equal "mia-cgm.example.com", connection.host, "the host is known, and still never shown"
  end

  # Switching to Default from the Manage panel never asks which app it is, so
  # the card has to have something to say when nobody has picked one.
  test "the line still names something when no app has been picked" do
    user = default_mode(aid_app: nil)

    state = with_light(:red) { |light| Beacon::SourceState.for(user, light: light) }

    assert_equal "Your AID app", state.name
  end


  # "The secret is wrong" tells you what to do. "No data for ten minutes" only
  # sends you looking (decided 2026-08-30).
  test "a Nightscout that refused us says which on the line" do
    connection = @user.create_nightscout_connection!(url: "https://mia-cgm.example.com",
                                                     api_secret: "s", status: "unauthorized")

    state = with_light(:red) { |light| Beacon::SourceState.for(@user, light: light) }

    assert_equal "Nightscout said the secret is wrong.", state.sub_line
    assert_equal :none, state.state
    assert_no_match(/mia-cgm/, state.sub_line)

    connection.update!(status: "unreachable", last_error: "That address didn't answer.")
    state = with_light(:red) { |light| Beacon::SourceState.for(@user, light: light) }
    assert_equal "That address didn't answer.", state.sub_line
  end

  test "a working connection keeps the freshness line, not a timestamp" do
    @user.update!(source_mode: "default", aid_app: "trio")
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok",
                                        last_synced_at: 2.hours.ago)

    state = with_light(:red) { |light| Beacon::SourceState.for(@user, light: light) }

    assert_equal "No data for more than 10 minutes.", state.sub_line
    assert_no_match(/last synced/, state.sub_line)
  end

  test "a connection nobody has saved yet says nothing extra" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "unverified")

    state = with_light(:green) { |light| Beacon::SourceState.for(@user, light: light) }

    assert_nil state.sub_line
  end

  test "Default mode never shows a Nightscout refusal" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "unauthorized")
    user = default_mode

    state = with_light(:red) { |light| Beacon::SourceState.for(user, light: light) }

    assert_equal "No data for more than 10 minutes.", state.sub_line
  end

  # This is the panel a worried person opens, so it says the cadence out loud —
  # and the last line counts from the light's own red threshold, so the two can
  # never tell them different things (SPEC §5.5, §7.2).
  test "Sidecar says how often we look, and how long is too long" do
    @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")

    waiting = with_light(:amber) { |light| Beacon::SourceState.for(@user, light: light) }
    assert_equal "Nothing new since the last check. Diaberry checks every 5 minutes.",
                 waiting.sub_line

    none = with_light(:red) { |light| Beacon::SourceState.for(@user, light: light) }
    assert_equal "Nothing new for more than 25 minutes.", none.sub_line
    assert_equal Beacon::LoopLight::SIDECAR_RED_FROM, 25.minutes
  end
end

  private

  def default_mode(aid_app: "trio")
    @user.update!(source_mode: "default", aid_app: aid_app)
    @user
  end

  # A light with a state and nothing behind it: what the source line does with
  # each colour is the question here, not how the colour is arrived at.
  def with_light(state)
    yield Beacon::LoopLight::Reading.new(state: state, last_at: nil, age_minutes: nil)
  end
