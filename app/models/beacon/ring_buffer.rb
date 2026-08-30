module Beacon
  # The devicestatus ring buffer (SPEC §3.14).
  #
  # Two bounds, not one: two hours covers what any follower app asks for, and
  # six hundred rows covers the case where two of them arrive per loop cycle
  # from two devices at once. Both are enforced on every write, which sounds
  # expensive and is not - they are indexed deletes against a table that never
  # holds more than six hundred rows.
  module RingBuffer
    KEEP = 2.hours
    CAP = 600

    class << self
      def store(document, recorded_at:, device: nil)
        return nil if recorded_at.nil?

        row = DeviceStatusDocument.find_or_initialize_by(source_uid: uid_for(document, recorded_at))
        row.update!(recorded_at: recorded_at, device: device.presence, document: document)
        prune
        row
      end

      def newest_recorded_at = DeviceStatusDocument.maximum(:recorded_at)

      def prune
        DeviceStatusDocument.where(recorded_at: ...KEEP.ago).delete_all

        keep = DeviceStatusDocument.newest_first.limit(CAP).pluck(:id)
        DeviceStatusDocument.where.not(id: keep).delete_all if keep.length == CAP
      end

      private

      def uid_for(document, recorded_at)
        document["_id"].presence || document["identifier"].presence ||
          "ds-#{(recorded_at.to_f * 1000).round}"
      end
    end
  end
end
