module Berry
  # Reads a file that claims to be a .berry, one line at a time, and trusts none
  # of it (SPEC §8.12.1, §8.12.5). It yields `(line number, Hash)` and nothing
  # else: no value is used as a path, a class or a method, and nothing is
  # written anywhere.
  #
  # **It is forgiving about the wrapper and strict about the contents.** The
  # first bytes say what it was handed: gzip, gzip inside gzip, or JSON lines
  # as they are. A proxy, a browser setting or an antivirus on the way can
  # decode a download or wrap it again (T1), and nobody should lose a diary to
  # that. Three layers is not a mistake anyone makes by accident, so it is a
  # refusal. Whether it is a berry at all is the header record's to say, never
  # the name or the wrapper.
  #
  # **Three things are capped, because each is a way to hurt the server:**
  # the file as it arrived, the bytes actually inflated (counted as they come
  # out, across every layer, so a small file that inflates into a flood stops
  # the moment it has gone too far), and the length of a line (read with a
  # limit, so a file with no line breaks cannot fill memory).
  class Reader
    MAX_UPLOAD_BYTES = 512.megabytes
    MAX_INFLATED_BYTES = 4.gigabytes
    MAX_LINE_BYTES = 256.kilobytes
    # The photo is one line of base64. It is normally a few dozen KB, but a
    # machine without libvips keeps the original, which may be 25 MB (`Avatar`),
    # and a file this app wrote must never be refused by this app.
    MAX_AVATAR_LINE_BYTES = Avatar::MAX_UPLOAD_BYTES * 4 / 3 + 4.kilobytes
    MAX_GZIP_LAYERS = 2
    MAX_NESTING = 16
    CHUNK = 64.kilobytes

    GZIP = "\x1f\x8b".b
    AVATAR_LINE = '{"t":"avatar"'.b
    BLANK = /\A[ \t\r]*\z/n

    def initialize(source, max_upload: MAX_UPLOAD_BYTES, max_inflated: MAX_INFLATED_BYTES,
                   max_line: MAX_LINE_BYTES, max_avatar_line: MAX_AVATAR_LINE_BYTES)
      @source = source
      @max_upload = max_upload
      @max_inflated = max_inflated
      @max_line = max_line
      @max_avatar_line = max_avatar_line
    end

    # Yields the line number (counting every line of the file, blank ones too,
    # so a number means the same in a text editor) and the parsed record.
    #
    # `only` names the record types wanted, and a line of any other type is
    # passed over without being parsed: a restore reads the few hundred lines a
    # person wrote first and the million a machine wrote after, and parsing the
    # million to ignore them would double the time. The header and the trailer
    # are always read. A line whose type cannot be told from its first bytes is
    # parsed, never skipped on a guess.
    def each_line(only: nil)
      return enum_for(:each_line, only: only) unless block_given?

      opened do |io|
        number = 0
        each_raw_line(unwrap(io)) do |raw|
          number += 1
          next if BLANK.match?(raw) || unwanted?(raw, only)

          yield number, parse(raw, number)
        end
      end
    rescue Zlib::Error
      # Truncated, corrupt, or not gzip after all: one answer, whatever zlib
      # called it.
      raise Refused.new(:damaged)
    end

    private

    def opened
      if @source.respond_to?(:readpartial)
        io = @source
        io.rewind if io.respond_to?(:rewind)
        too_large! if io.respond_to?(:size) && io.size > @max_upload
        yield io
      else
        File.open(@source, "rb") do |io|
          too_large! if io.size > @max_upload
          yield io
        end
      end
    end

    def too_large! = raise(Refused.new(:too_large))

    TYPE = /\A\{"t":"([a-z_]+)"/n
    ALWAYS = %w[berry end].freeze

    def unwanted?(raw, only)
      return false unless only

      type = TYPE.match(raw)&.[](1)
      !type.nil? && !ALWAYS.include?(type) && !only.include?(type)
    end

    # Peels the gzip layers off, however many there are up to the limit, and
    # meters what comes out of each against one budget.
    def unwrap(io)
      budget = Budget.new(@max_inflated)
      stream = Peek.new(io)
      layers = 0

      while stream.peek(2) == GZIP
        raise Refused.new(:not_a_berry) if (layers += 1) > MAX_GZIP_LAYERS

        stream = Peek.new(Metered.new(Zlib::GzipReader.new(stream), budget))
      end
      stream
    end

    # Lines without a line ever being longer than the cap in memory. Finding the
    # breaks moves an index along the chunk rather than cutting lines off the
    # front of it, which would copy the rest of the chunk once per line.
    def each_raw_line(stream)
      buffer = "".b

      loop do
        begin
          buffer << stream.readpartial(CHUNK)
        rescue EOFError
          yield buffer unless buffer.empty?
          return
        end

        position = 0
        while (newline = buffer.index("\n", position))
          line = buffer.byteslice(position, newline - position)
          position = newline + 1
          too_large! if line.bytesize > cap_for(line)
          yield line
        end

        buffer = buffer.byteslice(position..) || "".b
        too_large! if buffer.bytesize > cap_for(buffer)
      end
    end

    def cap_for(line) = line.start_with?(AVATAR_LINE) ? @max_avatar_line : @max_line

    def parse(raw, number)
      text = raw.force_encoding(Encoding::UTF_8)
      raise Refused.new(refusal_at(number), line: number) unless text.valid_encoding?

      # No create_additions: JSON.parse never builds objects from a "json_class"
      # key (off by default in json 2, removed in json 3, which rejects the keyword).
      parsed = JSON.parse(text, max_nesting: MAX_NESTING, allow_nan: false)
      raise Refused.new(refusal_at(number), line: number) unless parsed.is_a?(Hash)

      parsed
    rescue JSON::ParserError
      raise Refused.new(refusal_at(number), line: number)
    end

    # The first line is the one that says whether this is a berry. Whatever is
    # wrong with it, it is not one; past it, the file claimed to be and broke.
    def refusal_at(number) = number == 1 ? :not_a_berry : :damaged

    # The bytes inflated so far, across every layer.
    class Budget
      def initialize(limit) = @left = limit

      def spend(bytes)
        @left -= bytes
        raise Refused.new(:too_large) if @left.negative?
      end
    end

    # What a GzipReader hands on, counted.
    class Metered
      def initialize(gzip, budget)
        @gzip = gzip
        @budget = budget
      end

      def readpartial(length, *)
        @gzip.readpartial(length).tap { @budget.spend(it.bytesize) }
      end

      # Only ever in bounded pieces: the whole of a stream is what a bomb is.
      def read(length)
        raise ArgumentError, "a bounded read only" unless length.is_a?(Integer)

        @gzip.read(length)&.tap { @budget.spend(it.bytesize) }
      end
    end

    # A stream that can be looked at before it is read. The first two bytes
    # decide whether another gzip layer is inside, and nothing can be put back
    # on a stream that was already inflated.
    class Peek
      def initialize(io)
        @io = io
        @buffer = "".b
      end

      def peek(length)
        while @buffer.bytesize < length
          @buffer << @io.readpartial(length - @buffer.bytesize)
        end
        @buffer.byteslice(0, length)
      rescue EOFError
        @buffer.dup
      end

      def readpartial(length, *)
        return @io.readpartial(length) if @buffer.empty?

        @buffer.byteslice(0, length).tap { @buffer = @buffer.byteslice(length..) || "".b }
      end

      def read(length)
        raise ArgumentError, "a bounded read only" unless length.is_a?(Integer)

        data = "".b
        while data.bytesize < length
          begin
            data << readpartial(length - data.bytesize)
          rescue EOFError
            break
          end
        end
        data.empty? && length.positive? ? nil : data
      end
    end
  end
end
