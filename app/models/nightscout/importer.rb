module Nightscout
  # Shared machinery for the two importers: page a date range, map documents to
  # rows, upsert them, and remember which days need their aggregate rebuilt.
  class Importer
    PAUSE = 0.2 # deliberately gentle on both servers (PLAN §5.4)
    MAX_PAGES = 40

    attr_reader :touched_days, :oldest_seen, :readings_imported, :treatments_imported

    def initialize(connection, client: nil, user: User.sole_user)
      @connection = connection
      @user = user
      @timezone = user&.timezone || "UTC"
      @client = client || Client.new(url: connection.url, secret: connection.api_secret,
                                     auth_kind: connection.auth_kind)
      @touched_days = Set.new
      @oldest_seen = nil
      @readings_imported = 0
      @treatments_imported = 0
    end

    # Entries come back newest-first, so paging means walking the upper bound
    # backwards until a page is not full.
    def import_entries(from:, to:)
      cursor = to
      pages = 0

      while pages < MAX_PAGES
        documents = @client.entries(from: from, to: cursor)
        break if documents.blank?

        rows = documents.filter_map { Mapper.reading(it, timezone: @timezone) }
        record(rows)
        @readings_imported += GlucoseReading.import(rows)

        break if documents.length < Client::PAGE_SIZE
        oldest = rows.map { it[:measured_at] }.min
        break if oldest.nil? || oldest <= from
        cursor = oldest
        pages += 1
        sleep PAUSE
      end

      @readings_imported
    end

    def import_treatments(from:, to:)
      cursor = to
      pages = 0

      while pages < MAX_PAGES
        documents = @client.treatments(from: from, to: cursor)
        break if documents.blank?

        rows = documents.filter_map { Mapper.treatment(it, timezone: @timezone) }
        rows.each { @touched_days << it[:day] }
        @treatments_imported += Treatment.import(rows)

        break if documents.length < Client::PAGE_SIZE
        oldest = rows.map { it[:occurred_at] }.min
        break if oldest.nil? || oldest <= from
        cursor = oldest
        pages += 1
        sleep PAUSE
      end

      @treatments_imported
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

    def record(rows)
      rows.each do |row|
        @touched_days << row[:day]
        @oldest_seen = row[:measured_at] if @oldest_seen.nil? || row[:measured_at] < @oldest_seen
      end
    end
  end
end
