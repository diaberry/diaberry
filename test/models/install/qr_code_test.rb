require "test_helper"

class Install::QrCodeTest < ActiveSupport::TestCase
  test "it encodes the URL it was given" do
    qr = Install::QrCode.new("https://diaberry.example.org")

    assert_equal "https://diaberry.example.org", qr.url
  end

  test "the viewBox leaves a quiet zone on every side" do
    qr = Install::QrCode.new("https://diaberry.example.org")
    symbol = qr.size - (Install::QrCode::QUIET_ZONE * 2)

    assert_operator symbol, :>=, 21, "no QR symbol is smaller than version 1"
    assert_equal 0, (symbol - 21) % 4, "every version is four modules wider than the last"
  end

  test "the path is drawn inside the quiet zone" do
    qr = Install::QrCode.new("https://diaberry.example.org")
    xs = qr.path.scan(/M(\d+) (\d+)/).flatten.map(&:to_i)

    assert_operator xs.min, :>=, Install::QrCode::QUIET_ZONE
    assert_operator xs.max, :<, qr.size - Install::QrCode::QUIET_ZONE
  end

  test "it draws something, and only closed subpaths" do
    path = Install::QrCode.new("https://diaberry.example.org").path

    assert_operator path.scan("z").length, :>, 20
    assert_equal path.scan("M").length, path.scan("z").length
  end

  test "a self-link is short enough for a scannable symbol" do
    qr = Install::QrCode.for("https://diaberry.example/d/kq7fw2d3m2pabcde")

    # A version-3 symbol is 29 modules plus the quiet zone; anything much
    # larger stops reading at 150 px on a phone across a kitchen.
    assert_operator qr.size, :<=, 41
  end

  test "different URLs give different symbols" do
    one = Install::QrCode.new("https://one.example.org").path
    two = Install::QrCode.new("https://two.example.org").path

    refute_equal one, two
  end

  test "the same URL is only ever built once" do
    first = Install::QrCode.for("https://cached.example.org")

    assert_same first, Install::QrCode.for("https://cached.example.org")
  end
end
