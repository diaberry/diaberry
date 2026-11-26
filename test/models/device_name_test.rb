require "test_helper"

# `DeviceName.phone?` is what the setup guard asks (SPEC §8.1). It is a guess
# from a user agent and is allowed to be wrong, but only in the harmless
# direction: a browser it takes for a computer gets the wizard.
class DeviceNameTest < ActiveSupport::TestCase
  IPHONE_SAFARI  = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 " \
                   "(KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
  IPHONE_CHROME  = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 " \
                   "(KHTML, like Gecko) CriOS/126.0.6478.153 Mobile/15E148 Safari/604.1"
  ANDROID_CHROME = "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 " \
                   "(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36"
  ANDROID_FIREFOX = "Mozilla/5.0 (Android 14; Mobile; rv:127.0) Gecko/127.0 Firefox/127.0"

  ANDROID_TABLET = "Mozilla/5.0 (Linux; Android 13; SM-X700) AppleWebKit/537.36 " \
                   "(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
  IPAD_CHROME    = "Mozilla/5.0 (iPad; CPU OS 17_5 like Mac OS X) AppleWebKit/605.1.15 " \
                   "(KHTML, like Gecko) CriOS/126.0.6478.153 Mobile/15E148 Safari/604.1"
  # What iPadOS Safari sends by default, and what any phone sends after "Request
  # Desktop Website".
  MAC_SAFARI     = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 " \
                   "(KHTML, like Gecko) Version/17.5 Safari/605.1.15"
  WINDOWS_CHROME = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " \
                   "(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"

  test "an iPhone and an Android phone are phones, in any browser" do
    [ IPHONE_SAFARI, IPHONE_CHROME, ANDROID_CHROME, ANDROID_FIREFOX ].each do |agent|
      assert DeviceName.phone?(agent), "#{agent} is a phone"
    end
  end

  test "a tablet is not a phone: the wizard fits it" do
    assert_not DeviceName.phone?(ANDROID_TABLET), "an Android tablet says Android but not Mobile"
    assert_not DeviceName.phone?(IPAD_CHROME)
  end

  test "an iPad on its default agent, a phone asking for the desktop site and a computer all pass" do
    [ MAC_SAFARI, WINDOWS_CHROME, "", nil ].each do |agent|
      assert_not DeviceName.phone?(agent), "#{agent.inspect} is not taken for a phone"
    end
  end

  # The other question `DeviceName` answers is a different one, and it has not
  # moved: the Devices list and the install prompt's kill switch still call any
  # Android a phone (SPEC §3.2b, §7.5).
  test "the device name is unchanged" do
    assert_equal "Android phone", DeviceName.device(ANDROID_TABLET)
    assert_equal "iPad", DeviceName.device(IPAD_CHROME)
    assert_equal "Mac", DeviceName.device(MAC_SAFARI)
  end
end
