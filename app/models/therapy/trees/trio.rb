module Therapy
  module Trees
    # Trio's settings, read from `nightscout/Trio` @ `dev` on 2026-09-02:
    # the hierarchy and the labels from `Modules/Settings/SettingItems.swift`
    # (the app's own settings-search index, so the names are verbatim as its UI
    # shows them), the shipped defaults from `Models/TrioSettings.swift` and
    # `Models/Preferences.swift`. Written up in `docs/2.0/trio-settings-tree.md`.
    #
    # Bounds and steps are Trio's own pickers (`Models/DecimalPickerSettings.swift`,
    # read again on 2026-09-30), so a value the phone can hold is a value the
    # sheet can hold. Trio stores its ratios as fractions and its pickers show
    # them times a hundred: those rows say `scale: 100`, keep the phone's number
    # in the database and speak in per cent on screen.
    #
    # Five sections. Deliberately out of scope: Notifications, User Interface,
    # Services, watches, Shortcuts, Bolus Calculator, and the Glucose Units row
    # — none of them shape glucose outcomes, and the sheet is in the user's own
    # unit throughout, so a units row would only repeat a Profile setting.
    #
    # Device lists are trimmed to what a person might actually own. Omnipod 5
    # has no driver in stock Trio as of the read, and is in the list anyway:
    # the sheet records what the user owns, not what the app supports.
    Trio = Tree.define(:trio, title: "Trio") do
      section :devices, "Devices" do
        group do
          # Class one, all three: a device is not something an app can default.
          enum :pump, "Insulin Pump",
               options: [ "Omnipod DASH", "Omnipod 5", "Dana-i / DanaRS", "Medtrum Nano",
                          "Medtronic 515/715", "Medtronic 522/722", "Medtronic 523/723",
                          "Medtronic 554/754" ]
          enum :cgm, "CGM",
               options: [ "Dexcom G7 / ONE+", "Dexcom G6 / ONE / G5", "Libre 3 / 3+",
                          "Libre 1/2 via transmitter", "Eversense", "Medtronic Enlite" ]
          # Trio asks during pod setup and the algorithm ignores it — dosing
          # follows the insulin curve, the peak and the DIA under Additionals.
          # The sheet records what is actually being injected.
          enum :insulintype, "Insulin type",
               options: %w[Novolog Humalog Apidra Fiasp Lyumjev]
          bool :smooth, "Smooth Glucose Value", default: false
        end
      end

      section :therapy, "Therapy" do
        # The four schedules. Only the *from* time is entered: a segment runs
        # until the next one starts, the first begins at 00:00 and the last
        # runs to midnight, so the day is always covered with no gaps.
        group do
          sched :targets, "Glucose Targets", unit: "@g", min: 54, max: 216
          sched :basal, "Basal Rates", unit: "U/h", dec: 2, step: 0.05, min: 0, max: 5
          sched :cr, "Carb Ratios", unit: "g/U", dec: 0, step: 0.5, min: 1, max: 40
          sched :isf, "Insulin Sensitivities", unit: "@g/U", min: 9, max: 216
        end

        # Trio's own step, and every one of them class one: the delivery limits
        # get their own onboarding step, and Max IOB ships at 0 — which
        # delivers no SMBs at all, so it forces a real decision rather than
        # standing as a default.
        group "Units and Limits" do
          num :maxbasal, "Maximum Basal Rate", unit: "U/h", dec: 1, step: 0.5, min: 0.5, max: 30
          num :bolus, "Maximum Bolus", unit: "U", dec: 1, step: 0.5, min: 0.5, max: 30
          num :iob, "Max IOB", unit: "U", dec: 0, step: 1, min: 0, max: 30
          num :cob, "Max COB", unit: "g", dec: 0, step: 5, min: 0, max: 300
          num :thresh, "Minimum Safety Threshold", unit: "@g", min: 60, max: 120
        end
      end

      section :algo, "Algorithm" do
        # Trio stores `1.2` and its screen says `120 %`, and the user is copying
        # what the screen says.
        group "Autosens" do
          num :asmax, "Autosens Max", unit: "%", scale: 100, dec: 0, step: 0.05, min: 0.5,
              max: 2, default: 1.2
          num :asmin, "Autosens Min", unit: "%", scale: 100, dec: 0, step: 0.05, min: 0.5,
              max: 1, default: 0.7
          bool :rewind, "Rewind Resets Autosens", default: true
        end

        group "Super Micro Bolus (SMB)" do
          bool :smbalways, "Enable SMB Always", default: false
          bool :smbcob, "Enable SMB With COB", default: false
          bool :smbtt, "Enable SMB With Temptarget", default: false
          bool :smbcarbs, "Enable SMB After Carbs", default: false
          bool :smbhigh, "Enable SMB With High Glucose", default: false
          num :smbhightgt, "High Glucose Target", unit: "@g", min: 70, max: 200,
              default: 110, child: true
          bool :smbhtt, "Allow SMB With High Temptarget", default: false
          bool :uam, "Enable UAM", default: false
          num :smbmin, "Max SMB Basal Minutes", unit: "min", dec: 0, step: 5, min: 15,
              max: 180, default: 30
          num :uammin, "Max UAM SMB Basal Minutes", unit: "min", dec: 0, step: 5, min: 15,
              max: 180, default: 30
          num :smbrise, "Max Allowed Glucose Rise for SMB", unit: "%", dec: 0, step: 5,
              min: 10, max: 40, default: 20
        end

        group "Dynamic Settings" do
          bool :disf, "Dynamic ISF", default: false
          enum :dcurve, "Sigmoid or Logarithmic", options: %w[Logarithmic Sigmoid],
               default: "Logarithmic", child: true
          # Trio shows one of the two factors, whichever curve is picked; the
          # sheet has no way to hide a row on another, so both are here, each
          # named the way Trio names it.
          num :af, "Adjustment Factor", unit: "%", scale: 100, dec: 0, step: 0.05, min: 0.3,
              max: 3, default: 0.8, child: true
          num :afsig, "Sigmoid Adjustment Factor", unit: "%", scale: 100, dec: 0,
              step: 0.05, min: 0.1, max: 2, default: 0.5, child: true
          # A plain per cent in Trio, with no switch: an earlier sheet gave it
          # one that the phone does not have.
          num :wtdd, "Weighted Average of TDD", unit: "%", scale: 100, dec: 0, step: 0.05,
              min: 0.05, max: 1, default: 0.35
          bool :adjbasal, "Adjust Basal", default: false
        end

        group "Target Behavior" do
          bool :httrs, "High Temp Target Raises Sensitivity", default: false
          bool :lttls, "Low Temp Target Lowers Sensitivity", default: false
          bool :srt, "Sensitivity Raises Target", default: false
          bool :rlt, "Resistance Lowers Target", default: false
          num :hbet, "Half Basal Exercise Target", unit: "@g", min: 105, max: 300,
              default: 160
        end

        group "Additionals", fold: true, note: "Most users do not need to adjust these." do
          num :mdsm, "Max Daily Safety Multiplier", unit: "%", scale: 100, dec: 0, step: 0.1,
              min: 1, max: 5, default: 3
          num :cbsm, "Current Basal Safety Multiplier", unit: "%", scale: 100, dec: 0,
              step: 0.1, min: 1, max: 5, default: 4
          enum :icurve, "Insulin curve", options: [ "Rapid-Acting", "Ultra-Rapid", "Bilinear" ],
               default: "Rapid-Acting"
          bool :peak, "Use Custom Peak Time", default: false
          num :peakmin, "Insulin Peak Time", unit: "min", dec: 0, step: 1, min: 35,
              max: 120, default: 75, child: true
          num :dia, "Duration of Insulin Action", unit: "h", dec: 1, step: 0.5, min: 5,
              max: 10, default: 10
          bool :skipneutral, "Skip Neutral Temps", default: false
          bool :unsuspend, "Unsuspend If No Temp", default: false
          num :smbratio, "SMB Delivery Ratio", unit: "%", scale: 100, dec: 0, step: 0.05,
              min: 0.3, max: 0.7, default: 0.5
          num :smbint, "SMB Interval", unit: "min", dec: 0, step: 1, min: 1, max: 10,
              default: 3
          num :ci5, "Min 5m Carb Impact", unit: "@g", min: 1, max: 20, default: 8
          num :remcarbpct, "Remaining Carbs Percentage", unit: "%", dec: 0, step: 5,
              min: 50, max: 100, default: 100
          num :remcarbcap, "Remaining Carbs Cap", unit: "g", dec: 0, step: 5, min: 0,
              max: 200, default: 90
          num :noisy, "Noisy CGM Target Increase", unit: "%", scale: 100, dec: 0, step: 0.05,
              min: 1, max: 2, default: 1.3
        end
      end

      section :features, "Features" do
        group "Meal Settings" do
          num :maxcarbs, "Max Carbs", unit: "g", dec: 0, step: 5, min: 0, max: 300,
              default: 250
          num :maxabs, "Max Meal Absorption Time", unit: "h", dec: 0, step: 1, min: 4,
              max: 10, default: 6
          bool :fpe, "Enable Fat and Protein Entries", default: false
          num :maxfat, "Max Fat", unit: "g", dec: 0, step: 5, min: 0, max: 300,
              default: 250, child: true
          num :maxprot, "Max Protein", unit: "g", dec: 0, step: 5, min: 0, max: 300,
              default: 250, child: true
          num :fpdelay, "Fat and Protein Delay", unit: "min", dec: 0, step: 5, min: 0,
              max: 180, default: 60, child: true
          num :fpspread, "Spread Interval", unit: "min", dec: 0, step: 5, min: 5,
              max: 120, default: 30, child: true
          num :fppct, "Fat and Protein Percentage", unit: "%", dec: 0, step: 5, min: 0,
              max: 100, default: 50, child: true
        end
      end

      # Trio's Adjustments screen lives on the home screen rather than under
      # Settings, and its contents are objects the user built — so this section
      # is not a fixed list of rows but a list of the user's own presets.
      section :adjust, "Adjustments", presets: [ :adjustment, :temp_target ]

      # "Adjustment", not "Override": that is what Trio's own UI calls them.
      preset_template :adjustment, caption: "Adjustment", label: "Adjustment",
                                   placeholder: "Name it, like Sleep" do
        num :pct, "Percentage of insulin needs", unit: "%", dec: 0, step: 5, min: 40,
            max: 150, default: 100
        enum :dur, "Duration",
             options: [ "Indefinite", "30 min", "1 h", "2 h", "4 h", "8 h" ],
             default: "Indefinite"
        boolnum :target, "Override target", unit: "@g", min: 72, max: 270,
                default: { "on" => false, "val" => 108 }
        bool :isfcr, "Apply to ISF and CR", default: true
        bool :smb, "Disable SMBs", default: false
        num :smbmin, "Custom Max SMB minutes", unit: "min", dec: 0, step: 5, min: 0,
            max: 180, default: 30, child: true
      end

      preset_template :temp_target, caption: "Temp Target", label: "Temporary Target",
                                    placeholder: "Name it, like Walk" do
        num :tgt, "Target", unit: "@g", min: 72, max: 270, default: 144
        num :dur, "Duration", unit: "min", dec: 0, step: 15, min: 15, max: 480, default: 60
      end
    end
  end
end
