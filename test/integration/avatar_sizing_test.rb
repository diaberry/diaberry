require "test_helper"

# A photo in the header rendered at whatever the camera gave it — a portrait
# filled the whole screen — because `avatar_for` sized itself with a CSS class
# alone and nobody had written `.photo--28`. The initials half had that size,
# so the gap only showed once a real photo was attached, which no test did.
class AvatarSizingTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
    @user.avatar.attach(io: File.open(Rails.root.join("app/assets/images/icon-192.png")),
                        filename: "icon.png", content_type: "image/png")
  end

  test "a photo in the header carries its own size, not the camera's" do
    get diary_path

    assert_select "img.photo--28" do |images|
      assert_equal "28", images.first["width"]
      assert_equal "28", images.first["height"]
    end
  end

  test "a photo on the profile carries its own size too" do
    get profile_path

    assert_select "img.photo--72" do |images|
      assert_equal "72", images.first["width"]
      assert_equal "72", images.first["height"]
    end
  end

  # The other half of that gap, and the one it took a person looking at an
  # invite page to find: a size a *view* asks for that the stylesheet has never
  # heard of. `.initials` is an inline-flex with a pill radius and no size of
  # its own, so `initials--36` — which nothing defined — drew "M" as a tall
  # narrow ellipse. The symmetry test below cannot see this: 36 was missing from
  # both halves, so both halves agreed.
  test "every size a view asks for is a size the stylesheet defines" do
    css = Rails.root.join("app/assets/stylesheets/app.css").read
    defined = css.scan(/\.initials--(\d+)\{/).flatten.to_set

    asked = Dir[Rails.root.join("app/views/**/*.erb")].flat_map do |file|
      File.read(file).scan(%r{(?:initials_avatar[^%]*?|avatar_for[^%]*?|shared/photo[^%]*?)size:\s*(\d+)})
    end.flatten.to_set
    # The helper's own default, which no call site has to name.
    asked << "34"

    assert_equal Set.new, asked - defined,
                 "views ask for avatar sizes the stylesheet does not define: " \
                 "#{(asked - defined).to_a.sort.join(', ')}"
  end

  # The two halves of `avatar_for` have to offer the same sizes: a size the
  # initials can draw but a photo cannot is exactly the bug above.
  test "every initials size has a photo size behind it" do
    css = Rails.root.join("app/assets/stylesheets/app.css").read
    initials = css.scan(/\.initials--(\d+)\{/).flatten.sort
    photos = css.scan(/\.photo--(\d+)\{/).flatten.sort

    assert_equal initials, photos,
                 "sizes drew as initials but not as photos: #{(initials - photos).join(', ')}"
  end
end
