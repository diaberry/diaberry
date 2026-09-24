module Diaberry
  # Rewrites `source_uid` on every row imported before the identity rules were
  # settled (SPEC §5.6).
  #
  # Those rows are keyed on Nightscout's own `_id`. The same document arriving
  # through the write door keys on something the client decided, so during a
  # mode switch the day would hold every reading and every dose twice. This is
  # the one-off that makes the two paths agree, and it is idempotent: a row
  # already carrying the right key is left where it is.
  #
  # Run by the migration, and by `bin/rails diaberry:rekey` if that run died
  # halfway.
  module Rekey
    BATCH = 5_000

    class << self
      def run!(log: nil)
        readings = rekey_readings(log)
        treatments = rekey_treatments(log)
        { readings: readings, treatments: treatments }
      end

      private

      def rekey_readings(log)
        changed = 0
        GlucoseReading.in_batches(of: BATCH) do |batch|
          rows = batch.pluck(:id, :measured_at, :source_uid)
          updates = rows.filter_map do |id, measured_at, uid|
            wanted = "sgv-#{measured_at.to_i}"
            [ id, wanted ] unless uid == wanted
          end
          changed += apply(GlucoseReading, updates) { |ids| ids.min }
          log&.call("readings: #{changed}")
        end
        changed
      end

      def rekey_treatments(log)
        changed = 0
        Treatment.in_batches(of: BATCH) do |batch|
          rows = batch.pluck(:id, :source_uid, :raw)
          updates = rows.filter_map do |id, uid, raw|
            wanted = wanted_treatment_uid(raw)
            [ id, wanted ] if wanted && wanted != uid
          end
          # A treatment re-posted under two Nightscout ids collapses onto one
          # key; the row whose document carries an identifier is the better
          # copy, and failing that the older one.
          changed += apply(Treatment, updates) { |ids| best_treatment(ids) }
          log&.call("treatments: #{changed}")
        end
        changed
      end

      def wanted_treatment_uid(raw)
        document = raw.is_a?(String) ? JSON.parse(raw) : raw
        return nil if document.blank?

        Nightscout::Mapper.treatment(document, zones: Zones::Timeline.single("UTC"))&.fetch(:source_uid)
      rescue JSON::ParserError
        nil
      end

      # One statement per key, so a collision is resolved before the unique
      # index ever sees it.
      def apply(model, updates)
        return 0 if updates.empty?

        model.transaction do
          updates.group_by(&:last).sum do |uid, pairs|
            ids = pairs.map(&:first)
            keeper = yield(ids)
            model.where(id: ids - [ keeper ]).delete_all
            # Anything already sitting on this key from an earlier batch wins;
            # the row we are moving is the duplicate.
            if model.where(source_uid: uid).where.not(id: keeper).exists?
              model.where(id: keeper).delete_all
            else
              model.where(id: keeper).update_all(source_uid: uid)
            end
            1
          end
        end
      end

      def best_treatment(ids)
        rows = Treatment.where(id: ids).pluck(:id, :raw)
        with_identifier = rows.find { |_, raw| identifier?(raw) }
        (with_identifier || rows.min_by(&:first)).first
      end

      def identifier?(raw)
        document = raw.is_a?(String) ? JSON.parse(raw) : raw
        document.is_a?(Hash) && document["identifier"].present?
      rescue JSON::ParserError
        false
      end
    end
  end
end
