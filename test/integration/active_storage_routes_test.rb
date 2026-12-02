require "test_helper"

# Active Storage draws two routes of its own that let a caller put bytes on the
# volume, and its controllers do not inherit ApplicationController, so none of
# the app's gates (sign-in, setup, rate limits) stand in front of them. Nothing
# here uploads straight to storage — every photo arrives through a form with a
# session behind it — so both answer 404 whoever asks (SPEC §6.5).
class ActiveStorageRoutesTest < ActionDispatch::IntegrationTest
  PNG = "\x89PNG\r\n\x1A\n".b.freeze

  test "a direct upload cannot be asked for" do
    post "/rails/active_storage/direct_uploads",
         params: { blob: { filename: "x.png", content_type: "image/png", byte_size: PNG.bytesize,
                           checksum: OpenSSL::Digest::MD5.base64digest(PNG) } },
         as: :json

    assert_response :not_found
    assert_equal 0, ActiveStorage::Blob.count
  end

  # A made-up token would be refused by the disk service all the same, so this
  # one is real: minted the way a direct upload mints it. Without the closed
  # route this PUT is answered 204 and the bytes land on disk.
  test "bytes cannot be put to the disk service, even with a token it signed" do
    ActiveStorage::Current.url_options = { host: "www.example.com" }
    blob = ActiveStorage::Blob.create_before_direct_upload!(
      filename: "x.png", content_type: "image/png", byte_size: PNG.bytesize,
      checksum: OpenSSL::Digest::MD5.base64digest(PNG)
    )
    path = URI(blob.service_url_for_direct_upload).path

    put path, params: PNG, headers: blob.service_headers_for_direct_upload

    assert_response :not_found
    assert_not blob.service.exist?(blob.key), "the PUT stored a file"
  end
end
