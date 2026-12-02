require "test_helper"

# A photo is shown through a variant of it, and Active Storage can make one only
# for some types. "Starts with image/" let an SVG (and anything else a browser
# will call an image) in through every door that takes a picture, and the next
# page that drew it raised: a 500 on the profile, the diary, everywhere the
# owner's picture is.
class PhotoTypesTest < ActionDispatch::IntegrationTest
  SVG = "<svg xmlns='http://www.w3.org/2000/svg' width='8' height='8'><rect width='8' height='8'/></svg>".freeze

  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
  end

  test "a share's photo that is an SVG is not kept, and the page still draws" do
    assert_no_difference "ActiveStorage::Attachment.count" do
      post shares_path, params: { share: { name: "Mum", kind: "person", photo: svg_upload } }
    end

    get profile_path
    assert_response :success
  end

  test "a profile photo that is an SVG is not kept as one" do
    patch profile_path, params: { user: { avatar: svg_upload } }

    # Where libvips can read it, the upload is downscaled to a JPEG on the way in;
    # where it cannot, the original is refused. Either way nothing is left that
    # the next page cannot draw.
    avatar = @user.reload.avatar
    assert_not avatar.attached? && avatar.content_type == "image/svg+xml"

    get profile_path
    assert_response :success
  end

  # The wizard route is open before any account exists.
  test "the setup photo step refuses an SVG before a blob is written" do
    delete session_path
    User.destroy_all
    patch onboarding_path(step: "name"), params: { onboarding: { name: "Mia M" } }

    assert_no_difference "ActiveStorage::Blob.count" do
      patch onboarding_path(step: "photo"),
            params: { action_name: "stay", onboarding: { photo: svg_upload } }
    end

    assert_response :unprocessable_entity
    assert_match(/does not look like a photo/, response.body)
  end

  # Already stored, from before the checks were there: it is drawn as it is.
  test "a photo of a type with no variant is drawn rather than raising" do
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(SVG), filename: "me.svg",
                                                  content_type: "image/svg+xml")
    ActiveStorage::Attachment.create!(name: "avatar", record: @user, blob: blob)

    get profile_path
    assert_response :success

    get diary_path
    assert_response :success
    assert_select "img.photo--28"
  end

  private

  def svg_upload
    file = Tempfile.new([ "me", ".svg" ])
    file.write(SVG)
    file.flush
    (@uploads ||= []) << file # held, so it is not collected before the request reads it
    Rack::Test::UploadedFile.new(file.path, "image/svg+xml")
  end
end
