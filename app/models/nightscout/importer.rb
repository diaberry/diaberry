module Nightscout
  # Shared machinery for the two importers: get a date range out of Nightscout
  # by whichever route that instance actually supports, map the documents to
  # rows, upsert them, and remember which days need their aggregate rebuilt.
  class Importer
    PAUSE = 0.2 # deliberately gentle on both servers (SPEC §5.4)
    MAX_PAGES = 40

    # When an instance ignores date filters, a page of the newest documents is
    # the only way to reach history, and how large it has to be is a question
    # about the window being asked for, not about who is asking (SPEC §5.4).
    #
    # A routine sync wants the last day or so, and gets it out of the small
    # page: 1,500 readings is five days at the usual five-minute spacing and
    # still nineteen hours on a one-minute sensor, and 500 treatments is four
    # days at the ~114/day observed live (lib/reference/NIGHTSCOUT-DATA.md §8).
    # Both sit far above any window a scheduled run asks for, overlap included,
    # so the second fetch is the exception rather than the rule.
    #
    # The large page is what a backfill — or a Refresh after a week offline —
    # falls through to. Capped so the response stays a few megabytes rather
    # than the whole of a five-year collection: 30k readings is about 104 days
    # at five-minute spacing, comfortably past the 90-day target.
    SYNC_ENTRIES = 1_500
    SYNC_TREATMENTS = 500
    BULK_ENTRIES = 30_000
    BULK_TREATMENTS = 20_000

    # And a third, smaller first rung for the five-minute poll (SPEC §5.5).
    # Against a filter-ignoring instance the sync page is ~400 KB, which at 288
    # runs a day is over 100 MB of the same documents fetched again. A window
    # reaching back no further than an hour cannot hold more than ~60 readings
    # even on a one-minute sensor, or more than a handful of treatments at the
    # ~114/day observed live (lib/reference/NIGHTSCOUT-DATA.md §8). These leave
    # room to spare and still grow to the large page if the window turns out not
    # to be covered, exactly as the sync-sized rung does.
    FAST_WINDOW = 1.hour
    FAST_ENTRIES = 100
    FAST_TREATMENTS = 60

    # One fetched page and how far back it turned out to reach.
    BulkPage = Struct.new(:documents, :asked, :oldest) do
      # A page covers a window whose start it holds a document older than — or
      # one it came back shorter than asked for, which is the collection saying
      # it has nothing older (lib/reference/NIGHTSCOUT-DATA.md §2, §8). Asking
      # again at a larger size would only be handed the same documents back.
      def reaches?(from)
        documents.length < asked || (oldest.present? && oldest <= from)
      end
    end

    # The loop uploads two devicestatus documents per five-minute cycle and
    # they arrive seconds apart, so a page boundary lands mid-burst often
    # enough to matter. Asking for `$lt oldest` would drop every document
    # sharing that boundary second; asking for `$lt oldest + 1s` re-fetches a
    # handful the unique index absorbs (SPEC §5.8).
    ON_BOARD_OVERLAP = 1.second

    attr_reader :touched_days, :oldest_seen, :readings_imported, :treatments_imported,
                :samples_imported, :entries_seen, :treatments_seen, :samples_seen,
                :capabilities

    # Did the last `import_on_board` fail to get an answer? A 404 is an answer
    # (the collection is switched off); a timeout, a 5xx, a refused secret or
    # an unreadable body is not. The sync reads this to decide whether it may
    # move its on-board mark past the window it just asked for (SPEC §5.5).
    def on_board_failed? = @on_board_failed

    # `retry_pauses:` is for the history import alone (SPEC §5.4): a walk of
    # hundreds of requests cannot afford to be undone by one that failed, and
    # the poll and the sweep, which can, keep asking once.
    def initialize(connection, client: nil, user: User.sole_user, capabilities: nil, retry_pauses: [])
      @connection = connection
      @user = user
      # Which day each row is filed under (SPEC §3.4, §4.4): the whole
      # timeline, once for the run, because a backfill crosses every trip.
      @zones = Zones::Timeline.for(user)
      @client = client || Client.new(url: connection.url, secret: connection.api_secret,
                                     auth_kind: connection.auth_kind, retry_pauses: retry_pauses)
      @capabilities = capabilities || Capabilities.for(connection, @client)
      @client.entries_path = @capabilities.entries_path
      @touched_days = Set.new
      @oldest_seen = nil
      @readings_imported = 0
      @treatments_imported = 0
      @samples_imported = 0
      @entries_seen = 0
      @treatments_seen = 0
      @samples_seen = 0
      @on_board_failed = false
    end

    # Returns how many documents fell inside the window, which is what tells
    # the backfill whether this window had anything at all.
    def import_entries(from:, to:)
      documents =
        if @capabilities.entry_dates_filtered?
          fetch_paged(from: from, to: to) { |cursor| Array(@client.entries(from: from, to: cursor)) }
        else
          slice(bulk_entries(from), from: from, to: to) { Mapper.entry_time(it) }
        end

      rows = documents.filter_map { Mapper.reading(it, zones: @zones) }
      return 0 if account_gone?

      record(rows)
      @readings_imported += GlucoseReading.import(rows)
      documents.length
    end

    def import_treatments(from:, to:)
      documents =
        if @capabilities.treatment_dates_filtered?
          fetch_paged(from: from, to: to) { |cursor| Array(@client.treatments(from: from, to: cursor)) }
        else
          slice(bulk_treatments(from), from: from, to: to) { Mapper.treatment_time(it) }
        end

      rows = documents.filter_map { Mapper.treatment(it, zones: @zones) }
      return 0 if account_gone?

      rows.each { @touched_days << it[:day] }
      @treatments_imported += Treatment.import(rows)
      documents.length
    end

    # What the loop said was on board (SPEC §5.8). Always the paged,
    # date-filtered walk, whatever `Capabilities` concluded about entries and
    # treatments, for three reasons:
    #
    # 1. A page of 1000 devicestatus documents is 3–5 MB, mostly BG forecasts
    #    Diaberry discards. A 28-day bulk pull would be ~60 MB and would trip
    #    Client::MAX_BODY_BYTES.
    # 2. An unfiltered request to cgm-remote-monitor is silently capped at the
    #    last four days, whatever `count` says
    #    (lib/reference/NIGHTSCOUT-DATA.md §9). The `$gte` is what keeps that
    #    from happening.
    # 3. Both servers honour this filter — the only collection where that is
    #    true of both — so there is nothing to probe.
    #
    # Failure is survivable here and does not fail the sync: an instance with
    # the collection disabled answers 404, and an MDI user's has nothing to
    # give. Not cached anywhere either — a poll's window is ~8 documents, which
    # is cheap enough to ask for every five minutes, and a transient error must
    # not switch the feature off for good.
    #
    # Survivable is not the same as forgotten. The loop's IOB and COB are never
    # computed here (AGENTS.md), so a window that was not fetched is a hole
    # nothing else can fill. `on_board_failed?` says whether this call got an
    # answer, and the sync only moves its on-board mark when it did, so the next
    # poll asks again from where the last good answer ended.
    def import_on_board(from:, to:)
      @on_board_failed = false
      documents = fetch_paged(from: from, to: to, overlap: ON_BOARD_OVERLAP,
                              counter: :@samples_seen) { |cursor|
        Array(@client.devicestatus(from: from, to: cursor))
      }
      # Sliced in Ruby as well, so a server that ignored the filter cannot
      # import its newest page into every window of the backfill.
      inside = slice(documents, from: from, to: to) { Mapper.devicestatus_time(it) }

      # The overlap re-fetches the boundary documents on purpose, so the same
      # `_id` can appear twice in one window. Deduped here rather than left to
      # the unique index: two rows with the same key in one upsert statement is
      # a question about the database's conflict handling that nothing needs
      # to ask.
      rows = inside.filter_map { Mapper.on_board_sample(it, zones: @zones) }
                   .uniq { it[:source_uid] }
      return 0 if account_gone?

      @samples_imported += OnBoardSample.import(rows)

      # The ring buffer is fed from both doors, so a Sidecar install can serve
      # a follower the loop's own documents too (SPEC §3.14). Only the recent
      # ones: everything older would be pruned on the next write anyway.
      inside.each do |document|
        at = Mapper.devicestatus_time(document)
        next if at.nil? || at < Beacon::RingBuffer::KEEP.ago

        Beacon::RingBuffer.store(document, recorded_at: at, device: document["device"])
      end

      rows.length
    rescue NotFound => e
      # An answer, if not a useful one: this instance does not serve the
      # collection, so no window of it is ever waiting to be caught up on.
      Rails.logger.info("Nightscout devicestatus unavailable: #{e.message}")
      0
    rescue Error => e
      @on_board_failed = true
      Rails.logger.info("Nightscout devicestatus unavailable: #{e.message}")
      0
    end

    def import_basal_profiles
      Array(@client.profiles).each do |document|
        attributes = Mapper.basal_profile(document)
        next if attributes.nil?
        return nil if account_gone?

        # The whole document beside the schedule: a follower app wants the
        # ratios and the targets, which no basal schedule can be read back into.
        BasalProfile.find_or_initialize_by(source_uid: attributes[:source_uid])
                    .update!(attributes.merge(document: document))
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

    # Asked between the fetch and the write, because the fetch is the part that
    # takes the time: an erase that lands while a window is on the wire must
    # not have that window written into the diary it emptied (SPEC §6.5).
    def account_gone? = Account.gone?(@user)

    # The newest documents of a collection this server will not window, kept
    # for as long as this importer lives and re-fetched larger only when a
    # window reaches back further than the page it already holds. Every window
    # is `slice`d out of it, which is what makes an over-wide page harmless.
    def bulk_entries(from)
      @bulk_entries = grown(@bulk_entries, from, first_rung(from, FAST_ENTRIES, SYNC_ENTRIES),
                            BULK_ENTRIES) do |count|
        documents = Array(@client.entries(from: nil, to: nil, count: count))
        @entries_seen += documents.length
        bulk_page(documents, count) { Mapper.entry_time(it) }
      end
      @bulk_entries.documents
    end

    def bulk_treatments(from)
      @bulk_treatments = grown(@bulk_treatments, from, first_rung(from, FAST_TREATMENTS, SYNC_TREATMENTS),
                               BULK_TREATMENTS) do |count|
        documents = Array(@client.treatments(from: nil, to: nil, count: count))
        @treatments_seen += documents.length
        bulk_page(documents, count) { Mapper.treatment_time(it) }
      end
      @bulk_treatments.documents
    end

    # Nothing fetched yet means the first page; a page that reaches the window
    # is the answer; anything else means the large one, and there is no size
    # after that to try.
    def grown(page, from, small, large)
      page ||= yield(small)
      return page if page.reaches?(from) || page.asked >= large
      yield(large)
    end

    # How big the first page has to be is a question about the window, not
    # about who is asking (SPEC §5.4). A window that starts inside the last
    # hour is the five-minute poll's; anything reaching further back — a
    # backfill window, a sweep, a Refresh after an outage — takes the
    # sync-sized page it always did.
    def first_rung(from, fast, sync)
      from >= FAST_WINDOW.ago ? fast : sync
    end

    # The oldest timestamp in the page, read across all of it rather than off
    # its last document: the order documents arrive in is the server's
    # business, and `fetch_paged` does not trust it either.
    def bulk_page(documents, asked)
      BulkPage.new(documents, asked, documents.filter_map { yield(it) }.min)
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
    # `overlap` widens the next page's upper bound so documents sharing the
    # boundary timestamp with the oldest one on this page are not cut off by
    # `count` — devicestatus needs it, entries and treatments pass 0 and are
    # unaffected.
    #
    # Progress is judged on the oldest document seen, not on the cursor: with
    # an overlap the cursor deliberately sits above it, so comparing the two
    # would read the overlap itself as a stall. A page whose oldest is no older
    # than the last one's means the instance is ignoring the upper bound, or
    # the whole page is one repeated timestamp; either way, asking again would
    # only ask the same question.
    def fetch_paged(from:, to:, overlap: 0, counter: nil)
      collected = []
      cursor = to
      previous_oldest = nil
      pages = 0

      while pages < MAX_PAGES
        documents = yield(cursor)
        break if documents.blank?

        collected.concat(documents)
        count_seen(documents, counter)

        oldest = documents.filter_map { document_time(it) }.min
        # Reached the start of the window.
        break if oldest.nil? || oldest <= from
        break if previous_oldest && oldest >= previous_oldest

        previous_oldest = oldest
        cursor = oldest + overlap
        pages += 1
        sleep PAUSE
      end

      collected
    end

    # The cursor is read straight off the document, so documents Diaberry
    # stores nothing from still move the walk along. `mills` is in the list
    # for devicestatus, which is the one collection that may carry no other
    # timestamp of its own.
    def document_time(document)
      Mapper.entry_time(document) || Mapper.treatment_time(document) ||
        Mapper.devicestatus_time(document)
    end

    # A named counter where the caller knows the collection; otherwise the
    # entries/treatments guess, which is all those two paths ever needed.
    def count_seen(documents, counter = nil)
      if counter
        instance_variable_set(counter, instance_variable_get(counter) + documents.length)
      elsif documents.first&.key?("sgv") || documents.first&.key?("mbg")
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
