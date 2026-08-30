# What a client is allowed to ask the two doors for (SPEC §5.11).
#
# Nightscout's query surface is most of MongoDB, and reproducing it is out of
# scope by decision. This understands exactly what Trio, Loop and the tested
# follower apps actually send, and **ignores everything else rather than
# erroring**: a client that asks a question we do not answer gets the rows it
# would have got without the question, which is what Nightscout does with a
# filter it cannot honour anyway.
module Beacon
  module Query
    DEFAULTS = { entries: 10, treatments: 100, devicestatus: 10, profile: 10 }.freeze
    MAX = 1000

    # Nothing older than a week is ever served, whatever is asked for. A
    # follower app shows the last few hours; the ring buffer holds two; and an
    # unbounded query against five years of readings is the one request that
    # could take this server down (SPEC §11.2).
    DEPTH = 7.days

    # Nightscout's own quirk: a treatments query carrying any filter gets a
    # thousand rows rather than a hundred, because the filter is assumed to be
    # what bounds it.
    TREATMENTS_WITH_FIND = 1000

    OPERATORS = { "$gte" => :since, "$gt" => :after, "$lte" => :until, "$lt" => :before }.freeze

    DATE_FIELDS = {
      entries: %w[date dateString sysTime],
      treatments: %w[created_at],
      devicestatus: %w[created_at],
      profile: %w[startDate]
    }.freeze

    # The three fields a client asks about by name, and the columns they live
    # in here: Nightscout's `duration` is our `duration_min`.
    EXISTS_FIELDS = { "carbs" => :carbs, "insulin" => :insulin, "duration" => :duration_min }.freeze

    Parsed = Struct.new(:collection, :count, :since, :until, :type, :event_type, :exists,
                        :eq_created_at, :eq_date_string, :eq_client_id, keyword_init: true) do
      def readings
        GlucoseReading.where(measured_at: since..self.until)
                      .order(measured_at: :desc).limit(count)
      end

      def treatments
        scope = Treatment.where(occurred_at: since..self.until)
        scope = scope.where(label: event_type) if event_type.present?
        exists.each { scope = scope.where.not(it => nil) }
        scope.order(occurred_at: :desc).limit(count)
      end

      def devicestatus
        DeviceStatusDocument.where(recorded_at: since..self.until)
                            .order(recorded_at: :desc).limit(count)
      end

      # Profiles are a handful of rows and carry no history worth capping, so
      # the depth rule does not apply to them.
      def profiles
        BasalProfile.where.not(document: nil).order(starts_at: :desc).limit(count)
      end
    end

    class << self
      def parse(params, collection:)
        raw = normalize(params)
        find = raw["find"].is_a?(Hash) ? raw["find"] : {}
        bounds = date_bounds(find, collection)

        Parsed.new(
          collection: collection,
          count: count_for(raw["count"], collection, find),
          since: [ bounds[:since] || DEPTH.ago, DEPTH.ago ].max,
          until: bounds[:until],
          type: find["type"].presence,
          event_type: find["eventType"].presence,
          exists: exists_fields(find),
          eq_created_at: deep_eq(find, "created_at") { time_value(it) },
          eq_date_string: deep_eq(find, "dateString") { time_value(it) },
          eq_client_id: deep_eq(find, "id") { it }
        ).freeze
      end

      private

      def normalize(params)
        hash = params.respond_to?(:to_unsafe_h) ? params.to_unsafe_h : params
        hash.to_h.deep_stringify_keys
      end

      def count_for(value, collection, find)
        asked = Integer(value.to_s, exception: false)
        return asked.clamp(1, MAX) if asked&.positive?

        return TREATMENTS_WITH_FIND if collection == :treatments && find.present?
        DEFAULTS.fetch(collection)
      end

      def date_bounds(find, collection)
        out = {}
        DATE_FIELDS.fetch(collection).each do |field|
          operators = find[field]
          next unless operators.is_a?(Hash)

          operators.each do |operator, value|
            edge = OPERATORS[operator]
            next if edge.nil?

            at = time_value(value)
            next if at.nil?

            # $gt and $gte, $lt and $lte differ by a second at most, and no
            # client depends on the difference; the wider bound is the safe one.
            if edge == :since || edge == :after
              out[:since] = [ out[:since], at ].compact.max
            else
              out[:until] = [ out[:until], at ].compact.min
            end
          end
        end
        out
      end

      def exists_fields(find)
        EXISTS_FIELDS.filter_map do |field, column|
          operators = find[field]
          column if operators.is_a?(Hash) && operators["$exists"].to_s == "true"
        end
      end

      # Trio wraps its entries delete in `find[$or][0][id][$eq]` and
      # `find[$or][1][dateString][$eq]`, so a match can be one level down.
      def deep_eq(find, field, &block)
        candidates = [ find ] + Array(find["$or"].is_a?(Hash) ? find["$or"].values : find["$or"])
        candidates.each do |scope|
          next unless scope.is_a?(Hash)

          operators = scope[field]
          value = operators.is_a?(Hash) ? operators["$eq"] : nil
          next if value.blank?

          found = block.call(value)
          return found if found.present?
        end
        nil
      end

      # An all-digits string is epoch milliseconds; anything else is ISO 8601,
      # with a `+` that arrived as a space put back. Unparseable means the
      # filter is ignored, never that the request fails.
      def time_value(value)
        text = value.to_s.strip
        return nil if text.blank?
        return Time.at(text.to_i / 1000.0).utc if text.match?(/\A\d+\z/)

        Time.iso8601(text.sub(/ (\d{2}:\d{2})\z/, '+\1'))
      rescue ArgumentError
        nil
      end
    end
  end
end
