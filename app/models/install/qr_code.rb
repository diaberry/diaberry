module Install
  # The "add Diaberry to your phone" QR, as inline SVG geometry (SPEC §7.5).
  #
  # Drawn on the server for the same reason the charts are: a QR image service
  # would be an outbound request to somebody else's server carrying the address
  # of this one, and a JS library would need a script the CSP does not allow
  # (SPEC §6.2). What it encodes is only ever this server's own base URL.
  #
  # One `<path>` rather than a rect per module: a version-3 symbol is 841
  # modules, and horizontal runs collapse into a few hundred subpaths that draw
  # identically for a fraction of the markup.
  class QrCode
    # Four modules of clear space on every side. This is not decoration — a
    # scanner needs the quiet zone to find the symbol at all.
    QUIET_ZONE = 4
    # Medium: ~15% of the symbol can be obscured and still read. The URL is
    # short, so the extra correction costs nothing worth counting.
    LEVEL = :m

    attr_reader :url

    def self.for(url) = cache[url] ||= new(url)

    # A handful of QRs at most — one per URL this server is reached by — and
    # each is cheap to build. A process-local memo beats a cache round trip.
    def self.cache = @cache ||= {}

    def initialize(url)
      @url = url
      @modules = RQRCode::QRCode.new(url, level: LEVEL).modules
    end

    # The symbol plus its quiet zone, which is what the viewBox has to cover.
    def size = @modules.length + (QUIET_ZONE * 2)

    def path
      @path ||= @modules.each_with_index.flat_map { |row, y| runs(row, y) }.join(" ")
    end

    private

    # Each unbroken run of dark modules in a row becomes one closed subpath.
    def runs(row, y)
      out = []
      start = nil

      row.each_with_index do |dark, x|
        if dark
          start ||= x
        elsif start
          out << run(start, x - start, y)
          start = nil
        end
      end
      out << run(start, row.length - start, y) if start
      out
    end

    def run(x, length, y)
      "M#{x + QUIET_ZONE} #{y + QUIET_ZONE}h#{length}v1h-#{length}z"
    end
  end
end
