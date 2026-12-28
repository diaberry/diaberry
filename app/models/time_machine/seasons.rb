module TimeMachine
  # Which season sits on which side of the snail (SPEC §8.4.8). January is
  # always on the left, so south of the equator only the words change. It
  # follows the home zone: moving house turns them, a trip does not.
  class Seasons
    # Left, top, right, bottom.
    NORTH = %i[winter spring summer autumn].freeze
    SOUTH = %i[summer autumn winter spring].freeze

    # zone.tab lists one current name per place. Browsers still send some of the
    # older ones, and nothing on this system resolves them.
    OLD_SOUTHERN_PREFIXES = %w[Australia/ Brazil/ Chile/].freeze
    OLD_SOUTHERN_NAMES = %w[
      NZ NZ-CHAT America/Argentina/ComodRivadavia America/Buenos_Aires America/Catamarca
      America/Cordoba America/Jujuy America/Mendoza America/Porto_Acre America/Rosario
      Antarctica/South_Pole Asia/Ujung_Pandang Pacific/Enderbury Pacific/Samoa US/Samoa
    ].freeze

    def self.sides(zone) = south?(zone) ? SOUTH : NORTH

    # A zone this cannot place, UTC among them, is taken to be north.
    def self.south?(zone)
      zone = zone.to_s
      southern_places.include?(zone) || OLD_SOUTHERN_NAMES.include?(zone) || zone.start_with?(*OLD_SOUTHERN_PREFIXES)
    end

    # Read from zone.tab by name, not asked of TZInfo::Country: where there is a
    # zone1970.tab (Debian, so the image) TZInfo prefers it, and that file folds
    # places like Africa/Harare into a neighbour across the equator.
    def self.southern_places
      @southern_places ||= begin
        source = TZInfo::DataSource.get
        table = File.join(source.zoneinfo_dir, "zone.tab") if source.respond_to?(:zoneinfo_dir)

        if table && File.file?(table)
          File.foreach(table, encoding: Encoding::UTF_8).filter_map do |line|
            _country, place, name = line.chomp.split("\t")
            name if place&.start_with?("-") && !line.start_with?("#")
          end.to_set
        else
          TZInfo::Country.all.flat_map(&:zone_info).select { it.latitude.negative? }.to_set(&:identifier)
        end
      end
    end
  end
end
