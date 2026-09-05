module Diaberry
  # Rows already in the diary that were an adjustment all along (SPEC §5.6).
  #
  # Every temp target, override and profile switch the three AID apps have ever
  # uploaded is sitting in `treatments` as `kind: "other"` with the whole
  # document in `raw` — that is what "kept in raw, ignored by UI" meant before
  # the three kinds existed. This runs the mapper over those rows again and
  # writes back only what it now knows, so a day from last year draws its lane.
  #
  # Deliberately narrow:
  #
  # - only `kind: "other"` rows are read, so nothing that already means
  #   something can be changed into something else;
  # - only the kind and the five adjustment columns are written, never the
  #   time, the key or the document;
  # - `day_stats` need no recompute — nothing in them reads these kinds.
  #
  # Idempotent: a second pass finds nothing left to change. Run by the
  # migration, and by `bin/rails diaberry:reclassify_adjustments` if that run
  # died halfway.
  module ReclassifyAdjustments
    BATCH = 5_000

    # What this is allowed to write. `kind` first because it is the one that
    # decides whether a row is drawn at all.
    FIELDS = %i[kind label percentage target_low target_high timeshift_min
                indefinite duration_min].freeze

    class << self
      # `kinds` is what the mapper is allowed to promote a row into. The kit
      # events (SPEC §5.6) are the same job on the same rows a release later,
      # so they pass their own list rather than growing this one — a run for
      # adjustments must not quietly start rewriting sensor starts, and the
      # reverse.
      def run!(log: nil, kinds: Treatment::ADJUSTMENT_KINDS)
        timezone = Current.user&.timezone.presence || User.sole_user&.timezone.presence || "UTC"
        changed = 0

        Treatment.where(kind: "other").in_batches(of: BATCH) do |batch|
          changed += apply(batch, timezone, kinds)
          log&.call("reclassified #{changed}")
        end
        changed
      end

      private

      def apply(batch, timezone, kinds)
        updates = batch.pluck(:id, :raw).filter_map { |id, raw| wanted(id, raw, timezone, kinds) }
        return 0 if updates.empty?

        Treatment.transaction do
          updates.each { |id, attributes| Treatment.where(id: id).update_all(attributes) }
        end
        updates.length
      end

      # Nil unless the mapper now reads this document as something other than
      # what the row says — which for an ordinary sensor-start note is every
      # time, so the comparison is on the fields and not on the mapper's mood.
      def wanted(id, raw, timezone, kinds)
        document = parse(raw)
        return nil if document.blank?

        row = Nightscout::Mapper.treatment(document, timezone: timezone)
        return nil if row.nil?

        attributes = FIELDS.index_with { row[it] }
        # `indefinite` is NOT NULL, and a kind with no notion of an end time —
        # a site change, a sensor start — leaves it unset. False is what that
        # means, and what `Treatment.import` would have written.
        attributes[:indefinite] = false if attributes[:indefinite].nil?
        # Nothing outside the asked-for kinds is worth rewriting: a row the
        # mapper still reads as `other` is left exactly as it is, keys, times
        # and all.
        return nil unless kinds.include?(attributes[:kind])

        [ id, attributes ]
      end

      def parse(raw)
        raw.is_a?(String) ? JSON.parse(raw) : raw
      rescue JSON::ParserError
        nil
      end
    end
  end
end
