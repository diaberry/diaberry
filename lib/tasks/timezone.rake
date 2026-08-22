namespace :diaberry do
  desc "Move the diary to a new timezone: bin/rails 'diaberry:timezone[Europe/Oslo]'"
  task :timezone, [ :zone ] => :environment do |_, args|
    abort "Give the zone: bin/rails 'diaberry:timezone[Europe/Oslo]'" if args[:zone].blank?

    begin
      Diaberry::TimezoneChange.new(args[:zone]).run
    rescue ArgumentError => e
      abort e.message
    end
  end
end
