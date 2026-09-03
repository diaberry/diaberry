module Therapy
  module Trees
    # Loop's settings, read from `LoopKit/Loop` and `LoopKit/LoopKit` @ `dev`
    # on 2026-09-02: the menu from `Loop/Views/SettingsView.swift`, the therapy
    # settings from `LoopKit/TherapySetting.swift`, the bounds from
    # `Guardrail+Settings.swift`. Written up in `docs/2.0/loop-settings-tree.md`.
    #
    # Four sections, and about twenty rows — half the size of Trio's, which is
    # correct rather than a gap. Loop exposes no SMB toggles, no autosens, no
    # dynamic ISF, no safety multipliers, and **no DIA at all**: insulin
    # duration follows the chosen model, so the user picks a model and never
    # hours.
    #
    # Loop is also the extreme case for defaults: **onboarding walks the user
    # through every therapy value**, one education-and-editor screen at a time,
    # each inside a guardrail. The editor's "suggestion" is only where the
    # slider starts, so none of these rows is a default anyone kept — which is
    # why all ten of them are class one and the section says so.
    Loop = Tree.define(:loop, title: "Loop") do
      section :devices, "Devices" do
        group do
          enum :pump, "Insulin Pump",
               options: [ "Omnipod DASH", "Omnipod Eros", "Medtronic 515/715",
                          "Medtronic 522/722", "Medtronic 523/723", "Medtronic 554/754" ]
          enum :cgm, "CGM",
               options: [ "Dexcom G7 / ONE+", "Dexcom G6 / ONE / G5",
                          "Dexcom Share (follower)", "Medtronic Enlite" ]
          enum :insulintype, "Insulin type",
               options: %w[Novolog Humalog Apidra Fiasp Lyumjev Afrezza]
        end
      end

      section :therapy, "Therapy Settings",
              note: "Loop walked you through every one of these during setup, " \
                    "so none of them are a default." do
        group do
          # Below this Loop delivers no bolus and suspends basal. Guardrail
          # 67–110 mg/dL, recommended 74–80.
          num :safety, "Glucose Safety Limit", unit: "@g", min: 67, max: 110
          # Loop targets a low–high band per segment, where Trio targets a
          # single number. Guardrail 87–180 mg/dL.
          sched :correction, "Correction Range", unit: "@g", min: 87, max: 180, range: true
          # One range each, not a schedule: these are one-tap presets.
          range :premeal, "Pre-Meal Range", unit: "@g", min: 67, max: 130
          range :workout, "Workout Range", unit: "@g", min: 85, max: 250
          sched :basal, "Basal Rates", unit: "U/h", dec: 2, step: 0.05, min: 0, max: 5
        end

        group "Delivery Limits" do
          num :maxbasal, "Maximum Basal Rate", unit: "U/h", dec: 1, step: 0.1, min: 0, max: 10
          num :maxbolus, "Maximum Bolus", unit: "U", dec: 0, step: 1, min: 0, max: 30
        end

        group do
          # The model decides the duration: 6 h for every rapid preset, 5 h for
          # Afrezza. There is no DIA row anywhere in Loop.
          enum :model, "Insulin Model",
               options: [ "Rapid-Acting Adult", "Rapid-Acting Child", "Fiasp", "Lyumjev",
                          "Afrezza" ]
          sched :cr, "Carb Ratios", unit: "g/U", dec: 0, step: 0.5, min: 2, max: 150
          sched :isf, "Insulin Sensitivities", unit: "@g/U", min: 9, max: 500
        end
      end

      section :algo, "Dosing and algorithm" do
        group do
          bool :closed, "Closed Loop", default: false
          enum :dosing, "Dosing Strategy", options: [ "Temp Basal Only", "Automatic Bolus" ],
               default: "Temp Basal Only"
        end

        group "Algorithm Experiments", fold: true, note: "Less tested. Both ship off." do
          bool :gbpa, "Glucose Based Partial Application", default: false
          # The closest thing Loop has to autosens.
          bool :irc, "Integral Retrospective Correction", default: false
        end
      end

      # Loop's overrides are first-class settings objects — name, emoji,
      # insulin-needs scale, target range, duration — which is why its
      # `Temporary Override` uploads carry so much more than Trio's `Exercise`.
      section :adjust, "Presets",
              note: "Pre-Meal and Workout use the ranges above. These are the ones " \
                    "you built yourself.",
              presets: [ :preset ]

      preset_template :preset, caption: "Preset", label: "Preset",
                               placeholder: "Name it, like Sleep" do
        num :pct, "Overall Insulin Needs", unit: "%", dec: 0, step: 5, min: 10, max: 200,
            default: 100
        boolnum :tgt, "Target Range", unit: "@g", min: 54, max: 216,
                default: { "on" => false, "val" => 108 }
        enum :dur, "Duration",
             options: [ "Indefinite", "30 min", "1 h", "2 h", "4 h", "8 h" ],
             default: "Indefinite"
      end
    end
  end
end
