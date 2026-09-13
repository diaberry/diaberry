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

    # v3 spells the same four operators as a suffix on the field name -
    # `date$gte=…` where v1 writes `find[date][$gte]=…` (SPEC §5.15).
    V3_OPERATORS = { "gte" => :since, "gt" => :after, "lte" => :until, "lt" => :before }.freeze

    # v3 names the collections' time fields the same way v1 does, and adds the
    # server-side one every v3 document carries.
    V3_DATE_FIELDS = {
      entries: %w[date dateString sysTime srvModified],
      treatments: %w[created_at date srvModified],
      devicestatus: %w[created_at date srvModified],
      profile: %w[date startDate created_at srvModified]
    }.freeze

    DATE_FIELDS = {
      entries: %w[date dateString sysTime],
      treatments: %w[created_at],
      devicestatus: %w[created_at],
      profile: %w[startDate]
    }.freeze

    # The three fields a client asks about by name, and the columns they live
    # in here: Nightscout's `duration` is our `duration_min`.
    EXISTS_FIELDS = { "carbs" => :carbs, "insulin" => :insulin, "duration" => :duration_min }.freeze

    Parsed = Struct.new(:collection, :count, :skip, :since, :until, :type, :event_type, :exists,
                        :eq_created_at, :eq_date_string, :eq_client_id, :modified_since,
                        keyword_init: true) do
      def readings
        return delta(GlucoseReading) if modified_since

        page GlucoseReading.where(measured_at: since..self.until)
                           .order(measured_at: :desc).limit(count)
      end

      # `event_type` is a single label from v1's `find[eventType]` and a list
      # from v3's `eventType$in`; `where` takes either.
      #
      # Matched against the document's own `eventType` and not against `label`,
      # which on the three adjustment kinds holds a display name instead
      # (SPEC §3.5). `label` is still the fallback, for a row imported before
      # `raw` was kept — on those two it was always the eventType anyway.
      def treatments
        return delta(Treatment) if modified_since

        scope = Treatment.where(occurred_at: since..self.until)
        if event_type.present?
          scope = scope.where(
            "COALESCE(json_extract(raw, '$.eventType'), label) IN (?)", Array(event_type)
          )
        end
        exists.each { scope = scope.where.not(it => nil) }
        page scope.order(occurred_at: :desc).limit(count)
      end

      def devicestatus
        return delta(DeviceStatusDocument) if modified_since

        page DeviceStatusDocument.where(recorded_at: since..self.until)
                                 .order(recorded_at: :desc).limit(count)
      end

      # Profiles are a handful of rows and carry no history worth capping, so
      # the depth rule does not apply to them.
      def profiles
        return delta(BasalProfile.where.not(document: nil)) if modified_since

        BasalProfile.where.not(document: nil).order(starts_at: :desc).limit(count)
      end

      private

      # v3's delta sync asks a different question of the same rows: not "what
      # happened between these two instants" but "what has the **server**
      # touched since my checkpoint" (SPEC §5.16). Strictly after, oldest
      # first, and bounded by the limit rather than by `DEPTH` - the window is
      # the client's own checkpoint, so a five-year table is never scanned.
      #
      # **A page never splits a millisecond.** The client takes its next
      # checkpoint off the page's newest `updated_at` and asks for strictly
      # after it - and SQLite stamps every row of one `upsert_all` with the
      # same millisecond, so a page cut inside such a batch would hand back
      # part of it and a checkpoint past the rest, for good. Found by walking
      # a 1,150-row import at 300 a page: 750 arrived. So a full page is
      # topped up with whatever else shares its last millisecond; a page can
      # run a chunk over the limit, and no row is ever skipped.
      def delta(scope)
        page = scope.where("updated_at > ?", modified_since).order(:updated_at, :id).limit(count).to_a
        return page if page.length < count

        # Not `where(updated_at: last)`: SQLite keeps the column as text with
        # three decimals and Rails binds six, so equality never matches where
        # `>` and `<=` compare digit by digit and do. The same one-millisecond
        # arithmetic the checkpoint uses, exact in Rational.
        #
        # **Still strictly after the checkpoint.** The top-up used to ask only
        # about the millisecond, so where two imports landed inside one
        # - 0.4ms apart is an ordinary gap between two `upsert_all` calls - the
        # second page's window reached back over the first page and handed the
        # client rows it already had. Nothing was lost and everything arrived
        # twice, which is the same sync run twice for ever on a busy uploader.
        # A laptop happened to space its imports 35ms apart and never saw it;
        # CI did, on the first run.
        last = page.last.updated_at
        floor = [ last - Rational(1, 1000), modified_since ].max
        rest_of_the_millisecond = scope.where("updated_at > ? AND updated_at <= ?", floor, last)
                                       .where.not(id: page.map(&:id)).order(:id)
        page + rest_of_the_millisecond.to_a
      end

      # Only v3 has `skip`, and only a positive one changes the query - so a v1
      # request's SQL is exactly what it was before this existed.
      def page(scope) = skip.to_i.positive? ? scope.offset(skip) : scope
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

      # The same questions in v3's spelling (SPEC §5.15). It produces the same
      # `Parsed`, so every collection is read by the code v1 already uses -
      # only the query language differs, and the data does not.
      def parse_v3(params, collection:)
        raw = normalize(params)
        bounds = v3_date_bounds(raw, collection)

        Parsed.new(
          collection: collection,
          count: v3_count(raw["limit"], collection),
          skip: Integer(raw["skip"].to_s, exception: false).to_i.clamp(0, MAX),
          since: [ bounds[:since] || DEPTH.ago, DEPTH.ago ].max,
          until: bounds[:until],
          # `type$in=sgv|mbg` asks for a distinction we do not have: every row
          # in `glucose_readings` is an sgv, so the filter selects all of them.
          type: nil,
          event_type: v3_event_type(raw),
          exists: []
        ).freeze
      end

      # `history/{from}` in v3's spelling: the same rows, paged by when the
      # server last touched them. `from` is epoch milliseconds and `0` is what
      # a client sends on its first connect; anything unreadable is read as
      # the beginning of time rather than failing the request.
      #
      # A delta sync asks for everything it has not seen, so an absent `limit`
      # means a full page rather than the ten a follower app gets - this is the
      # download half of a sync, not a screen showing the last few readings.
      def parse_v3_history(params, collection:, from:)
        raw = normalize(params)
        asked = Integer(raw["limit"].to_s, exception: false)

        Parsed.new(
          collection: collection,
          count: asked&.positive? ? asked.clamp(1, MAX) : MAX,
          skip: 0,
          exists: [],
          modified_since: milliseconds(from)
        ).freeze
      end

      # A checkpoint, back into an instant, **exactly**. `updated_at` is written
      # by SQLite to the millisecond and a client's checkpoint is milliseconds
      # too, so the two have to compare as equal or the newest row comes back
      # on every cycle for ever - and `ms / 1000.0` in floating point lands a
      # hair either side of the stored value depending on the value (SPEC
      # §5.16). A rational divides exactly.
      def milliseconds(value)
        Time.at(Rational(value.to_s[/\A\d+\z/].to_i, 1000)).utc
      end

      private

      def v3_count(value, collection)
        asked = Integer(value.to_s, exception: false)
        return asked.clamp(1, MAX) if asked&.positive?

        DEFAULTS.fetch(collection)
      end

      # `eventType$eq=Note` is one label; `eventType$in=A|B` is a list, which
      # `where` takes as readily as it takes the one.
      def v3_event_type(raw)
        return raw["eventType$eq"].presence if raw["eventType$eq"].present?

        list = raw["eventType$in"].to_s.split("|").map(&:strip).reject(&:blank?)
        list.presence
      end

      def v3_date_bounds(raw, collection)
        out = {}
        V3_DATE_FIELDS.fetch(collection).each do |field|
          V3_OPERATORS.each do |suffix, edge|
            at = time_value(raw["#{field}$#{suffix}"])
            next if at.nil?

            if edge == :since || edge == :after
              out[:since] = [ out[:since], at ].compact.max
            else
              out[:until] = [ out[:until], at ].compact.min
            end
          end
        end
        out
      end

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
