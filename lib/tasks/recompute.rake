namespace :diaberry do
  desc "Rebuild every day_stats row from the readings and treatments it summarises"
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
end
