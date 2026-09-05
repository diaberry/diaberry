namespace :diaberry do
  desc "Rebuild every day_stats row from the readings and treatments it summarises, " \
       "including the hourly day vector (SPEC §3.7) that rows written before it hold as nil"
  task recompute_all: :environment do
    user = User.sole_user
    abort "There is no account yet." if user.nil?

    days = DayStat.order(:day).pluck(:day)
    puts "Recomputing #{days.length} days…"
    days.each_slice(200) do |batch|
      batch.each { DayStat.recompute(it, user: user) }
      print "."
    end
    puts ""
    puts "Done."
  end

  desc "Read every kind: other treatment again, so adjustments already in the diary become adjustments (SPEC §5.6)"
  task reclassify_adjustments: :environment do
    changed = Diaberry::ReclassifyAdjustments.run!(log: ->(line) { puts line })
    puts "reclassified #{changed} treatments"
    puts "day_stats are untouched: nothing in them reads these kinds."
  end

  desc "Read every kind: other treatment again, so site changes and sensor starts already in the diary become kit events (SPEC §5.6)"
  task reclassify_kit_events: :environment do
    changed = Diaberry::ReclassifyAdjustments.run!(log: ->(line) { puts line },
                                                   kinds: Treatment::KIT_KINDS)
    puts "reclassified #{changed} treatments"
    puts "day_stats are untouched: nothing in them reads these kinds."
  end
end
