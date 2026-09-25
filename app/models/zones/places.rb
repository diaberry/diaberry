module Zones
  # Everything the time zone window can find (SPEC §8.8): every canonical
  # IANA zone by its own last part ("New York"), plus the cities and
  # countries `config/zone_places.yml` adds. A country is filed under the
  # zone it points at and carries the city that names that zone's time.
  #
  # Built once per process: tzinfo's list and a small YAML file.
  module Places
    Place = Data.define(:name, :zone, :sub, :city, :kind)

    REGIONS = {
      "America" => "Americas", "Europe" => "Europe", "Asia" => "Asia", "Africa" => "Africa",
      "Australia" => "Australia", "Pacific" => "Pacific", "Atlantic" => "Atlantic",
      "Indian" => "Indian Ocean", "Antarctica" => "Antarctica", "Arctic" => "Arctic"
    }.freeze

    class << self
      def all = @all ||= build.freeze

      # The name a person picked, kept only if it really is a name for that
      # zone; anything else gets the zone's own. Never stored as typed.
      def city_for(zone, name)
        return nil if ActiveSupport::TimeZone[zone.to_s].nil?
        found = all.find { it.zone == zone && (it.name == name || it.city == name) }
        found ? found.city : ZonePeriod.city_for(zone)
      end

      def region(zone) = REGIONS.fetch(zone.to_s.split("/").first, "")

      private

      def data = YAML.load_file(Rails.root.join("config/zone_places.yml"))

      def build
        extra = data
        places = TZInfo::Timezone.all_data_zone_identifiers
                   .select { it.include?("/") && !it.start_with?("Etc/") }
                   .map { Place.new(name: ZonePeriod.city_for(it), zone: it, sub: region(it), city: nil, kind: :city) }
        extra.fetch("cities").each do |zone, names|
          names.each { places << Place.new(name: it, zone: zone, sub: region(zone), city: nil, kind: :city) }
        end
        extra.fetch("countries").each do |zone, names|
          city = extra.fetch("cities").fetch(zone, []).first || ZonePeriod.city_for(zone)
          names.each { places << Place.new(name: it, zone: zone, sub: "#{city} time", city: city, kind: :country) }
        end
        places.select { ActiveSupport::TimeZone[it.zone] }
              .uniq { [ it.name, it.zone ] }
              .map { it.city ? it : it.with(city: it.name) }
              .sort_by { it.name }
      end
    end
  end
end
