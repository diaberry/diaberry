module Nightscout
  # Nightscout's v1 API is less uniform in the wild than its docs suggest, and
  # two differences decide whether history can be reached at all:
  #
  #   * `/api/v1/entries/sgv.json` is unreliable on some builds — one answers
  #     every request with ten documents whatever `count` asks for — while
  #     `/api/v1/entries.json?find[type]=sgv` returns the whole collection.
  #   * some builds ignore `find[date]` completely and always answer with the
  #     newest documents, which makes walking a window backwards impossible.
  #     The only way to reach history there is one large page, sliced locally.
  #
  # Both are settled up front with a few cheap requests rather than assumed,
  # because assuming is what made a 90-day import land four days of data.
  class Capabilities
    # A window far enough back that a filtering server will answer with either
    # matching documents or none — but never with today's.
    PROBE_BACK = 35.days
    PROBE_SPAN = 7.days
    PROBE_COUNT = 5

    attr_reader :entries_path

    def self.detect(client) = new(client).tap(&:detect)

    # For callers that already know what an instance supports — tests, and any
    # future place that wants to skip the probe.
    def self.assuming(entries_path: Client::ENTRIES_PATH, entry_dates_filtered: true,
                      treatment_dates_filtered: true)
      new(nil).tap do |capabilities|
        capabilities.assume(entries_path: entries_path,
                            entry_dates_filtered: entry_dates_filtered,
                            treatment_dates_filtered: treatment_dates_filtered)
      end
    end

    def initialize(client)
      @client = client
      @entries_path = Client::ENTRIES_PATH
      @entry_dates_filtered = true
      @treatment_dates_filtered = true
    end

    def entry_dates_filtered? = @entry_dates_filtered
    def treatment_dates_filtered? = @treatment_dates_filtered

    def assume(entries_path:, entry_dates_filtered:, treatment_dates_filtered:)
      @entries_path = entries_path
      @entry_dates_filtered = entry_dates_filtered
      @treatment_dates_filtered = treatment_dates_filtered
      self
    end

    def detect
      @entries_path = pick_entries_path
      @client.entries_path = @entries_path

      to = Time.current - PROBE_BACK
      from = to - PROBE_SPAN

      @entry_dates_filtered = filtered?(from, to) do
        @client.entries(from: from, to: to, count: PROBE_COUNT)
      end
      @treatment_dates_filtered = filtered?(from, to) do
        @client.treatments(from: from, to: to, count: PROBE_COUNT)
      end

      self
    rescue Error => e
      Rails.logger.info("Nightscout capability probe inconclusive: #{e.class}")
      self
    end

    def to_h
      { entries_path: @entries_path, entry_dates_filtered: @entry_dates_filtered,
        treatment_dates_filtered: @treatment_dates_filtered }
    end

    private

    # Prefer the general endpoint: on a healthy instance it returns the same
    # documents, and on a broken one it is the only one that returns them all.
    def pick_entries_path
      general = count_from(Client::ENTRIES_PATH)
      return Client::ENTRIES_PATH if general.positive?

      typed = count_from(Client::SGV_ENTRIES_PATH)
      typed.positive? ? Client::SGV_ENTRIES_PATH : Client::ENTRIES_PATH
    end

    def count_from(path)
      @client.entries_path = path
      Array(@client.entries(from: nil, to: nil, count: 2)).length
    rescue Error
      0
    end

    # A document outside the window we asked for means the filter was ignored.
    # No documents at all is not evidence either way, so it counts as filtered.
    def filtered?(from, to)
      documents = Array(yield)
      return true if documents.empty?

      documents.none? do |document|
        at = Mapper.entry_time(document) || Mapper.treatment_time(document)
        at.nil? || at < from || at >= to
      end
    rescue Error
      true
    end
  end
end
