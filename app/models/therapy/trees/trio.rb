module Therapy
  module Trees
    # Trio's settings, read from `nightscout/Trio` @ `dev` on 2026-09-02:
    # the hierarchy and the labels from `Modules/Settings/SettingItems.swift`
    # (the app's own settings-search index, so the names are verbatim as its UI
    # shows them), the shipped defaults from `Models/TrioSettings.swift` and
    # `Models/Preferences.swift`.
    #
    # Bounds and steps are Trio's own pickers (`Models/DecimalPickerSettings.swift`,
    # read again on 2026-09-30), so a value the phone can hold is a value the
    # sheet can hold. Trio stores its ratios as fractions and its pickers show
    # them times a hundred: those rows say `scale: 100`, keep the phone's number
    # in the database and speak in per cent on screen.
    #
    # Five sections, in the order the phone's Settings screen draws them (its
    # views, read 2026-09-30: `UnitsLimitsSettingsRootView`, `SMBSettingsRootView`,
    # `AlgorithmAdvancedSettingsRootView`, `BolusCalculatorConfigRootView`,
    # `MealSettingsRootView`, `AddOverrideForm`, `AddTempTargetForm`). Deliberately
    # out of scope: Notifications, Services, watches, Quick-Pick Treatments,
    # Remote Control, the look of the charts, and the Glucose Units row — none
    # of them shape glucose outcomes, and the sheet is in the user's own unit
    # throughout, so a units row would only repeat a Profile setting.
    #
    # Row ids are keys in the database, so a row that moved or changed type
    # keeps its id; the migrations that go with a change say what became of the
    # values already saved.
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
          # On the CGM's own screen, so it follows the CGM.
          bool :smooth, "Smooth Glucose Value", default: false
          # Trio asks during pump setup and sets its insulin curve from the
          # answer; dosing follows the curve, the peak and the DIA under
          # Additionals. The sheet records what is actually being injected.
          enum :insulintype, "Insulin Type",
               options: %w[Novolog Humalog Apidra Fiasp Lyumjev]
        end
      end

      section :therapy, "Therapy" do
        # Trio's own step, and every one of them class one: the delivery limits
        # get their own onboarding step, and Max IOB ships at 0 — which
        # delivers no SMBs at all, so it forces a real decision rather than
        # standing as a default. Trio's order, which is not the alphabet's.
        group "Units and Limits" do
          num :iob, "Max IOB", unit: "U", dec: 0, step: 1, min: 0, max: 30
          num :bolus, "Maximum Bolus", unit: "U", dec: 1, step: 0.5, min: 0.5, max: 30
          num :maxbasal, "Maximum Basal Rate", unit: "U/hr", dec: 1, step: 0.5, min: 0.5,
              max: 30
          num :cob, "Max COB", unit: "g", dec: 0, step: 5, min: 0, max: 300
          num :thresh, "Minimum Safety Threshold", unit: "@g", min: 60, max: 120
        end

        # The four schedules. Only the *from* time is entered: a segment runs
        # until the next one starts, the first begins at 00:00 and the last
        # runs to midnight, so the day is always covered with no gaps.
        group do
          sched :targets, "Glucose Targets", unit: "@g", min: 54, max: 216
          sched :basal, "Basal Rates", unit: "U/hr", dec: 2, step: 0.05, min: 0, max: 5
          sched :cr, "Carb Ratios", unit: "g/U", dec: 0, step: 0.5, min: 1, max: 40
          sched :isf, "Insulin Sensitivities", unit: "@g/U", min: 9, max: 216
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
          # The four ways of enabling SMBs short of always are on Trio's screen
          # only while Always is off.
          bool :smbcob, "Enable SMB With COB", default: false,
               shown_when: { smbalways: false }
          bool :smbtt, "Enable SMB With Temptarget", default: false,
               shown_when: { smbalways: false }
          bool :smbcarbs, "Enable SMB After Carbs", default: false,
               shown_when: { smbalways: false }
          # One row with the number inside it, as Trio draws it: a switch and
          # the glucose it waits for.
          boolnum :smbhigh, "Enable SMB With High Glucose", unit: "@g", min: 70, max: 200,
                  default: { "on" => false, "val" => 110 },
                  shown_when: { smbalways: false }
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
               default: "Logarithmic", child: true, closed: true,
               shown_when: { disf: true }
          # Trio shows one of the two factors, whichever curve is picked, and
          # neither while Dynamic ISF is off. Each is named the way Trio names it.
          num :af, "Adjustment Factor", unit: "%", scale: 100, dec: 0, step: 0.05, min: 0.3,
              max: 3, default: 0.8, child: true,
              shown_when: { disf: true, dcurve: "Logarithmic" }
          num :afsig, "Sigmoid Adjustment Factor", unit: "%", scale: 100, dec: 0,
              step: 0.05, min: 0.1, max: 2, default: 0.5, child: true,
              shown_when: { disf: true, dcurve: "Sigmoid" }
          # A plain per cent in Trio, with no switch: an earlier sheet gave it
          # one that the phone does not have.
          num :wtdd, "Weighted Average of TDD", unit: "%", scale: 100, dec: 0, step: 0.05,
              min: 0.05, max: 1, default: 0.35, shown_when: { disf: true }
          bool :adjbasal, "Adjust Basal", default: false, shown_when: { disf: true }
        end

        group "Target Behavior" do
          bool :httrs, "High Temp Target Raises Sensitivity", default: false
          bool :lttls, "Low Temp Target Lowers Sensitivity", default: false
          bool :srt, "Sensitivity Raises Target", default: false
          bool :rlt, "Resistance Lowers Target", default: false
          num :hbet, "Half Basal Exercise Target", unit: "@g", min: 105, max: 300,
              default: 160
        end

        # Trio's order. The insulin curve is not here: the phone sets it from the
        # insulin type picked during pump setup and never shows it (an earlier
        # sheet had a row for it; the sheet still holds what was saved there,
        # and no screen reads it).
        group "Additionals", fold: true, note: "Most users do not need to adjust these." do
          num :mdsm, "Max Daily Safety Multiplier", unit: "%", scale: 100, dec: 0, step: 0.1,
              min: 1, max: 5, default: 3
          num :cbsm, "Current Basal Safety Multiplier", unit: "%", scale: 100, dec: 0,
              step: 0.1, min: 1, max: 5, default: 4
          num :dia, "Duration of Insulin Action", unit: "hr", dec: 1, step: 0.5, min: 5,
              max: 10, default: 10
          # A switch and the minutes it holds, in one row, as Trio draws it.
          boolnum :peak, "Use Custom Peak Time", unit: "min", dec: 0, step: 1, min: 35,
                  max: 120, default: { "on" => false, "val" => 75 }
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

      # Under Features, Trio nests Bolus Calculator and Meal Settings inside
      # Treatments; the sheet has one level of caption, so they sit side by side
      # with Shortcuts and the one User Interface setting that shapes dosing.
      section :features, "Features" do
        group "Bolus Calculator" do
          bool :dispresets, "Display Meal Presets", default: true
          num :recbolus, "Recommended Bolus Percentage", unit: "%", scale: 100, dec: 0,
              step: 0.05, min: 0.05, max: 1.5, default: 0.8
          boolnum :reduced, "Enable Reduced Bolus Option", unit: "%", scale: 100, dec: 0,
                  step: 0.05, min: 0.05, max: 1, default: { "on" => false, "val" => 0.7 }
          boolnum :superb, "Enable Super Bolus Option", unit: "%", scale: 100, dec: 0,
                  step: 0.05, min: 0.05, max: 2, default: { "on" => false, "val" => 1 }
          bool :vlgw, "Very Low Glucose Warning", default: false
        end

        group "Meal Settings" do
          num :maxcarbs, "Max Carbs", unit: "g", dec: 0, step: 5, min: 0, max: 300,
              default: 250
          num :maxfat, "Max Fat", unit: "g", dec: 0, step: 5, min: 0, max: 300,
              default: 250, shown_when: { fpe: true }
          num :maxprot, "Max Protein", unit: "g", dec: 0, step: 5, min: 0, max: 300,
              default: 250, shown_when: { fpe: true }
          num :maxabs, "Max Meal Absorption Time", unit: "hr", dec: 0, step: 1, min: 4,
              max: 10, default: 6
          bool :fpe, "Enable Fat and Protein Entries", default: false
          num :fpdelay, "Fat and Protein Delay", unit: "min", dec: 0, step: 5, min: 0,
              max: 180, default: 60, child: true, shown_when: { fpe: true }
          num :fpspread, "Spread Interval", unit: "min", dec: 0, step: 5, min: 5,
              max: 120, default: 30, child: true, shown_when: { fpe: true }
          num :fppct, "Fat and Protein Percentage", unit: "%", dec: 0, step: 5, min: 0,
              max: 100, default: 50, child: true, shown_when: { fpe: true }
        end

        group "Shortcuts" do
          bool :bolusshort, "Allow Bolusing with Shortcuts", default: false
        end

        group "User Interface" do
          boolnum :carbsbadge, "Show Carbs Required Badge", unit: "g", dec: 0, step: 1,
                  min: 0, max: 100, default: { "on" => true, "val" => 10 }
        end
      end

      # Trio's Adjustments screen lives on the home screen rather than under
      # Settings, and its contents are objects the user built — so this section
      # is not a fixed list of rows but a list of the user's own presets.
      section :adjust, "Adjustments", presets: [ :adjustment, :temp_target ]

      # "Override": Trio's Adjustments screen is the place, and an override is
      # what it calls the thing (the tab, "Add Override", "Start Override" —
      # every release from 1.0 to 1.1.0 and dev). The kind stays `adjustment`
      # because it is a key in the database; only the words on screen are
      # Trio's. The rows follow the Add Override form from the top; the name is
      # the preset's own. What Trio hides on a choice — the SMB hours unless the
      # schedule is picked, the SMB minutes when SMBs are off or the override
      # is, the duration when it runs indefinitely — is hidden here on the same
      # choice, and keeps whatever it holds.
      preset_template :adjustment, caption: "Override", label: "Override",
                                   placeholder: "Name it, like Sleep" do
        num :pct, "Basal Rate Adjustment", unit: "%", dec: 0, step: 5, min: 40,
            max: 150, default: 100
        enum :isfcr, "Also Inversely Change", options: [ "ISF/CR", "ISF", "CR", "None" ],
             default: "ISF/CR", closed: true
        boolnum :target, "Override Target", unit: "@g", min: 72, max: 270,
                default: { "on" => false, "val" => 108 }
        enum :smb, "Disable SMBs",
             options: [ "Don't Disable", "Disable", "Disable on Schedule" ],
             default: "Don't Disable", closed: true
        hour :smbfrom, "Disable SMBs From", default: 0, child: true,
             shown_when: { smb: "Disable on Schedule" }
        hour :smbto, "Disable SMBs To", default: 0, child: true,
             shown_when: { smb: "Disable on Schedule" }
        bool :smbadv, "Override Max SMB Minutes", default: false,
             shown_when: { smb: { not: "Disable" } }
        num :smbmin, "SMB Minutes", unit: "min", dec: 0, step: 5, min: 15, max: 180,
            default: 30, child: true, shown_when: { smb: { not: "Disable" }, smbadv: true }
        num :uammin, "UAM Minutes", unit: "min", dec: 0, step: 5, min: 15, max: 180,
            default: 30, child: true, shown_when: { smb: { not: "Disable" }, smbadv: true }
        bool :indef, "Enable Indefinitely", default: true
        num :dur, "Duration", unit: "min", hm: true, dec: 0, step: 5, min: 5, max: 1435,
            default: 60, child: true, shown_when: { indef: false }
      end

      preset_template :temp_target, caption: "Temp Target", label: "Temp Target",
                                    placeholder: "Name it, like Walk" do
        num :tgt, "Target Glucose", unit: "@g", min: 80, max: 200, default: 144
        num :dur, "Duration", unit: "min", hm: true, dec: 0, step: 5, min: 5, max: 1435,
            default: 60
      end
    end
  end
end
