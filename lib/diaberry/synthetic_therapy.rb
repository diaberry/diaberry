module Diaberry
  # A Therapy sheet worth looking at, without a phone (SPEC §8.11, §10.5).
  #
  # The values and the timeline here are the ones the four design pages demo,
  # so a seeded install and the design export show the same sheet — which is
  # what makes a screenshot comparable to a page.
  #
  # Two rules run through it:
  #
  # - **Glucose is written the way the design writes it, in mmol/L, and stored
  #   canonically.** `mgdl` is the only conversion the seed does (SPEC §4.1).
  # - **Nothing goes through `Therapy::Change.record!`.** That refuses a
  #   non-change and logs nothing before a sheet has started, which is exactly
  #   wrong for a fixture planting a year of history in one pass. Rows are
  #   written directly — and the deltas are *not* among them: `Therapy::Diff`
  #   renders every line from the old and new values, the same as it does for
  #   an entry a real save wrote (SPEC §8.11.7).
  module SyntheticTherapy
    # How far back the origin entry sits. Over a year, so the timeline always
    # holds a year boundary whatever today's date is — 400 days ago is in an
    # earlier calendar year every day of the year, and the year that hangs
    # under a date only when it changes is §8.11.4's fiddliest rendering.
    ORIGIN_DAYS_AGO = 400

    class << self
      # A started sheet carrying the demo values and the demo timeline, or the
      # first-run state when `started:` is false.
      #
      # Rebuilt from nothing each time, so re-running the seed with a
      # different `THERAPY` or `AID` replaces the sheet rather than adding to
      # it. Any other app's sheet is left alone, the way switching app leaves
      # it alone (§8.11.8).
      def fill(app, started: true, today: Current.today)
        Therapy::Sheet.find_by(aid_app: app)&.destroy
        sheet = Therapy::Sheet.create_for(app)
        demo = demo_for(app)
        return sheet if demo.nil? || !started

        write_values(sheet, demo, today)
        write_presets(sheet, demo)
        write_log(sheet, demo, today)
        sheet.update!(started_on: today - ORIGIN_DAYS_AGO)
        # The preset rows went in through `insert_all`, so the settings this
        # object is holding are the ones it loaded before them.
        sheet.reload
      end

      private

      # The user's own rows: everything the demo does not draw faded. The rest
      # of the sheet is the app's shipped defaults, which `Therapy::Seed`
      # already wrote when the sheet was created.
      def write_values(sheet, demo, today)
        dates = demo[:changes].to_h { [ it[:key], today - it[:days_ago] ] }
        settings = sheet.settings.index_by(&:key)

        demo[:values].each do |key, value|
          settings.fetch(key).update!(data: value, state: "own", changed_on: dates[key])
        end
      end

      # The presets are objects the user built, so every row of one is theirs
      # from the start (§8.11.5) — which is what `fill_preset` writes, and all
      # this does is move the values onto the demo's.
      def write_presets(sheet, demo)
        demo[:presets].each_with_index do |spec, index|
          preset = sheet.presets.create!(kind: spec[:kind], name: spec[:name],
                                         position: index)
          Therapy::Seed.fill_preset(preset)
          rows = preset.settings.index_by(&:key)
          spec[:values].each do |id, value|
            rows.fetch(preset.setting_key(id.to_s)).update!(data: value)
          end
        end
      end

      # Oldest first, so the row ids run with the dates: several changes on one
      # day stack newest-first, and newest within a day is highest id.
      def write_log(sheet, demo, today)
        demo[:changes].reverse_each do |change|
          sheet.entries.create!(
            kind: "change", setting_key: change[:key],
            setting_name: sheet.tree.row(change[:key]).name,
            changed_on: today - change[:days_ago],
            old_data: change[:from], new_data: demo[:values].fetch(change[:key]),
            reason: change[:why]
          )
        end

        sheet.entries.create!(kind: "origin", changed_on: today - ORIGIN_DAYS_AGO,
                              setting_name: "You wrote your settings down")
      end

      def demo_for(app)
        case app.to_s
        when "trio"       then trio
        when "loop"       then loop_app
        when "androidaps" then androidaps
        end
      end

      # A display number in mmol/L, out as the whole mg/dL the column holds —
      # the same rounding `Therapy::Input` does, so a seeded value reads back
      # as the number the design shows.
      def mgdl(mmol) = Glucose::Units.to_mgdl(mmol, units: Glucose::Units::MMOL)

      def steps(pairs) = pairs.map { |at, value| { "t" => at, "v" => value } }

      # The three schedules every app's demo shares, and the one segment of
      # each that moved on the way here.
      def basal = steps([ [ "00:00", 0.70 ], [ "06:00", 0.85 ], [ "12:30", 0.80 ],
                          [ "17:00", 0.90 ], [ "21:00", 0.85 ], [ "23:00", 0.75 ] ])

      def basal_before = steps([ [ "00:00", 0.70 ], [ "06:00", 0.90 ], [ "12:30", 0.80 ],
                                 [ "17:00", 0.90 ], [ "21:00", 0.85 ], [ "23:00", 0.80 ] ])

      def isf = steps([ [ "00:00", mgdl(3.2) ], [ "07:00", mgdl(2.8) ],
                        [ "22:30", mgdl(3.6) ] ])

      def carb_ratio = steps([ [ "00:00", 9 ] ])

      def carb_ratio_before = steps([ [ "00:00", 11 ] ])

      def waking_low = "Waking up low too often."
      def timid_smbs = "SMBs too timid after meals."
      def lean_harder = "Letting it lean harder on the same afternoons."
      def fiasp_tail = "Fiasp tail felt longer than six hours."

      # `docs/2.0/sources/seed-main.js.txt`.
      def trio
        {
          values: {
            "devices/pump" => "Omnipod DASH",
            "devices/cgm" => "Dexcom G7 / ONE+",
            "devices/insulintype" => "Fiasp",
            "therapy/targets" => steps([ [ "00:00", mgdl(5.6) ] ]),
            "therapy/basal" => basal,
            "therapy/cr" => carb_ratio,
            "therapy/isf" => isf,
            "therapy/maxbasal" => 2,
            "therapy/bolus" => 10,
            "therapy/iob" => 0,
            "therapy/cob" => 120,
            "therapy/thresh" => mgdl(3.3),
            "algo/asmax" => 1.3,
            "algo/smbalways" => true,
            "algo/uam" => true,
            "algo/smbmin" => 90,
            "algo/disf" => true,
            "algo/dcurve" => "Sigmoid",
            "algo/dia" => 7,
            "features/fpe" => true
          },
          changes: [
            { days_ago: 31, key: "therapy/basal", from: basal_before, why: waking_low },
            { days_ago: 45, key: "algo/smbmin", from: 30, why: timid_smbs },
            { days_ago: 45, key: "algo/asmax", from: 1.2, why: lean_harder },
            { days_ago: 81, key: "therapy/cr", from: carb_ratio_before, why: nil },
            { days_ago: 147, key: "algo/dcurve", from: "Logarithmic",
              why: "Trying sigmoid after the forum thread." },
            { days_ago: 147, key: "algo/disf", from: false, why: nil },
            { days_ago: 175, key: "algo/dia", from: 6, why: fiasp_tail }
          ],
          presets: [
            { kind: "adjustment", name: "Sleep",
              values: { pct: 80, dur: "Indefinite", target: { "on" => true, "val" => mgdl(6.0) },
                        isfcr: true, smb: false, smbmin: 30 } },
            { kind: "adjustment", name: "Cruise",
              values: { pct: 90, dur: "Indefinite", target: { "on" => true, "val" => mgdl(5.6) },
                        isfcr: false, smb: false, smbmin: 45 } },
            { kind: "adjustment", name: "Charging",
              values: { pct: 130, dur: "2 h", target: { "on" => true, "val" => mgdl(5.0) },
                        isfcr: true, smb: false } },
            { kind: "temp_target", name: "Walk",
              values: { tgt: mgdl(8.0), dur: 60 } },
            { kind: "temp_target", name: "Gym",
              values: { tgt: mgdl(9.0), dur: 90 } }
          ]
        }
      end

      # `docs/2.0/sources/seed-loop.js.txt`. `loop` is Kernel's, so the method
      # is not called that.
      def loop_app
        {
          values: {
            "devices/pump" => "Omnipod DASH",
            "devices/cgm" => "Dexcom G7 / ONE+",
            "devices/insulintype" => "Fiasp",
            "therapy/safety" => mgdl(4.4),
            # Loop targets a band per segment, and the demo sets both ends of
            # each to the same number — which reads as one number, not a range.
            "therapy/correction" => steps([ [ "00:00", [ mgdl(5.6), mgdl(5.6) ] ],
                                            [ "07:30", [ mgdl(5.3), mgdl(5.3) ] ],
                                            [ "19:00", [ mgdl(5.8), mgdl(5.8) ] ] ]),
            "therapy/premeal" => [ mgdl(5.0), mgdl(5.0) ],
            "therapy/workout" => [ mgdl(8.3), mgdl(8.3) ],
            "therapy/basal" => basal,
            "therapy/maxbasal" => 2,
            "therapy/maxbolus" => 10,
            "therapy/model" => "Fiasp",
            "therapy/cr" => carb_ratio,
            "therapy/isf" => isf,
            "algo/closed" => true,
            "algo/dosing" => "Automatic Bolus"
          },
          changes: [
            { days_ago: 31, key: "therapy/basal", from: basal_before, why: waking_low },
            { days_ago: 45, key: "algo/dosing", from: "Temp Basal Only",
              why: "Corrections were arriving too slowly on temp basal alone." },
            { days_ago: 81, key: "therapy/cr", from: carb_ratio_before, why: nil },
            { days_ago: 175, key: "therapy/model", from: "Rapid-Acting Adult",
              why: "Fiasp tail felt longer than the adult curve." }
          ],
          presets: [
            { kind: "preset", name: "Sleep",
              values: { pct: 80, tgt: { "on" => true, "val" => mgdl(6.0) },
                        dur: "Indefinite" } },
            { kind: "preset", name: "Cruise",
              values: { pct: 90, tgt: { "on" => true, "val" => mgdl(5.6) },
                        dur: "Indefinite" } },
            { kind: "preset", name: "Charging",
              values: { pct: 130, tgt: { "on" => true, "val" => mgdl(5.0) },
                        dur: "2 h" } }
          ]
        }
      end

      # `docs/2.0/sources/seed-aaps.js.txt`. The three temp targets are the
      # ones AndroidAPS itself ships, which is why the demo sheet starts with
      # them and a fresh one does not.
      def androidaps
        {
          values: {
            "devices/pump" => "Omnipod DASH",
            "devices/cgm" => "Dexcom (BYODA)",
            "devices/insulintype" => "Fiasp",
            "devices/insulin" => "Ultra-Rapid Oref",
            "devices/aps" => "OpenAPS SMB",
            "profile/pname" => "Weekday",
            "profile/dia" => 7,
            "profile/targets" => steps([ [ "00:00", [ mgdl(5.6), mgdl(5.6) ] ] ]),
            "profile/basal" => basal,
            "profile/ic" => carb_ratio,
            "profile/isf" => isf,
            "loop/apsmode" => "Closed",
            "loop/ptype" => "adult",
            "loop/maxbolus" => 10,
            "loop/maxcarbs" => 48,
            "algo/maxbasal" => 2,
            "algo/maxiob" => 7,
            "algo/asmax" => 1.3,
            "algo/smbmin" => 90,
            "algo/dynisf" => true
          },
          changes: [
            { days_ago: 31, key: "profile/basal", from: basal_before, why: waking_low },
            { days_ago: 45, key: "algo/smbmin", from: 30, why: timid_smbs },
            { days_ago: 45, key: "algo/asmax", from: 1.2, why: lean_harder },
            { days_ago: 81, key: "profile/ic", from: carb_ratio_before, why: nil },
            { days_ago: 147, key: "algo/dynisf", from: false,
              why: "Trying dynamic ISF after the forum thread." },
            { days_ago: 175, key: "profile/dia", from: 6, why: fiasp_tail }
          ],
          presets: [
            { kind: "temp_target", name: "Eating Soon",
              values: { tgt: mgdl(5.0), dur: 45 } },
            { kind: "temp_target", name: "Activity",
              values: { tgt: mgdl(7.8), dur: 90 } },
            { kind: "temp_target", name: "Hypo",
              values: { tgt: mgdl(8.9), dur: 60 } }
          ]
        }
      end
    end
  end
end
