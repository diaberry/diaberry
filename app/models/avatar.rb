# The initials + colour rule from the prototype's InitialsAvatar: initials are
# the first letter of the first and last word, the colour is a stable hash of
# the name over the --who-* palette (PLAN §7.1).
module Avatar
  PALETTE = %w[
    who-maroon who-navy who-orange who-purple who-red who-brown
    who-green who-grey who-teal who-olive who-plum who-sky
  ].freeze

  class << self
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

    def palette_class(name)
      PALETTE[hash_of(name) % PALETTE.length]
    end

    private

    def hash_of(name)
      name.to_s.each_char.reduce(0) { |h, c| (h * 31 + c.ord) % 9973 }
    end
  end
end
