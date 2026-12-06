require "test_helper"

# The pictures an iPhone shows while a home-screen Diaberry opens (SPEC §7.4).
class LaunchScreensTest < ActiveSupport::TestCase
  # The same shape as the error pages' and the tokens' drift tests, with one
  # difference: Chrome does not draw a pixel the same twice across versions, so
  # what is compared is the recipe (the table, the document, the font) and not
  # the files it drew.
  test "the pictures were drawn from the recipe that is in the code" do
    assert_not LaunchScreens.stale?, "the launch pictures are behind LaunchScreens — run bin/rails launch:bundle"
  end

  test "every screen has a PNG of exactly its pixels, because iOS ignores one that is a pixel off" do
    LaunchScreens.screens.each do |screen|
      path = LaunchScreens.path(screen)

      assert path.exist?, "#{screen.file} is missing — run bin/rails launch:bundle"
      assert_equal screen.pixels, LaunchScreens.png_size(path), screen.file
    end
  end

  # The bug this is for: headless Chrome will not open a window narrower than
  # about 500px, so pictures laid out at a phone's 375 to 440 came out the right
  # size with the berry a third of the way off centre. A size check passes that.
  test "the berry and its words are in the middle of every picture, and a little above it" do
    require "vips"

    LaunchScreens.screens.each do |screen|
      image = Vips::Image.new_from_file(LaunchScreens.path(screen).to_s)
      left, top, width, height = image.find_trim(background: [ 251, 248, 247 ], threshold: 8)
      across, down = screen.pixels

      assert_in_delta across / 2.0, left + width / 2.0, 3, "#{screen.file} is off centre side to side"
      assert_operator top + height / 2.0, :<, down / 2.0, "#{screen.file} sits below the middle"
      assert_operator top + height / 2.0, :>, down * 0.4, "#{screen.file} sits too high"
    end
  end

  test "no file lies about a screen and none is left behind by a screen that was dropped" do
    wanted = LaunchScreens.screens.map { File.basename(it.file) }

    assert_equal wanted.sort, LaunchScreens::DIRECTORY.children.map { it.basename.to_s }.sort
  end

  test "no two screens answer to the same query, or iOS has two pictures to choose from" do
    queries = LaunchScreens.screens.map(&:media)

    assert_equal queries.uniq, queries
  end

  test "a query names the screen the way iOS reads it, portrait" do
    screen = LaunchScreens::Screen.new(393, 852, 3, "")

    assert_equal "(device-width: 393px) and (device-height: 852px) " \
                 "and (-webkit-device-pixel-ratio: 3) and (orientation: portrait)", screen.media
    assert_equal [ 1179, 2556 ], screen.pixels
    assert_equal "launch/launch-1179x2556.png", screen.file
  end

  test "the document is paper, the berry and the words, with the font inside it and nothing to fetch" do
    html = LaunchScreens.document(LaunchScreens.screens.first)

    assert_includes html, "background:#FBF8F7"
    assert_includes html, "Opening Diaberry…"
    assert_includes html, 'fill="#6BA076"'
    assert_includes html, "data:font/woff2;base64,"
    # `assert_no_match` would print the whole font on a failure.
    assert_not html.match?(/<script|<link|https?:|url\((?!data:|#)/i), "the document must fetch nothing"
  end

  test "a file that is not a PNG has no size" do
    Tempfile.create("not-a-png") do |file|
      file.write("GIF89a" + "\0" * 40)
      file.flush

      assert_nil LaunchScreens.png_size(Pathname(file.path))
    end
  end
end
