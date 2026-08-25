namespace :dev do
  desc "Fill the database with synthetic days so every screen is developable without Nightscout (DAYS=120)"
  task seed_synthetic: :environment do
    abort "dev:seed_synthetic never runs in production." if Rails.env.production?



    days = (ENV["DAYS"] || 120).to_i
    quiet = ENV["QUIET"].present?

    user = User.sole_user || User.create!(
      name: "Mia Molvik",
      date_of_birth: Date.new(2001, 3, 14),
      diabetes_type: "t1",
      diagnosis_year: 2025,
      units: "mmol",
      low_mgdl: 70.0,
      high_mgdl: 180.0,
      timezone: local_timezone
    )
    Current.user = user
    Tag.seed_library!

    zone = ActiveSupport::TimeZone[user.timezone] || Time.zone
    today = Time.current.in_time_zone(zone).to_date
    dates = ((today - (days - 1))..today).to_a

    seed_basal_profile(zone, dates.first)

    readings = []
    treatments = []
    on_board = []

    dates.each_with_index do |date, i|
      index = date.to_time(:utc).to_i / 86_400
      generated = Diaberry::SyntheticDay.new(date, index: index)
      midnight = zone.parse("#{date.iso8601} 00:00")
      cutoff = date == today ? Time.current : nil

      generated.readings.each do |reading|
        at = midnight + reading.minute.minutes
        next if cutoff && at > cutoff
        readings << {
          measured_at: at,
          value_mgdl: (reading.mmol * Glucose::Units::MGDL_PER_MMOL).round,
          trend: nil,
          source_uid: "seed-r-#{date.iso8601}-#{reading.minute}",
          day: date
        }
      end

      generated.doses.each do |dose|
        at = midnight + dose.minute.minutes
        next if cutoff && at > cutoff
        treatments << {
          occurred_at: at, day: date,
          kind: dose.kind.to_s,
          insulin: dose.units,
          automatic: dose.kind == :smb,
          label: dose.label,
          source_uid: "seed-d-#{date.iso8601}-#{dose.minute}-#{dose.kind}",
          raw: { "eventType" => dose.kind == :smb ? "SMB" : "Meal Bolus", "synthetic" => true }
        }
      end

      generated.meals.each do |meal|
        at = midnight + meal[:minute].minutes
        next if cutoff && at > cutoff
        treatments << {
          occurred_at: at, day: date, kind: "carbs", carbs: meal[:carbs].to_f,
          label: meal[:label], source_uid: "seed-c-#{date.iso8601}-#{meal[:minute]}",
          raw: { "eventType" => "Carb Correction", "synthetic" => true }
        }
      end

      generated.basal.each do |segment|
        at = midnight + segment.minute.minutes
        next if cutoff && at > cutoff
        treatments << {
          occurred_at: at, day: date, kind: "temp_basal",
          rate: segment.rate, duration_min: segment.length.to_f,
          automatic: segment.automatic, label: segment.automatic ? "Automated basal" : "Temp basal",
          source_uid: "seed-b-#{date.iso8601}-#{segment.minute}",
          raw: { "eventType" => "Temp Basal", "synthetic" => true }
        }
      end

      # What a loop would have uploaded while all that was happening
      # (SPEC §5.8). Its own numbers on the real thing; a fixture here.
      generated.on_board.each do |sample|
        at = midnight + sample.minute.minutes
        next if cutoff && at > cutoff
        on_board << {
          sampled_at: at, day: date, iob: sample.iob, basal_iob: sample.basal_iob,
          bolus_iob: sample.bolus_iob, cob: sample.cob, device: "Trio",
          source_uid: "seed-s-#{date.iso8601}-#{sample.minute}"
        }
      end

      if readings.size >= 20_000
        GlucoseReading.import(readings)
        Treatment.import(treatments)
        OnBoardSample.import(on_board)
        readings = []
        treatments = []
        on_board = []
        print "." unless quiet
      end
      print "\r  #{i + 1}/#{days} days generated" if !quiet && (i % 10).zero?
    end

    GlucoseReading.import(readings)
    Treatment.import(treatments)
    OnBoardSample.import(on_board)

    puts "" unless quiet
    dates.each_with_index do |date, i|
      DayStat.recompute(date, user: user)
      print "\r  #{i + 1}/#{days} days aggregated" if !quiet && (i % 10).zero?
    end
    puts "" unless quiet

    # A few tagged days so the diary and the tags-explain section have material.
    tags = Tag.ordered.to_a
    dates.each_with_index do |date, i|
      next unless (i % 9).zero?
      DayTag.find_or_create_by!(tag: tags[(i / 9) % tags.size], day: date)
    end

    unless quiet
      puts "Seeded #{days} days: #{GlucoseReading.count} readings, " \
           "#{Treatment.count} treatments, #{OnBoardSample.count} loop samples, " \
           "#{DayStat.count} day stats."
      puts "Timezone: #{user.timezone}"
      puts ""
      if Account.unclaimed?
        puts "This account has no passkey yet. Open http://localhost:3000 and choose"
        puts "\"Set up a passkey\" — that claims it and signs you in."
      else
        puts "Open http://localhost:3000 and sign in with your passkey."
      end
      puts ""
      puts "To walk the sign-up wizard from scratch instead: bin/rails dev:reset"
    end
  end

  desc "Empty the database so the onboarding wizard is reachable again"
  task reset: :environment do
    abort "dev:reset never runs in production." if Rails.env.production?

    ActiveRecord::Base.transaction do
      [ DayTag, Tag, DayStat, GlucoseReading, Treatment, OnBoardSample,
        BasalProfile, Question, Appointment, Report, Device, Passkey,
        NightscoutConnection, User ].each(&:delete_all)
    end
    ActiveStorage::Attachment.delete_all
    ActiveStorage::Blob.delete_all
    Rails.cache.delete(Nightscout::Backfill::PROGRESS_KEY)

    puts "Cleared. Open http://localhost:3000 to run the sign-up wizard."
  end

  desc "Drop everything a seed or a test run left behind, keeping the account, its passkeys and its Nightscout connection"
  task clear_data: :environment do
    abort "dev:clear_data never runs in production." if Rails.env.production?

    counts = {
      readings: GlucoseReading.count, treatments: Treatment.count,
      on_board: OnBoardSample.count,
      day_stats: DayStat.count, day_tags: DayTag.count,
      questions: Question.count, appointments: Appointment.count, reports: Report.count
    }

    ActiveRecord::Base.transaction do
      [ DayStat, GlucoseReading, Treatment, OnBoardSample, BasalProfile, DayTag,
        Question, Appointment, Report ].each(&:delete_all)
      # The default library, back the way onboarding leaves it.
      Tag.delete_all
      Tag.seed_library!
    end
    Rails.cache.delete(Nightscout::Backfill::PROGRESS_KEY)

    counts.each { |what, n| puts format("  cleared %-13s %d", what, n) }
    puts "  tag library restored: #{Tag.ordered.pluck(:name).join(', ')}"
    puts ""
    puts "Your account, passkeys and Nightscout connection are untouched."
    puts "Press Refresh now in Profile to pull your own readings back in."
  end

  # The wizard reads this from the browser; a seed has to guess. An IANA name
  # is what matters, because it decides where one day ends and the next begins.
  def local_timezone
    return ENV["TZ"] if ENV["TZ"].present? && ActiveSupport::TimeZone[ENV["TZ"]]

    link = File.readlink("/etc/localtime") rescue nil
    if link && (match = link.match(%r{zoneinfo/(?<zone>[A-Za-z]+/[A-Za-z_/-]+)\z}))
      return match[:zone] if ActiveSupport::TimeZone[match[:zone]]
    end

    "UTC"
  end

  def seed_basal_profile(zone, from)
    schedule = [
      { "minutes" => 0,    "rate" => 0.75 },
      { "minutes" => 180,  "rate" => 0.95 },
      { "minutes" => 360,  "rate" => 1.15 },
      { "minutes" => 660,  "rate" => 0.85 },
      { "minutes" => 1020, "rate" => 0.80 },
      { "minutes" => 1320, "rate" => 0.70 }
    ]
    BasalProfile.find_or_create_by!(source_uid: "seed-profile") do |profile|
      profile.starts_at = zone.parse("#{from.iso8601} 00:00") - 1.day
      profile.schedule = schedule
    end
  end
end
