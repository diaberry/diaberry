# The initials + colour rule from the prototype's InitialsAvatar: initials are
# the first letter of the first and last word, the colour is a stable hash of
# the name over the --who-* palette (PLAN §7.1).
module Avatar
  PALETTE = %w[
    who-maroon who-navy who-orange who-purple who-red who-brown
    who-green who-grey who-teal who-olive who-plum who-sky
  ].freeze

  class << self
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
