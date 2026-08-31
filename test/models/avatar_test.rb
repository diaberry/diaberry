require "test_helper"

class AvatarTest < ActiveSupport::TestCase
  ICON = Rails.root.join("app/assets/images/icon-192.png")

  # The whole point of keeping only the downscale: a phone hands over
  # megapixels to draw a circle 72 pixels wide.
  test "a large photo is stored as a small stripped JPEG" do
    skip "libvips is not installed on this machine" unless Avatar.resizes?

    big = Tempfile.new([ "big", ".png" ], binmode: true)
    Vips::Image.black(2400, 1800).add(128).cast(:uchar).bandjoin([ 128, 128 ]).write_to_file(big.path)

    small = Avatar.downscale(File.open(big.path, "rb"))

    assert_not_nil small
    out = Vips::Image.new_from_file(small.path)
    assert_operator out.width, :<=, Avatar::STORED_PX
    assert_operator out.height, :<=, Avatar::STORED_PX
    assert_operator File.size(small.path), :<, File.size(big.path)
    # EXIF goes with it: a photo off a phone carries where it was taken, and a
    # diabetes diary is the last place to keep a home address by accident.
    assert_empty out.get_fields.grep(/exif/)
  ensure
    big&.close!
  end

  # A machine without libvips keeps the original rather than losing the photo.
  # `forget_resizing!` is on the module for exactly this: seeing both sides.
  test "downscaling answers nil rather than raising when it cannot run" do
    Avatar.instance_variable_set(:@resizes, false)

    assert_nil Avatar.downscale(File.open(ICON, "rb"))
  ensure
    Avatar.forget_resizing!
  end

  # Something that is not an image at all must not take the request down; the
  # validations are what tell the person, in words they can act on.
  test "a file vips cannot read answers nil" do
    skip "libvips is not installed on this machine" unless Avatar.resizes?

    assert_nil Avatar.downscale(File.open(Rails.root.join("README.md"), "rb"))
  end
end
