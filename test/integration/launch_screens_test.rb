require "test_helper"

# SPEC §7.4: iOS shows a blank screen while a home-screen app waits for its
# server unless the page names a picture for the phone's own screen.
class LaunchScreensIntegrationTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
  end

  test "the head names one picture per screen, each with the query that is that screen's own" do
    get diary_path

    assert_select "link[rel='apple-touch-startup-image']", LaunchScreens.screens.size
    LaunchScreens.screens.each do |screen|
      assert_select "link[rel='apple-touch-startup-image'][media=?]", screen.media, 1 do |links|
        assert_match(/launch-#{screen.pixels.join("x")}.*\.png\z/, links.first["href"])
      end
    end
  end

  test "each picture the head names is served, as an image" do
    get diary_path
    hrefs = css_select("link[rel='apple-touch-startup-image']").map { it["href"] }

    assert_equal LaunchScreens.screens.size, hrefs.size
    hrefs.each do |href|
      get href

      assert_response :success, href
      assert_equal "image/png", response.media_type, href
    end
  end

  test "the pages the app draws without its layout wear them too, since a phone can open on any of them" do
    # The sign-in page is where a phone with no session lands.
    reset!
    get new_session_path

    assert_select "link[rel='apple-touch-startup-image']", LaunchScreens.screens.size
  end
end
