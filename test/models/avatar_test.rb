require "test_helper"

class AvatarTest < ActiveSupport::TestCase
  ICON = Rails.root.join("app/assets/images/icon-192.png")

  # "Starts with image/" let through everything a browser calls an image,
  # including types Active Storage cannot make a variant of, and the page asks
  # for a variant of every photo it draws.
  test "a photo is a type Active Storage can resize, not anything called image" do
    %w[image/jpeg image/png image/gif image/webp].each do |type|
      assert Avatar.acceptable_type?(type), "#{type} is a photo"
    end

    [ "image/svg+xml", "image/x-unknown", "text/html", "application/pdf", "", nil ].each do |type|
      assert_not Avatar.acceptable_type?(type), "#{type.inspect} is not"
    end
  end

  # One sample image proves nothing here. The first version of this pipeline
  # flattened unconditionally, which is a band-count mismatch on an image with
  # no alpha — so plain RGB, the commonest photo there is, raised and was
  # swallowed by the rescue while greyscale and RGBA sailed through. Every band
  # count a camera or a screenshot can produce gets its own turn.
  {
    "greyscale" => [ [], ".jpg" ],
    "colour" => [ [ 90, 60 ], ".jpg" ],
    "colour with transparency" => [ [ 90, 60, 128 ], ".png" ]
  }.each do |shape, (extra_bands, suffix)|
    test "a large #{shape} photo is stored as a small stripped JPEG" do
      skip "libvips is not installed on this machine" unless Avatar.resizes?

      big = Tempfile.new([ "big", suffix ], binmode: true)
      image = Vips::Image.black(2400, 1800).add(128).cast(:uchar)
      image = image.bandjoin(extra_bands) if extra_bands.any?
      image.write_to_file(big.path)

      small = Avatar.downscale(File.open(big.path, "rb"))

      assert_not_nil small, "#{shape} was not downscaled at all"
      out = Vips::Image.new_from_file(small.path)
      assert_operator out.width, :<=, Avatar::STORED_PX
      assert_operator out.height, :<=, Avatar::STORED_PX
      assert_operator File.size(small.path), :<, File.size(big.path)
      # Transparency is flattened onto white, not onto the black a bare JPEG
      # save would leave behind.
      assert_not out.has_alpha?
      # EXIF goes with it: a photo off a phone carries where it was taken, and a
      # diabetes diary is the last place to keep a home address by accident.
      assert_empty out.get_fields.grep(/exif/)
    ensure
      big&.close!
    end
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

  # The circle used to change colour on every keystroke, because the hash read
  # the whole string. One letter, one colour (SPEC §7.1).
  test "the colour follows the first letter, so typing a name does not change it" do
    assert_equal Avatar.palette_class("A"), Avatar.palette_class("Anna")
    assert_equal Avatar.palette_class("A"), Avatar.palette_class("Anna Molvik")
    assert_equal Avatar.palette_class("anna"), Avatar.palette_class("Anna"),
                 "the letter is taken from the initials, which are upcased"
  end

  test "different first letters land on different colours often enough to tell apart" do
    tones = ("A".."Z").map { Avatar.palette_class(it) }

    assert_operator tones.uniq.length, :>=, 10, "the palette is barely being used"
  end
end
