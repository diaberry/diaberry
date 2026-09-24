namespace :zones do
  desc "Dry run: would any row or day aggregate move under the time zone timeline? Writes nothing"
  task verify: :environment do
    user = User.sole_user
    abort "There is no account yet." if user.nil?

    zones = Zones::Timeline.for(user)
    puts "Timeline: #{zones.stretches.map { "#{it.city} (#{it.kind})" }.join(' → ')}, " \
         "#{zones.holds.length} held stretches"

    result = Zones::Verify.new(user: user, zones: zones).run
    result.rows.each { |table, count| puts format("  %-20s %d rows would move", table, count) }
    puts format("  %-20s %d rows would change", "day_stats", result.stats)
    puts format("  %-20s %d days with rows and no aggregate", "", result.missing) if result.missing.positive?
    puts format("  %-20s %d rows wait for a range recompute, not checked", "", result.stale) if result.stale.positive?
    result.examples.each { puts "    #{it}" }

    if result.clean?
      puts "0 rows would move."
    else
      abort "Some rows are filed under a day the timeline disagrees with. Nothing was written."
    end
  end
end
