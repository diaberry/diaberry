module Beacon
  # The mirror image of `Nightscout::Mapper`: it turns Nightscout's documents
  # into our rows, and these turn our rows back into Nightscout's documents
  # (SPEC §5.12).
  #
  # Both doors serve the same shapes, because a follower app cannot tell which
  # one it is talking to and must not have to.
  module Serializers
    # Nightscout writes milliseconds everywhere a time appears in JSON.
    def self.ms(time) = (time.to_f * 1000).round

    def self.iso(time) = time.utc.iso8601(3)
  end
end
