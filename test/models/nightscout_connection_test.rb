require "test_helper"

class NightscoutConnectionTest < ActiveSupport::TestCase
  setup { @user = create_user }

  test "the url and secret are encrypted at rest" do
    connection = @user.create_nightscout_connection!(url: "https://mia-cgm.example.com",
                                                     api_secret: "hunter2")

    raw = NightscoutConnection.connection.select_one(
      "SELECT url, api_secret FROM nightscout_connections WHERE id = #{connection.id}"
    )

    assert_no_match(/mia-cgm/, raw["url"])
    assert_no_match(/hunter2/, raw["api_secret"])
    assert_equal "https://mia-cgm.example.com", connection.reload.url
    assert_equal "hunter2", connection.api_secret
  end

  test "the url is normalized to https with no trailing slash" do
    connection = @user.create_nightscout_connection!(url: "mia-cgm.example.com/")

    assert_equal "https://mia-cgm.example.com", connection.url
    assert_equal "mia-cgm.example.com", connection.host
  end

  test "http is left alone for people running it on their own network" do
    connection = @user.create_nightscout_connection!(url: "http://192.168.1.20:1337")

    assert_equal "http://192.168.1.20:1337", connection.url
  end

  test "something that is not a web address is refused" do
    connection = @user.build_nightscout_connection(url: "not a url")

    assert_not connection.valid?
    assert_predicate connection.errors[:url], :any?
  end

  test "the status line is written in plain words" do
    connection = @user.create_nightscout_connection!(url: "https://a.example.com", status: "unverified")
    assert_equal "Not connected yet.", connection.status_line

    connection.update!(status: "unauthorized")
    assert_match(/secret is wrong/, connection.status_line)

    connection.update!(status: "unreachable", last_error: "That address didn't answer.")
    assert_equal "That address didn't answer.", connection.status_line

    connection.update!(status: "ok", last_synced_at: 2.hours.ago)
    assert_match(/last synced about 2 hours ago/, connection.status_line)
  end

  test "a new address or secret forgets the cached capability probe" do
    connection = @user.create_nightscout_connection!(url: "https://a.example.com", status: "ok")
    # The cache is only ever written the way Capabilities.for writes it.
    remember = -> { connection.update_column(:capabilities, { "entries_path" => "/api/v1/entries.json" }) }

    remember.call
    connection.update!(status: "unreachable")
    assert connection.reload.capabilities.present?, "an unrelated change keeps the cache"

    connection.update!(url: "https://b.example.com")
    assert_nil connection.reload.capabilities

    remember.call
    connection.update!(api_secret: "a-new-secret")
    assert_nil connection.reload.capabilities
  end

  test "reading? is false once read_until has passed" do
    connection = @user.create_nightscout_connection!(url: "https://a.example.com")

    assert_predicate connection, :reading?, "no deadline means read indefinitely"

    connection.update!(read_until: 1.day.from_now)
    assert_predicate connection, :reading?

    connection.update!(read_until: 1.minute.ago)
    assert_not connection.reading?
  end
end
