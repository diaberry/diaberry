# The initials + colour rule: initials are
# the first letter of the first and last word, the colour is a stable hash of
# the name over the --who-* palette (SPEC §7.1).
module Avatar
  PALETTE = %w[
    who-maroon who-navy who-orange who-purple who-red who-brown
    who-green who-grey who-teal who-olive who-plum who-sky
  ].freeze

  # An avatar is never drawn larger than 72 CSS pixels, so 512 is generous even
  # on a three-times display. Storing the 12-megapixel original a phone hands
  # over would be keeping ten megabytes to draw a circle the size of a thumbnail.
  STORED_PX = 512

  # What a phone actually produces, not what is convenient to store. A current
  # iPhone or Android JPEG is commonly 5-15 MB, so the old five-megabyte wall
  # refused ordinary photos. This ceiling is a guard against someone filling a
  # small VPS's disk, which is a different question, and it is only ever met by
  # the original — what gets kept is the downscale below.
  MAX_UPLOAD_BYTES = 25.megabytes

  class << self
    # Whether a photo of this type can be shown. The answer is "can Active
    # Storage resize it", not "does it start with `image/`": the page asks for a
    # variant of every photo it draws, and a type that has none (an SVG, say, or
    # anything a browser calls an image that vips does not) made that call raise,
    # which is a 500 on every page with the owner's picture on it. The same list
    # keeps an SVG, which can carry script, out of a place that serves it back.
    def acceptable_type?(content_type) = ActiveStorage.variable_content_types.include?(content_type.to_s)

    # The bytes worth keeping: the photo squared down to STORED_PX and stripped.
    # Returns nil when this machine cannot resize, and the caller stores the
    # original instead — the Docker image ships libvips, a laptop may not.
    #
    # `strip` is not only about size. A photo off a phone carries EXIF, and EXIF
    # carries where it was taken. Diaberry has no use for that, and a diabetes
    # diary is the last place to keep a home address by accident.
    def downscale(file)
      return nil unless resizes?

      ImageProcessing::Vips
        .source(file)
        # Flatten only where there is transparency to flatten. `flatten` wants a
        # background with one value per colour band *underneath* the alpha, so
        # an unconditional three-value background is a size mismatch on an
        # ordinary RGB photo — which is to say on almost every photo. It raised,
        # the rescue below swallowed it, and nothing was ever downscaled.
        .custom { |image| image.has_alpha? ? image.flatten(background: [ 255 ] * (image.bands - 1)) : image }
        .resize_to_limit(STORED_PX, STORED_PX)
        .convert("jpeg")
        .saver(quality: 82, strip: true)
        .call
    rescue StandardError => e
      # An image vips cannot read is not a crash: the original goes to the
      # validations, which say something a person can act on.
      Rails.logger.info("Avatar downscale skipped: #{e.class}: #{e.message}")
      nil
    end

    # Resizing an uploaded photo needs libvips (or ImageMagick) on the machine,
    # not only the gems that talk to it. The Docker image installs libvips; a
    # laptop that has only run `bundle install` may not have it, and a missing
    # library should not take the page down — the original is served instead.
    def resizes?
      return @resizes unless @resizes.nil?

      @resizes =
        begin
          case ActiveStorage.variant_processor
          when :vips        then require("vips") || true
          when :mini_magick then require("mini_magick") && MiniMagick.cli_version.present?
          else false
          end
        rescue LoadError, StandardError
          false
        end
    end

    # For tests, which need to see both sides of that.
    def forget_resizing! = @resizes = nil

    def initials(name)
      parts = name.to_s.strip.split(/\s+/).reject(&:empty?)
      return "?" if parts.empty?
      first = parts.first[0]
      last  = parts.length > 1 ? parts.last[0] : ""
      "#{first}#{last}".upcase
    end

    # Keyed on the **first letter**, not the whole name: hashing the string
    # meant the circle changed colour on every keystroke as a name was typed,
    # and again the moment a surname was added — a maintainer decision. One letter,
    # one colour, settled from the first character (SPEC §7.1).
    def palette_class(name)
      PALETTE[hash_of(initials(name)[0]) % PALETTE.length]
    end

    private

    def hash_of(name)
      name.to_s.each_char.reduce(0) { |h, c| (h * 31 + c.ord) % 9973 }
    end
  end
end
