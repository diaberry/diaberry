module Beacon
  # Everything an AID uploads, landing in the tables the Sidecar sync already
  # writes to (SPEC §5.10).
  #
  # One instance per request, and every write inside one transaction: a batch
  # of a hundred entries is one upload as far as the client is concerned, and
  # half of it landing is worse than none of it.
  #
  # What comes back matters as much as what goes in. **Loop treats a POST as
  # failed unless the response is a JSON array of the same length, in the same
  # order, each element carrying a string `_id`** - and re-sends the whole batch
  # on the next cycle when it is not. So every method here echoes the documents
  # it was given, in order, whether or not it had a row to store them in.
  class Intake
    def initialize(user:, credential: nil, now: Time.current)
      @user = user
      @credential = credential
      @now = now
      @timezone = user&.timezone.presence || "UTC"
      @touched_days = Set.new
    end

    # ---- writes --------------------------------------------------------

    def entries(documents)
      rows = []
      echoed = Array.wrap(documents).map do |document|
        document = document.dup
        Nightscout::Mapper.normalize_client_id!(document)
        row = Nightscout::Mapper.reading(document, timezone: @timezone)
        rows << row if row
        echo_entry(document, row)
      end

      store(rows) { GlucoseReading.import(rows) }
      echoed
    end

    def treatments(documents)
      rows = []
      echoed = Array.wrap(documents).map do |document|
        document = document.dup
        stamp_the_arrival(document)
        Nightscout::Mapper.normalize_client_id!(document)
        row = Nightscout::Mapper.treatment(document, timezone: @timezone)
        rows << row if row
        echo_treatment(document, row)
      end

      store(rows) { Treatment.import(rows) }
      echoed
    end

    def devicestatus(documents)
      rows = []
      echoed = Array.wrap(documents).map do |document|
        document = document.dup
        # Trio sends neither, so both are ours to supply - and the `_id` we mint
        # is the key we file it under and the one we hand back.
        document["_id"] = SecureRandom.uuid if document["_id"].blank?
        document["created_at"] = iso(@now) if document["created_at"].blank?

        at = Nightscout::Mapper.devicestatus_time(document)
        row = Nightscout::Mapper.on_board_sample(document, timezone: @timezone)
        rows << row if row
        RingBuffer.store(document, recorded_at: at, device: document["device"])
        @credential&.saw_upload!(device: document["device"])

        document.merge("utcOffset" => 0)
      end

      store(rows) { OnBoardSample.import(rows) }
      echoed
    end

    def profiles(documents)
      Array.wrap(documents).map do |document|
        document = document.dup
        document["_id"] = SecureRandom.uuid if document["_id"].blank?
        document["created_at"] = iso(@now) if document["created_at"].blank?

        derived = Nightscout::Mapper.basal_profile(document)
        BasalProfile.find_or_initialize_by(source_uid: document["_id"]).update!(
          # A profile with no basal array is still a profile: Loop uploads its
          # ratios and targets and leaves the schedule to the pump.
          schedule: derived&.fetch(:schedule) || [],
          starts_at: derived&.fetch(:starts_at) || Nightscout::Mapper.entry_time(document) || @now,
          document: document
        )
        document.merge("utcOffset" => 0)
      end
    end

    # ---- identity ------------------------------------------------------

    # The key a document will be filed under, worked out **before** anything is
    # written and without writing anything (SPEC §5.16).
    #
    # The v3 door answers every create with this string and has to know
    # beforehand whether the row is already here, because a create answered
    # without an identifier is retried by AndroidAPS forever - including for a
    # document that maps to no row at all. The v1 echo hands back the same
    # string, so a document has one identity whichever door it arrived through.
    #
    # `nil` means "nothing to file it under yet": devicestatus and profile are
    # filed under the id they arrive with and one is minted at write time when
    # there is none, so a document carrying neither is new by definition.
    def identifier_for(collection, document)
      document = document.dup

      case collection
      when :entries
        Nightscout::Mapper.normalize_client_id!(document)
        entry_uid(document, Nightscout::Mapper.reading(document, timezone: @timezone))
      when :treatments
        stamp_the_arrival(document)
        Nightscout::Mapper.normalize_client_id!(document)
        row = Nightscout::Mapper.treatment(document, timezone: @timezone)
        row ? row[:source_uid] : document["_id"].presence
      else
        document["_id"].presence || document["identifier"].presence
      end
    end

    # ---- deletes -------------------------------------------------------

    # Never a mass delete: a query we do not recognise removes nothing, because
    # the alternative is a client's unrecognised filter emptying the diary.
    def delete_treatments(query)
      scope = if query.eq_client_id.present?
        Treatment.where("json_extract(raw, '$.id') = ?", query.eq_client_id)
      elsif query.eq_created_at.present?
        Treatment.where(occurred_at: query.eq_created_at)
      end
      return 0 if scope.nil?

      destroy(scope)
    end

    def delete_treatment_by_id(id)
      return 0 if id.blank?
      destroy(Treatment.where(source_uid: id))
    end

    def delete_entry_by_id(id)
      return 0 if id.blank?
      destroy(GlucoseReading.where(source_uid: id))
    end

    def delete_entries(query)
      return 0 if query.eq_date_string.blank?

      destroy(GlucoseReading.where(measured_at: query.eq_date_string))
    end

    # ---- the end of a request ------------------------------------------

    def finish!
      @touched_days.sort.each { DayStat.recompute(it, user: @user) }
      @touched_days.clear
      @credential&.saw_upload!
      # Both sources overlap for a week from here, so nothing falls between
      # them during the handover (SPEC §5.9).
      ModeSwitch.first_upload_arrived!(@user) if @user
    end

    private

    def store(rows)
      return if rows.empty?

      ActiveRecord::Base.transaction { yield }
      rows.each { @touched_days << it[:day] }
    end

    def destroy(scope)
      days = scope.pluck(:day)
      count = scope.delete_all
      days.each { @touched_days << it }
      count
    end

    # Only a treatment carrying **no time at all** is stamped with now. Trio's
    # connect note is one; an AndroidAPS treatment is not - it carries `date`
    # in epoch milliseconds and often no `created_at`, and stamping over that
    # would file every one of them at the moment it was uploaded rather than
    # the moment it happened. `treatment_time` asks the same three fields in
    # the same order the mapper does.
    def stamp_the_arrival(document)
      return if Nightscout::Mapper.treatment_time(document).present?

      document["created_at"] = iso(@now)
    end

    # An entry that maps to no row - an `mbg` fingerstick, a calibration - is
    # still answered for, so the uid rule has to hold whether or not there was
    # somewhere to put it.
    def entry_uid(document, row)
      return row[:source_uid] if row

      at = Nightscout::Mapper.entry_time(document)
      "#{document["type"].presence || "sgv"}-#{at&.to_i}"
    end

    def echo_entry(document, row)
      at = row ? row[:measured_at] : Nightscout::Mapper.entry_time(document)
      out = document.merge("utcOffset" => 0)
      out["_id"] = entry_uid(document, row)
      if at
        out["sysTime"] = iso(at)
        out["dateString"] = iso(at) if document.key?("dateString")
      end
      out
    end

    def echo_treatment(document, row)
      out = document.merge("utcOffset" => 0)
      out["_id"] = row ? row[:source_uid] : document["_id"]
      out["created_at"] = iso(row ? row[:occurred_at] : @now)
      out
    end

    def iso(time) = time.utc.iso8601(3)
  end
end
