module Beacon
  module Serializers
    # The loop's own status document, handed back exactly as it arrived
    # (SPEC §5.12). It already carries its `_id`, its `created_at` and its
    # `device`, and its interesting half - the prediction curves, the reasons
    # the loop gives for what it did - is shaped by the AID, not by us.
    module Devicestatus
      class << self
        def document(row) = row.document

        def collection(rows) = rows.map { document(it) }
      end
    end
  end
end
