require "test_helper"

# Diaberry is a light-only app (SPEC §14), and it has to say so in the one
# form Safari's Adaptive Dark Mode respects: `only light`. Plain `light` is
# ignored, and a darkened page recolours the glucose colours, so a "high" can
# be drawn in a colour that means something else. A page cannot detect that it
# was darkened, so this declaration is the whole defence and is pinned here.
class ColorSchemeTest < ActionDispatch::IntegrationTest
  test "the sign-in screen opts out of the browser's own darkening, in its head" do
    create_user

    get new_session_path

    assert_response :success
    assert_select "meta[name=color-scheme][content='only light']", count: 1
    assert_select "meta[name=color-scheme]", count: 1
  end

  test "so does a screen with glucose on it" do
    create_user_with_passkey(timezone: "UTC")
    sign_in_with_passkey

    get root_path

    assert_response :success
    assert_select "meta[name=color-scheme][content='only light']", count: 1
    assert_select "meta[name=color-scheme]", count: 1
  end

  # Plain `light` first, for a browser that does not know the word `only` and
  # so drops the second line; the LAST declaration is the one that has to opt out.
  test "the stylesheet the pages link says it too, as the property Apple's note names" do
    assert_includes Tokens.bundled, ":root{color-scheme:light;color-scheme:only light}"
  end

  test "the error pages say it both ways, and the last word is only light" do
    ErrorPages.bundled.each do |file, html|
      assert_includes html, '<meta name="color-scheme" content="only light">', file
      assert_includes html, ":root{color-scheme:light;color-scheme:only light}", file
      assert_equal "only light", html.scan(/color-scheme:([^;}"]+)/).flatten.last, file
    end
  end

  test "no part of the app declares a dark scheme or dark rules" do
    stylesheets = Dir[Rails.root.join("app/assets/stylesheets/**/*.css")]

    stylesheets.each do |path|
      assert_no_match(/prefers-color-scheme|color-scheme:\s*(light dark|dark)/, File.read(path),
                      "#{path} would let a dark scheme in without the glucose colours being proven")
    end
  end
end
