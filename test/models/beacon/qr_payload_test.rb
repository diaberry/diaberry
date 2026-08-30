require "test_helper"

class Beacon::QrPayloadTest < ActiveSupport::TestCase
  test "a share QR carries the self-link, not the address and password" do
    url = "https://diaberry.example/d/kq7fw2d3m2pabcde"

    assert_equal url, Beacon::QrPayload.for_share(url)
  end

  test "the payload is short enough for a scannable symbol" do
    url = "https://diaberry.example/d/kq7fw2d3m2pabcde"

    qr = Install::QrCode.for(Beacon::QrPayload.for_share(url))

    # A version-3 symbol is 29 modules plus the quiet zone; anything much
    # larger stops reading at 150 px on a phone across a kitchen.
    assert_operator qr.size, :<=, 41
  end
end
