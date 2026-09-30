module Berry
  # Writes a .berry: one gzip stream of JSON lines, the header first, then the
  # records in `Berry::RECORDS` order, then a trailer that counts them
  # (SPEC §8.12). Small and hand-written records come first and the three big
  # collections last, so a reader has the account's shape before the bulk.
  #
  # It writes to anything that answers `write`, a file or the body of a
  # response, and never holds more than a batch: five years is about a million
  # and a half rows, so the same memory serves a fortnight and a decade
  # (SPEC §11.3).
  #
  # Values are read through the models, so the encrypted columns leave as the
  # text they are and are sealed again with the keys of whichever server opens
  # the file. Nothing here reads `shares`, credentials or connections: what the
  # file carries is in `RECORDS`, and only that.
  class Writer
    def initialize(user:, io:, now: Time.current)
      @user = user
      @io = io
      @now = now
    end

    # Returns the number of records written, by type.
    def write
      gzip = Zlib::GzipWriter.new(@io)
      # The brand is in the gzip header as well as in the first line, so `file`
      # and `gunzip -l` say what this is. Set before the first byte goes out.
      gzip.orig_name = FILE_NAME
      gzip.comment = BRAND
      gzip.mtime = @now

      counts = RECORDS.to_h { [ it.type, 0 ] }
      emit(gzip, { t: "berry", format: FORMAT, app: "Diaberry #{Diaberry::VERSION}",
                   made_at: @now.utc.iso8601, schema: Berry.schema_version })
      RECORDS.each do |record|
        each_line(record) do |line|
          emit(gzip, line)
          counts[record.type] += 1
        end
      end
      emit(gzip, { t: "end", counts: counts })

      gzip.finish
      counts
    end

    private

    def emit(gzip, line) = gzip.write(JSON.generate(line) << "\n")

    def each_line(record)
      case record.mode
      when :fields then yield row(record, @user)
      when :attachment then avatar { yield it }
      else each_row(record) { yield row(record, it) }
      end
    end

    # Batching walks the cursor columns, so the cursor IS the output order: a
    # scoped .order would be silently discarded by find_each. Machine rows go
    # (day, time, id), riding each table's (day, time) index; the rows a person
    # wrote go by id.
    def each_row(record, &)
      record.model.find_each(batch_size: BATCH, cursor: record.cursor || [ :id ], order: :asc, &)
    end

    def row(record, model)
      record.columns.each_value.with_object({ t: record.type }) do |column, line|
        line[column.name] = dump(model[column.name], column.type)
      end
    end

    # Instants to the microsecond, so a round trip is the same file (SPEC §8.12);
    # dates as dates; everything else as the database holds it. Glucose is
    # mg/dL because that is how it is stored (SPEC §4.1): the file has no
    # display unit.
    def dump(value, type)
      return nil if value.nil?

      case type
      when :time then value.utc.iso8601(6)
      when :date then value.iso8601
      else value
      end
    end

    def avatar
      photo = @user.avatar
      return unless photo.attached?

      yield({ t: "avatar", content_type: photo.content_type, filename: photo.filename.to_s,
              data: [ photo.download ].pack("m0") })
    rescue ActiveStorage::FileNotFoundError
      # A photo whose file is gone from the disk is not a reason to lose the
      # rest of the diary. The count in the trailer says it is not there.
      Rails.logger.warn("Berry: the profile photo's file is missing; leaving it out")
    end
  end
end
