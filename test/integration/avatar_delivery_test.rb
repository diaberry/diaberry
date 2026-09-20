require "test_helper"

# The profile picture went missing from the header of the installed app twice,
# at random, and came back on its own. Active Storage's default is a 302 to a disk
# URL signed for five minutes, in a response that tells the browser to keep the
# redirect for the same five minutes: two clocks started together and run out
# together, so a browser replaying the saved redirect a moment late follows it
# to a signature that has already expired and is answered with 404. A tab would
# have reloaded; an installed app restores its page instead, so the broken-image
# box stayed put (SPEC §6.5).
class AvatarDeliveryTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
    @user.avatar.attach(io: File.open(Rails.root.join("app/assets/images/icon-192.png")),
                        filename: "icon.png", content_type: "image/png")
  end

  test "the photo is asked for down one URL, not a redirect to a signed one" do
    get diary_path
    src = photo_src

    assert_match %r{\A/rails/active_storage/(blobs|representations)/proxy/}, src,
                 "the avatar still goes through the expiring redirect: #{src}"
    assert_equal "", URI.parse(src).query.to_s,
                 "the diary's window rode along, so the photo has a URL per period: #{src}"
  end

  test "that URL answers with the image itself and no second hop" do
    get diary_path
    get photo_src

    assert_response :success
    assert_match %r{\Aimage/}, response.media_type
    assert_predicate response.body, :present?
  end

  # The redirect's own answer was `max-age=300, private`, which is the window
  # the whole bug lived in. The proxy's is long enough that a photo already seen
  # comes off the device's own disk — which is what saves an installed app that
  # wakes a second ahead of its network.
  test "and may be kept, so a resumed app is not left fetching it again" do
    get diary_path
    get photo_src

    max_age = response.headers["Cache-Control"].to_s[/max-age=(\d+)/, 1].to_i
    assert_operator max_age, :>, 1.day.to_i,
                    "the photo expires too soon to survive a night: #{response.headers['Cache-Control']}"
  end

  # Everything above fixes the one cause that was found. This covers the ones
  # that were not: a photo that fails for any reason at all should uncover the
  # initials under it rather than the browser's grey square.
  test "a photo stands on its own initials" do
    get diary_path

    assert_select ".photo-stack" do
      assert_select "span.initials", 1
      assert_select "img.photo[data-controller=?]", "photo"
      assert_select "img.photo[data-action*=?]", "error->photo#failed"
    end
  end

  # `.photo` sets a display of its own, and an author rule beats the browser's
  # built-in [hidden] — so hiding the failed photo in JavaScript uncovers
  # nothing unless the stylesheet says so a second time.
  test "and a hidden photo is actually hidden" do
    css = Rails.root.join("app/assets/stylesheets/app.css").read

    assert_match(/\.photo\[hidden\]\{display:none\}/, css,
                 "without this rule the broken photo stays on top of the initials")
  end

  private
    # The header's avatar, whichever half of the proxy route this machine's
    # libvips support sends it down.
    def photo_src
      css_select("img.photo--28").first["src"]
    end
end
