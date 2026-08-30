module Beacon
  module Serializers
    # The whole profile document, as it arrived. Diaberry derives a basal
    # schedule from it for its own charts, but a follower app wants the ratios
    # and the targets too, so the document is stored beside the schedule and
    # served untouched (SPEC §3.6, §5.12).
    module Profile
      class << self
        def document(row) = row.document

        def collection(rows) = rows.map { document(it) }
      end
    end
  end
end
