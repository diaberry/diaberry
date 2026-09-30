# Five years of what a closed loop writes, for the budgets that need the size of
# a real diary (SPEC §11.3, §12): half a million readings and as many on-board
# samples, and meals, SMBs and temp basals, because a budget only guards what its
# seed exercises.
module FiveYears
  YEARS = 5
  DAYS = YEARS * 365
  PER_DAY = 288

  def seed_five_years
    today = Current.today
    shape = Array.new(PER_DAY) { |i| 100 + (i % 60) * 3 }

    (0...DAYS).each_slice(90) do |slice|
      rows = []
      slice.each do |back|
        date = today - back
        midnight = date.in_time_zone("UTC").beginning_of_day
        shape.each_with_index do |value, i|
          rows << { measured_at: midnight + (i * 5).minutes, value_mgdl: value, trend: nil,
                    source_uid: "e-#{date}-#{i}", day: date }
        end
      end
      GlucoseReading.insert_all(rows)
    end

    seed_five_years_of_treatments
  end

  # A budget only guards what its seed exercises: without meals, SMBs and temp
  # basals the three treatment files would be five headers and this would
  # measure nothing. Roughly what a closed loop writes in a day.
  def seed_five_years_of_treatments
    today = Current.today

    (0...DAYS).each_slice(90) do |slice|
      rows = []
      slice.each do |back|
        date = today - back
        midnight = date.in_time_zone("UTC").beginning_of_day
        add = ->(kind, at, label, **values) do
          rows << { occurred_at: midnight + at, day: date, kind: kind, label: label,
                    insulin: nil, carbs: nil, rate: nil, duration_min: nil, automatic: false,
                    source_uid: "x-#{date}-#{rows.length}" }.merge(values)
        end

        6.times { |i| add.("bolus", (7 + i * 3).hours, "Meal Bolus", insulin: 4.5, carbs: 40.0) }
        add.("carbs", 22.hours, "Carb Correction", carbs: 15.0)
        10.times { |i| add.("smb", (i * 2 + 1).hours + 5.minutes, "SMB", insulin: 0.3, automatic: true) }
        24.times { |i| add.("temp_basal", i.hours + 30.minutes, "Temp Basal", rate: 0.8 + (i % 5) * 0.1, duration_min: 30.0, automatic: true) }
        add.("note", 12.hours, "Walk")
      end
      Treatment.insert_all(rows)
    end
  end

  # What a loop uploads: a sample every five minutes of every day.
  def seed_five_years_of_on_board_samples
    today = Current.today

    (0...DAYS).each_slice(90) do |slice|
      rows = []
      slice.each do |back|
        date = today - back
        midnight = date.in_time_zone("UTC").beginning_of_day
        PER_DAY.times do |i|
          rows << { sampled_at: midnight + (i * 5).minutes, day: date, iob: 1.5, basal_iob: 0.5,
                    bolus_iob: 1.0, cob: 10.0, device: "Trio", source_uid: "s-#{date}-#{i}" }
        end
      end
      OnBoardSample.insert_all(rows)
    end
  end
end
