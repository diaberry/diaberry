module Berry
  # What a response body writes through: the gzip stream hands it compressed
  # bytes, it hands them on to the Enumerator Rack is pulling from. The empty
  # string is never passed on, because to a chunked response it would mean the
  # end.
  class Sink
    def initialize(chunks) = @chunks = chunks

    def write(data)
      @chunks << data unless data.empty?
      data.bytesize
    end
  end
end
