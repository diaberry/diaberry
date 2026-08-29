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

    # Nothing serves the two doors yet, so red with no light handed in is what
    # Phase 1 says on screen, and it is true.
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

  test "the line names the app even when the app is Other" do
    user = default_mode(aid_app: "other")

    state = with_light(:red) { |light| Beacon::SourceState.for(user, light: light) }

    assert_equal "Other AID System", state.name
    assert_equal "Your AID app", user.aid_name, "and the name for a sentence differs"
  end

  private

  def default_mode(aid_app: "trio")
    @user.update!(source_mode: "default", aid_app: aid_app)
    @user
  end

  # The light is a Phase 1 stub with no data behind it yet, so the three states
  # are reached by handing one in. Once it reads devicestatus (P2-T2) these
  # tests can seed rows instead.
  def with_light(state)
    yield Beacon::LoopLight::Reading.new(state: state, since: nil)
  end
end
