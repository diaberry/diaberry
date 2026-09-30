module Berry
  # What a checked file holds, small enough to keep in the wizard's cookie
  # (T10): counts, two dates and the profile, never a list of anything. It is
  # what the person is shown before they say to use the file, and what
  # prefills the questions the file already answers (SPEC §8.12.5).
  #
  # `counts` has every type of the format, zeros included, in file order, and
  # `skipped` is how many records the file had that this Diaberry does not know.
  class Summary < Data.define(:format, :app, :made_at, :schema, :counts, :skipped,
                              :first_reading_at, :last_reading_at, :profile, :home)
    # The things a person would recognise in it, and what each is called.
    HIGHLIGHTS = { "reading" => "reading", "treatment" => "treatment", "appointment" => "visit",
                   "report" => "report", "experiment" => "experiment", "therapy_change" => "Therapy change" }.freeze

    def readings = counts.fetch("reading", 0)

    # "612,000 readings", "41 Therapy changes": only what there is any of.
    def highlights
      HIGHLIGHTS.filter_map do |type, noun|
        count = counts.fetch(type, 0)
        "#{ActiveSupport::NumberHelper.number_to_delimited(count)} #{noun.pluralize(count)}" if count.positive?
      end
    end

    def records = counts.values.sum

    # The days the readings cover, nil for a diary with none.
    def span
      return nil unless first_reading_at && last_reading_at

      first_reading_at.to_date..last_reading_at.to_date
    end

    # Plain values only, so it survives a cookie and a JSON round trip.
    def to_h
      { "format" => format, "app" => app, "made_at" => made_at&.iso8601, "schema" => schema,
        "counts" => counts, "skipped" => skipped,
        "first_reading_at" => first_reading_at&.iso8601, "last_reading_at" => last_reading_at&.iso8601,
        "profile" => profile.transform_values { dump(it) }, "home" => home }
    end

    def self.from_h(hash)
      new(format: hash["format"], app: hash["app"], made_at: instant(hash["made_at"]), schema: hash["schema"],
          counts: hash["counts"], skipped: hash["skipped"],
          first_reading_at: instant(hash["first_reading_at"]), last_reading_at: instant(hash["last_reading_at"]),
          profile: load_profile(hash["profile"]), home: hash["home"])
    end

    DATES = %w[date_of_birth diagnosed_on].freeze
    INSTANTS = %w[patterns_seen_at].freeze

    def self.instant(text) = text && Time.iso8601(text)

    def self.load_profile(profile)
      profile.to_h do |key, value|
        value = Date.iso8601(value) if DATES.include?(key) && value
        value = Time.iso8601(value) if INSTANTS.include?(key) && value
        [ key, value ]
      end
    end

    private

    def dump(value)
      case value
      when Date then value.iso8601
      when Time then value.utc.iso8601(6)
      else value
      end
    end
  end
end
