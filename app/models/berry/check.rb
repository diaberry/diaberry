module Berry
  # One pass over a file, writing nothing, to say what is in it or why it cannot
  # be taken in (SPEC §8.12.5). Everything that can be refused is refused here,
  # because a restore writes in chunks that cannot be rolled back as a whole
  # (T2): by the time rows are going in, the file must already be known to hold
  # nothing the database would turn away.
  #
  # What it holds the file to:
  #
  # - **The header first,** with a format number this Diaberry knows. A newer
  #   one is refused plainly, an older one always opens (B14).
  # - **Every record of a type it knows,** with each field cast to its type, in
  #   the values the database's `CHECK` constraints allow, and with no `NULL`
  #   where the table forbids one. A field it does not know is ignored; one the
  #   file leaves out takes the column's default. A record of a type it does not
  #   know is skipped and counted: **this is why a hand-edited file that adds a
  #   follower link, a credential or a connection creates none** (T18), there
  #   being no type for them.
  # - **The profile, once,** and at most one photo: a file without the profile
  #   is not a whole file.
  # - **What a table that is written again whole insists on:** no two rows with
  #   one id or one unique key, and no row pointing at a record that is not
  #   there.
  # - **The trailer last,** and its counts equal to what was read. gzip's own
  #   checksum catches a file cut short; the counts catch one that inflates
  #   fine but is missing records.
  #
  # An error names a record type and a line number and never a value (T13).
  class Check
    def self.call(source, now: Time.current, **limits) = new(source, now: now, **limits).call

    def initialize(source, now: Time.current, **limits)
      @reader = Reader.new(source, **limits)
      @now = now
      @counts = RECORDS.to_h { [ it.type, 0 ] }
      @skipped = 0
      @ids = Hash.new { |hash, type| hash[type] = Set.new }
      @keys = Hash.new { |hash, key| hash[key] = Set.new }
      @references = []
      @profile = nil
      @home = nil
      @first_reading_at = @last_reading_at = nil
    end

    def call
      @reader.each_line { |number, line| take(number, line) }

      raise Refused.new(:not_a_berry) unless @header
      raise Refused.new(:damaged) unless @trailer
      raise Refused.new(:damaged, type: "profile") if @counts["profile"].zero?

      settle_references
      summary
    end

    private

    def take(number, line)
      return header(number, line) if @header.nil?
      raise Refused.new(:damaged, line: number) if @trailer # nothing follows the end

      type = line["t"]
      raise Refused.new(:damaged, line: number) unless type.is_a?(String)

      case type
      when "berry" then raise Refused.new(:damaged, line: number)
      when "end" then trailer(number, line)
      else
        record = BY_TYPE[type]
        record ? known(record, number, line) : @skipped += 1
      end
    end

    def header(number, line)
      raise Refused.new(:not_a_berry, line: number) unless line["t"] == "berry"

      format = line["format"]
      raise Refused.new(:not_a_berry, line: number) unless format.is_a?(Integer) && format >= 1
      raise Refused.new(:newer, line: number) if format > FORMAT

      @header = { format: format, app: short(line["app"]), made_at: instant(line["made_at"]),
                  schema: line["schema"].then { it if it.is_a?(Integer) } }
    end

    def known(record, number, line)
      @counts[record.type] += 1
      raise Refused.new(:invalid, type: record.type, line: number) if record.single? && @counts[record.type] > 1

      attributes = record.coerce(line, now: @now)
      meaning(record, attributes)
      remember(record, attributes, number)
    rescue Refused => refused
      raise refused.at(type: record.type, line: number)
    end

    # The sense of a record, beyond the type of each field: what the model
    # would refuse to save, for the ones that are not a matter of the database.
    def meaning(record, attributes)
      case record.type
      when "profile" then profile(attributes)
      when "avatar" then avatar(attributes)
      when "zone_period" then zone_period(attributes)
      end
    end

    # The account's own rules, asked of the model without saving it: a name,
    # a range that makes sense, a date of birth that is not in the future. The
    # validations it would ask the database about are not among them.
    def profile(attributes)
      user = User.new(attributes)
      user.valid?
      wrong = user.errors.attribute_names & attributes.keys.map(&:to_sym)
      raise Refused.new(:invalid, detail: wrong.first) if wrong.any?
      raise Refused.new(:invalid, detail: :timezone) if ActiveSupport::TimeZone[attributes[:timezone]].nil?

      @profile = attributes.transform_keys(&:to_s)
    end

    # The photo is a line of base64 that a model will be asked to attach. It is
    # looked at, not decoded: a 25 MB original would be decoded twice over.
    def avatar(attributes)
      data = attributes[:data]
      sound = (data.bytesize % 4).zero? && data.match?(%r{\A[A-Za-z0-9+/]*={0,2}\z}) &&
              data.bytesize <= Avatar::MAX_UPLOAD_BYTES * 4 / 3 + 4
      raise Refused.new(:invalid, detail: :data) unless sound
      raise Refused.new(:invalid, detail: :content_type) unless Avatar.acceptable_type?(attributes[:content_type])
    end

    # What `ZonePeriod` validates that needs no other row: a real zone, a
    # minute that is a minute, and a trip with both its ends in order.
    def zone_period(attributes)
      raise Refused.new(:invalid, detail: :zone) if ActiveSupport::TimeZone[attributes[:zone]].nil?

      minutes = attributes.values_at(:start_minute, :end_minute).compact
      raise Refused.new(:invalid, detail: :start_minute) unless minutes.all? { (0...Clock::DAY).cover?(it) }

      if attributes[:kind] == "trip"
        arrival, back = attributes.values_at(:starts_at, :ends_at)
        raise Refused.new(:invalid, detail: :ends_at) unless arrival && back && back > arrival
      elsif attributes[:kind] == "home"
        # The current home is the latest one, the first having no start
        # (`ZonePeriod.follow_home!` counts it as the beginning of time).
        home = attributes.slice(:zone, :city, :starts_at)
        @home = home if @home.nil? || (home[:starts_at] || Time.at(0)) >= (@home[:starts_at] || Time.at(0))
      end
    end

    def remember(record, attributes, number)
      if record.authored?
        raise Refused.new(:invalid, detail: :id) unless @ids[record.type].add?(attributes[:id])

        record.unique.each do |columns|
          key = columns.map { attributes[it].then { |value| value.is_a?(String) ? value.downcase : value } }
          raise Refused.new(:invalid, detail: columns.first) unless @keys[[ record.type, columns ]].add?(key)
        end
        record.references.each do |column, target|
          @references << [ number, record.type, column, target, attributes[column] ] unless attributes[column].nil?
        end
      elsif record.type == "reading"
        at = attributes[:measured_at]
        @first_reading_at = at if @first_reading_at.nil? || at < @first_reading_at
        @last_reading_at = at if @last_reading_at.nil? || at > @last_reading_at
      end
    end

    # A reference can point forward as well as back, so they are settled when
    # everything has been read.
    def settle_references
      @references.each do |number, type, column, target, id|
        raise Refused.new(:invalid, type: type, line: number, detail: column) unless @ids[target].include?(id)
      end
    end

    def trailer(number, line)
      declared = line["counts"]
      raise Refused.new(:damaged, line: number) unless declared.is_a?(Hash)

      @trailer = true
      declared.each_value { raise Refused.new(:damaged, line: number) unless it.is_a?(Integer) && it >= 0 }
      @counts.each do |type, read|
        raise Refused.new(:damaged, type: type, line: number) unless declared.fetch(type, 0) == read
      end
    end

    def summary
      Summary.new(**@header, counts: @counts, skipped: @skipped,
                  first_reading_at: @first_reading_at, last_reading_at: @last_reading_at,
                  profile: @profile || {}, home: @home&.slice(:zone, :city)&.transform_keys(&:to_s))
    end

    # The header's words, for showing and never for acting on: a short string
    # or nothing.
    def short(text) = text.is_a?(String) && text.valid_encoding? ? text.truncate(40) : nil

    def instant(text)
      Time.iso8601(text).utc if text.is_a?(String) && Column::TIME.match?(text)
    rescue ArgumentError
      nil
    end
  end
end
