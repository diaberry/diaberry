require "application_system_test_case"

# The header's photo came back as the browser's broken-image box twice, in the
# installed app, and stayed there — an installed app restores its page rather
# than reloading it, so nothing ever asked for the picture again (SPEC §6.5).
# The expiring redirect that caused it is gone; this is the net under whatever
# else can go wrong, and it only works if three pieces agree: the initials are
# in the markup underneath, the controller hides a photo that fails, and the
# stylesheet lets `hidden` mean hidden against `.photo`'s own display.
class PhotoFallbackTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "UTC", name: "Mia Molvik")
    Current.user = @user
    @user.avatar.attach(io: File.open(Rails.root.join("app/assets/images/icon-192.png")),
                        filename: "icon.png", content_type: "image/png")
    sign_in_through_recovery
  end

  test "a photo that never arrives leaves the initials in its place" do
    visit profile_path
    assert_selector ".photo-stack img.photo", visible: true

    # A real 404 down a real image request, so the browser raises the same
    # `error` a dead URL would. Nothing here fakes the event.
    page.execute_script(<<~JS)
      document.querySelectorAll(".photo-stack img.photo").forEach((img) => {
        img.src = "/rails/active_storage/blobs/proxy/not-a-signed-id/gone.png"
      })
    JS

    assert_no_selector ".photo-stack img.photo", visible: true
    assert_selector ".photo-stack .initials", text: "MM", visible: true
  end
end
