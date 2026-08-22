module Nightscout
  # Shared machinery for the two importers: get a date range out of Nightscout
  # by whichever route that instance actually supports, map the documents to
  # rows, upsert them, and remember which days need their aggregate rebuilt.
  class Importer
    PAUSE = 0.2 # deliberately gentle on both servers (SPEC §5.4)
    MAX_PAGES = 40

    # When an instance ignores date filters, one large page is the only way to
    # reach history. Capped so the response stays a few megabytes rather than
    # the whole of a five-year collection: 30k readings is about 104 days at
    # five-minute spacing, comfortably past the 90-day target.
    BULK_ENTRIES = 30_000
    BULK_TREATMENTS = 20_000

    attr_reader :touched_days, :oldest_seen, :readings_imported, :treatments_imported,
                :entries_seen, :treatments_seen, :capabilities

    def initialize(connection, client: nil, user: User.sole_user, capabilities: nil)
      @connection = connection
      @user = user
      @timezone = user&.timezone || "UTC"
      @client = client || Client.new(url: connection.url, secret: connection.api_secret,
                                     auth_kind: connection.auth_kind)
      @capabilities = capabilities || Capabilities.for(connection, @client)
      @client.entries_path = @capabilities.entries_path
      @touched_days = Set.new
      @oldest_seen = nil
      @readings_imported = 0
      @treatments_imported = 0
      @entries_seen = 0
      @treatments_seen = 0
    end

    # Returns how many documents fell inside the window, which is what tells
    # the backfill whether this window had anything at all.
    def import_entries(from:, to:)
      documents =
        if @capabilities.entry_dates_filtered?
          fetch_paged(from: from, to: to) { |cursor| Array(@client.entries(from: from, to: cursor)) }
        else
          slice(bulk_entries, from: from, to: to) { Mapper.entry_time(it) }
        end

      rows = documents.filter_map { Mapper.reading(it, timezone: @timezone) }
      record(rows)
      @readings_imported += GlucoseReading.import(rows)
      documents.length
    end

    def import_treatments(from:, to:)
      documents =
        if @capabilities.treatment_dates_filtered?
          fetch_paged(from: from, to: to) { |cursor| Array(@client.treatments(from: from, to: cursor)) }
        else
          slice(bulk_treatments, from: from, to: to) { Mapper.treatment_time(it) }
        end

      rows = documents.filter_map { Mapper.treatment(it, timezone: @timezone) }
      rows.each { @touched_days << it[:day] }
      @treatments_imported += Treatment.import(rows)
      documents.length
    end

    def import_basal_profiles
      documents = Array(@client.profiles)
      documents.filter_map { Mapper.basal_profile(it) }.each do |attributes|
        BasalProfile.find_or_initialize_by(source_uid: attributes[:source_uid]).update!(attributes)
      end
    rescue Error
      nil
    end

    def recompute_touched_days
      @touched_days.sort.each { DayStat.recompute(it, user: @user) }
      @touched_days.clear
    end

    def auth_kind = @client.auth_kind

    private

    # One large page, fetched once and reused for every window.
    def bulk_entries
      @bulk_entries ||= begin
        documents = Array(@client.entries(from: nil, to: nil, count: BULK_ENTRIES))
        @entries_seen += documents.length
        documents
      end
    end

    def bulk_treatments
      @bulk_treatments ||= begin
        documents = Array(@client.treatments(from: nil, to: nil, count: BULK_TREATMENTS))
        @treatments_seen += documents.length
        documents
      end
    end

    def slice(documents, from:, to:)
      documents.select do |document|
        at = yield(document)
        at && at >= from && at < to
      end
    end

    # Walks a window from its newest end backwards, collecting every page.
    #
    # Deliberately not driven by page length: some instances cap a page below
    # whatever `count` asks for, and treating a short page as "that is
    # everything" would silently drop the rest of the window.
    def fetch_paged(from:, to:)
      collected = []
      cursor = to
      pages = 0

      while pages < MAX_PAGES
        documents = yield(cursor)
        break if documents.blank?

        collected.concat(documents)
        count_seen(documents)

        oldest = documents.filter_map { document_time(it) }.min
        # Reached the start of the window.
        break if oldest.nil? || oldest <= from
        # No progress: the instance is ignoring the upper bound, or the page is
        # one repeated timestamp. Looping would only ask the same question.
        break if oldest >= cursor

        cursor = oldest
        pages += 1
        sleep PAUSE
      end

      collected
    end

    def document_time(document)
      Mapper.entry_time(document) || Mapper.treatment_time(document)
    end

    def count_seen(documents)
      if documents.first&.key?("sgv") || documents.first&.key?("mbg")
        @entries_seen += documents.length
      else
        @treatments_seen += documents.length
      end
    end

    def record(rows)
      rows.each do |row|
        @touched_days << row[:day]
        @oldest_seen = row[:measured_at] if @oldest_seen.nil? || row[:measured_at] < @oldest_seen
      end
    end
  end
end
