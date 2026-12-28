namespace :dev do
  desc "Fill the database with synthetic days so every screen is developable without Nightscout (DAYS=120, RESET=1, SCENARIO=night_fix, TRIP=Tokyo:2026-08-12..2026-08-26)"
  task seed_synthetic: :environment do
    abort "dev:seed_synthetic never runs in production." if Rails.env.production?



    days = (ENV["DAYS"] || 120).to_i
    quiet = ENV["QUIET"].present?
    # Which loop app the seeded user runs, which picks the settings tree the
    # Therapy tab sheets (SPEC §8.11.1): AID=loop, AID=androidaps.
    aid_app = ENV["AID"].to_s.downcase.presence_in(User::AID_APPS) || "trio"
    # THERAPY=fresh seeds the first run instead: an unstarted sheet with the
    # rows the app ships no default for still blank (§8.11.6).
    started_therapy = ENV["THERAPY"].to_s.downcase != "fresh"
    # SCENARIO=night_fix plants a change worth finding, so a developer can
    # watch a real verdict land (SPEC §12).
    # RESET=1 clears what the last seed wrote first. Without it the seed upserts
    # on a `source_uid` keyed by the minute, so moving a dose in the generator
    # leaves the old row beside the new one and every rule that looks for "the
    # first dose in the hour" finds the wrong one.
    reset = ENV["RESET"].present?
    scenario_name = ENV["SCENARIO"].to_s.downcase.presence
    scenario = scenario_name && Diaberry::SyntheticDay::SCENARIOS.fetch(scenario_name) do
      abort "SCENARIO must be one of #{Diaberry::SyntheticDay::SCENARIOS.keys.join(', ')}."
    end

    user = User.sole_user || User.create!(
      name: "Mia Molvik",
      date_of_birth: Date.new(2001, 3, 14),
      diagnosed_on: Date.new(2025, 8, 12),
      # Default mode with a claimed credential, so the write door, the loop
      # light and the sharing section are all developable out of the box.
      source_mode: "default",
      aid_app: aid_app,
      setup_finished_at: Time.current,
      units: "mmol",
      low_mgdl: 70.0,
      high_mgdl: 180.0,
      timezone: local_timezone
    )
    Current.user = user
    clear_seeded_data! if reset
    Tag.seed_library!
    seed_default_mode(user, aid_app)
    # TRIP=Tokyo:2026-08-12..2026-08-26 files those days in Tokyo time
    # (SPEC §3.23), so a flight's short and long days are developable. It
    # changes only which clock each generated day is laid out on; it draws
    # nothing from the generator, whose stream is pinned (SPEC §12).
    seed_trip(user, ENV["TRIP"]) if ENV["TRIP"].present?

    zones = Current.zones
    today = Current.today
    dates = ((today - (days - 1))..today).to_a

    seed_basal_profile(zones, dates.first)

    readings = []
    treatments = []
    on_board = []

    dates.each_with_index do |date, i|
      index = date.to_time(:utc).to_i / 86_400
      # `dates` runs oldest first, so `i` is the day's number in the run: what
      # the overnight drift grows with, and what the scenario's change day is
      # counted against.
      generated = Diaberry::SyntheticDay.new(date, index: index, scenario: scenario,
                                             day_number: i)
      # A generated day is 1440 minutes from the moment the date began, and a
      # date lasts what the clock made of it (SPEC §4.4): 1380 minutes the day
      # the clocks spring forward, 17 hours the day of a flight east. What
      # would fall past its end is already the next date, where it would sit
      # under the wrong one; it is dropped rather than filed there. A longer
      # day keeps its extra hours empty, and a date the clock skipped gets
      # nothing.
      midnight, day_end = zones.bounds(date)
      cutoff = date == today ? Time.current : nil
      past_day = ->(at) { at >= day_end || (cutoff && at > cutoff) }

      generated.readings.each do |reading|
        at = midnight + reading.minute.minutes
        next if past_day.(at)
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
        next if past_day.(at)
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
        next if past_day.(at)
        treatments << {
          occurred_at: at, day: date, kind: "carbs", carbs: meal[:carbs].to_f,
          label: meal[:label], source_uid: "seed-c-#{date.iso8601}-#{meal[:minute]}",
          raw: { "eventType" => "Carb Correction", "synthetic" => true }
        }
      end

      # When the loop was told to behave differently (SPEC §8.3.5). A negative
      # minute is a run that began the evening before, so the row lands on the
      # day it actually started — the `day` column is always occurred_at in the
      # user's timezone (SPEC §3.4), and the lane reads yesterday too.
      generated.adjustments.each do |adjustment|
        at = midnight + adjustment.minute.minutes
        next if cutoff && at > cutoff
        treatments << {
          occurred_at: at, day: zones.day_of(at),
          kind: adjustment.kind, label: adjustment.label,
          duration_min: adjustment.duration_min, percentage: adjustment.percentage,
          target_low: adjustment.target_low, target_high: adjustment.target_high,
          timeshift_min: adjustment.timeshift_min, indefinite: adjustment.indefinite,
          source_uid: "seed-a-#{date.iso8601}-#{adjustment.minute}-#{adjustment.kind}",
          raw: adjustment.document.merge("created_at" => at.utc.iso8601(3),
                                         "synthetic" => true)
        }
      end

      # A pump site and a sensor, the two things that get changed by hand
      # (SPEC §3.5). They carry no insulin and no carbs; nothing but the kit
      # rules reads them.
      generated.kit_events.each do |event|
        at = midnight + event.minute.minutes
        next if past_day.(at)
        treatments << {
          occurred_at: at, day: date, kind: event.kind, label: event.label,
          source_uid: "seed-k-#{date.iso8601}-#{event.kind}",
          raw: event.document.merge("created_at" => at.utc.iso8601(3))
        }
      end

      generated.basal.each do |segment|
        at = midnight + segment.minute.minutes
        next if past_day.(at)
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
        next if past_day.(at)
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
      DayStat.recompute(date, user: user, zones: zones)
      print "\r  #{i + 1}/#{days} days aggregated" if !quiet && (i % 10).zero?
    end
    puts "" unless quiet

    # The Therapy tab, with the demo values and a year of timeline behind them
    # (SPEC §8.11, §10.5). Nothing about it comes off the wire: it is a sheet
    # the user keeps by hand, so the seed is the only thing that can fill one.
    sheet = Diaberry::SyntheticTherapy.fill(aid_app, started: started_therapy, today: today)

    # One of every state the section can draw (SPEC §8.4.3): a run in progress,
    # one of each verdict waiting to be read, one stopped and one archived, so
    # every row and the history are developable without waiting a fortnight.
    scenario ? seed_scenario_experiment(today, days) : seed_experiments(today)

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
      puts "Default mode, #{Share.count} shares, #{DeviceStatusDocument.count} status documents."
      puts "Experiments: #{Experiment.kept.running.count} running."
      if scenario
        puts "Scenario: #{scenario_name}, change on day 90 of #{days}; " \
             "run bin/rails runner 'ExperimentVerdictJob.perform_now' for the verdict."
      end
      puts "Therapy: #{user.aid_label} sheet, " \
           "#{sheet.started? ? "started #{sheet.started_on}" : 'not started yet'}, " \
           "#{sheet.entries.count} timeline entries, #{sheet.presets.count} presets."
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

  # The running one sits six days in, so the ring is a real fraction and the
  # meta line has two numbers rather than "Day 1 of 14". The rest carry a
  # verdict already: the arithmetic is the job's, and a seed that had to wait
  # a fortnight for its own data would not be a seed.
  # A method rather than a constant: the browser tests load this file twice,
  # and a constant would warn about being initialized again.
  def seeded_verdicts
    {
      "working" => { text: "pre-bolusing 20 minutes at breakfast", window: "mornings",
                     before: 71.0, since: 84.0, ahead: 99 },
      "flat" => { text: "protein before carbs at lunch", window: "afternoons",
                  before: 76.0, since: 77.1, ahead: 55 },
      "other" => { text: "a later dinner", window: "evenings",
                   before: 78.0, since: 67.0, ahead: 2 },
      # Both ends of the coin toss: one that leans hard and still cannot be
      # proven at this length, and one that is a genuine 50/50.
      "coin_toss" => { text: "lowering my overnight basal", window: "nights",
                       before: 71.0, since: 79.0, ahead: 82, settles: 30 },
      "unclear" => { text: "wearing the sensor on my arm", window: "all",
                     before: 74.0, since: 79.0, reason: "sensor", coverage: 41 }
    }
  end

  # With a scenario, one real run over the change the seed planted: nothing is
  # decided for it, so `ExperimentVerdictJob` produces a verdict from the data
  # rather than from a fixture (SPEC §12).
  def seed_scenario_experiment(today, days)
    return if Experiment.exists?

    Experiment.create!(text: "lowering my overnight basal", window: "nights", days: 30,
                       started_on: today - (days - 1) + 90, source: "manual")
  end

  def seed_experiments(today)
    return if Experiment.exists?

    Experiment.create!(text: "splitting the dinner bolus 60/40",
                       note: "the afternoons were the worst part of the day",
                       window: "evenings", days: 14, started_on: today - 5, source: "manual")

    seeded_verdicts.each_with_index do |(verdict, shape), i|
      seed_decided_experiment(verdict, shape, started_on: today - 20 - (i * 3))
    end

    # One archived and one stopped, a month back, so the history has a row and
    # the "stopped early is not a result" rule has something to leave out.
    seed_decided_experiment("working", seeded_verdicts["working"].merge(
                              text: "a walk after dinner", window: "evenings"),
                            started_on: today - 60, outcome: "archived")
    Experiment.create!(text: "weighing my breakfast carbs", window: "mornings", days: 14,
                       started_on: today - 50, source: "manual",
                       state: "closed", outcome: "stopped")
  end

  def seed_decided_experiment(verdict, shape, started_on:, outcome: nil)
    delta = shape[:since] - shape[:before]
    half = shape[:settles] ? 12.0 : 2.0

    Experiment.create!(
      text: shape[:text], window: shape[:window], days: 14, started_on: started_on,
      source: "manual", state: outcome ? "closed" : "running", outcome: outcome,
      verdict: verdict, decided_on: started_on + 14,
      verdict_data: {
        "verdict" => verdict, "reason" => shape[:reason],
        "before_pct" => shape[:before], "since_pct" => shape[:since],
        "delta" => delta.round(2),
        "ci_low" => (delta - half).round(2), "ci_high" => (delta + half).round(2),
        "ahead_pct" => shape[:ahead], "settles_days" => shape[:settles],
        "before_days" => 14, "since_days" => 14,
        "coverage_before" => shape[:coverage] || 100, "coverage_since" => shape[:coverage] || 100,
        "collided_with" => nil
      })
  end

  # Everything a seed or a test run wrote, and nothing a person did: the
  # account, its passkeys, its Nightscout connection and its Therapy sheet all
  # survive. Experiments and mutes do not — unlike the sheet they are seeded,
  # and a run left over from the last seed sits on top of the new data
  # answering a question about days that are gone.
  def clear_seeded_data!
    ActiveRecord::Base.transaction do
      [ DayStat, GlucoseReading, Treatment, OnBoardSample, BasalProfile, DayTag,
        Question, Appointment, Report, Experiment, PatternMute ].each(&:delete_all)
      # The default library, back the way onboarding leaves it.
      Tag.delete_all
      Tag.seed_library!
    end
  end

  # Years of history for the Time machine (SPEC §8.4.8). Only `day_stats` rows,
  # which is all that screen reads, and only before the first day with real
  # synthetic readings: those days open as empty day pages. It draws from a
  # generator of its own, never from `SyntheticDay`, whose stream is pinned.
  desc "Add years of day totals behind the synthetic days, for the Time machine (YEARS=10)"
  task seed_time_machine: :environment do
    abort "dev:seed_time_machine never runs in production." if Rails.env.production?

    user = User.sole_user or abort "Run bin/rails dev:seed_synthetic first."
    Current.user = user
    years = (ENV["YEARS"] || 10).to_i
    today = Current.today
    before = GlucoseReading.minimum(:day) || today
    rows = time_machine_rows(user, today.years_ago(years) + 5, before, today)

    DayStat.insert_all(rows, unique_by: :day) if rows.any?
    puts "Added #{rows.length} days before #{before}, one total per day and no readings: " \
         "their day pages are empty." unless ENV["QUIET"].present?
  end

  # Slowly better, better in summer than in winter, with three months missing a
  # year and a half back and one month a year back that has three days in it.
  def time_machine_rows(user, from, before, today)
    random = Random.new(2027)
    gap = today.prev_month(19).beginning_of_month
    thin = today.prev_month(12).beginning_of_month

    (from...before).filter_map do |day|
      noise = random.rand(-9.0..9.0)
      lows = random.rand(-1.0..1.0)
      next if day >= gap && day < gap.next_month(3)
      next if day.beginning_of_month == thin && !day.day.between?(10, 12)

      done = (day - from).to_f / [ (today - from).to_i, 1 ].max
      season = -5 * Math.cos(2 * Math::PI * (day.yday - 196) / 365.25)
      target = (52 + 26 * done - season + noise).clamp(20, 97)
      low = (6 - 4.5 * done + lows).clamp(0, 12)
      high = [ 100 - target - low, 0 ].max

      { day: day, readings_count: 288, expected_count: 288, sensor_pct: 100.0,
        pct_vlow: (low * 0.2).round(2), pct_low: (low * 0.8).round(2), pct_target: target.round(2),
        pct_high: (high * 0.75).round(2), pct_vhigh: (high * 0.25).round(2),
        avg_mgdl: (200 - target * 0.8).round(1), sd_mgdl: (70 - target * 0.35).round(1),
        bolus_units: (30 - 8 * done + noise / 4).round(1), basal_units: (20 + season / 5).round(1),
        carbs_g: (190 - 40 * done + noise * 3).round, range_low_mgdl: user.low_mgdl,
        range_high_mgdl: user.high_mgdl }
    end
  end

  # What it empties, and in what order, is `Diaberry::DevReset` — out of this
  # file so a test can hold the list against every model there is. A table it
  # forgets is a table the wizard trips over.
  desc "Empty the database so the onboarding wizard is reachable again"
  task reset: :environment do
    abort "dev:reset never runs in production." if Rails.env.production?

    Diaberry::DevReset.call

    puts "Cleared. Open http://localhost:3000 to run the sign-up wizard."
  end

  # The Therapy sheet is deliberately not in here. It is the one thing in the
  # database nothing can refetch: hand-typed, never synced (SPEC §8.11), and a
  # year of it would go for the sake of tidiness. `dev:reset` empties it along
  # with the account; re-seeding replaces it.
  desc "Drop everything a seed or a test run left behind, keeping the account, its passkeys, its Nightscout connection and its Therapy sheet"
  task clear_data: :environment do
    abort "dev:clear_data never runs in production." if Rails.env.production?

    counts = {
      readings: GlucoseReading.count, treatments: Treatment.count,
      on_board: OnBoardSample.count,
      day_stats: DayStat.count, day_tags: DayTag.count,
      questions: Question.count, appointments: Appointment.count, reports: Report.count,
      experiments: Experiment.count, mutes: PatternMute.count
    }

    clear_seeded_data!
    Rails.cache.delete(Nightscout::Backfill::PROGRESS_KEY)

    counts.each { |what, n| puts format("  cleared %-13s %d", what, n) }
    puts "  tag library restored: #{Tag.ordered.pluck(:name).join(', ')}"
    puts ""
    puts "Your account, passkeys, Nightscout connection and Therapy sheet are untouched."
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

  # What Default mode needs to be worth looking at: a claimed upload password,
  # a working share and one that is still waiting, and a couple of devicestatus
  # documents so the loop light is green rather than red.
  def seed_default_mode(user, aid_app = "trio")
    # Re-runnable: the task is additive, so an account seeded before this
    # existed gets moved over rather than refusing — and AID= moves it again.
    user.update!(source_mode: "default", aid_app: aid_app,
                 setup_finished_at: user.setup_finished_at || Time.current)
    device = User::AID_LABELS.fetch(aid_app)

    credential = UploadCredential.first || UploadCredential.mint!(claimed: true).first
    credential.claim! if credential.pending?
    credential.saw_upload!(device: device)

    if Share.none?
      live, = Share.mint!(name: "Mum", kind: "person")
      live.fetched!
      live.update_columns(first_fetched_at: 12.days.ago, last_fetched_at: 2.minutes.ago)
      Share.mint!(name: "Kitchen display", kind: "device", icon: "display")
    end

    2.times do |i|
      at = Time.current - (i * 5).minutes
      Beacon::RingBuffer.store(
        { "_id" => "seed-ds-#{i}", "device" => device,
          "openaps" => { "iob" => { "iob" => 2.4 - i, "basaliob" => -0.3, "bolusiob" => 2.7 },
                         "suggested" => { "COB" => 18 } },
          "pump" => { "reservoir" => 132.5, "battery" => { "percent" => 74 } } },
        recorded_at: at, device: device
      )
    end
  end

  # "Tokyo:2026-08-12..2026-08-26": arrive at the start of the first date in
  # Tokyo, home at the start of the second in the home zone (SPEC §3.23). The
  # place is an IANA identifier or its last part. Replaces any trips there
  # were, so the seed can be run again with another.
  def seed_trip(user, spec)
    match = spec.match(/\A(?<place>[^:]+):(?<from>\d{4}-\d{2}-\d{2})\.\.(?<to>\d{4}-\d{2}-\d{2})\z/)
    abort "TRIP must look like Tokyo:2026-08-12..2026-08-26." if match.nil?

    wanted = match[:place].strip.tr(" ", "_").downcase
    zone = TZInfo::Timezone.all_identifiers.find { it.downcase == wanted } ||
           TZInfo::Timezone.all_identifiers.find { it.split("/").last.downcase == wanted }
    abort "No time zone is called #{match[:place]}." if zone.nil?

    ZonePeriod.trips.destroy_all
    ZonePeriod.create!(kind: "trip", zone: zone, city: ZonePeriod.city_for(zone),
                       starts_at: ActiveSupport::TimeZone[zone].parse("#{match[:from]} 00:00"),
                       ends_at: ActiveSupport::TimeZone[user.timezone].parse("#{match[:to]} 00:00"))
  end

  def seed_basal_profile(zones, from)
    schedule = [
      { "minutes" => 0,    "rate" => 0.75 },
      { "minutes" => 180,  "rate" => 0.95 },
      { "minutes" => 360,  "rate" => 1.15 },
      { "minutes" => 660,  "rate" => 0.85 },
      { "minutes" => 1020, "rate" => 0.80 },
      { "minutes" => 1320, "rate" => 0.70 }
    ]
    BasalProfile.find_or_create_by!(source_uid: "seed-profile") do |profile|
      profile.starts_at = zones.bounds(from).first - 1.day
      profile.schedule = schedule
    end
  end
end
