module Therapy
  module Trees
    # Loop's settings, read on 2026-10-02 from what a DIY user actually builds:
    # `LoopKit/LoopWorkspace` v3.14.8 (released 2026-09-19), which pins Loop
    # `c2fddb7` and LoopKit `325bd82`. The menu is `Loop/Views/SettingsView.swift`,
    # the Therapy Settings screen `LoopKitUI/.../TherapySettingsView.swift`
    # (`therapySettingsCardStack`, which is also the order onboarding walks), the
    # names `LoopKit/TherapySetting.swift`, the bounds `Guardrail+Settings.swift`,
    # the number formats `QuantityFormatter.swift` and the preset form
    # `AddEditOverrideTableViewController.swift`. The pump and CGM names are each
    # driver plugin's own `localizedTitle`, which is what Loop's Settings screen
    # prints once a device is set up. None of the drivers are in the Loop
    # repository: they are plugins in LoopWorkspace.
    #
    # Four sections, and about twenty rows — half the size of Trio's, which is
    # correct rather than a gap. Loop exposes no SMB toggles, no autosens, no
    # dynamic ISF, no safety multipliers, and **no DIA at all**: insulin
    # duration follows the insulin type picked in pump setup, so the user picks
    # a type and never hours.
    #
    # **Two rows an earlier tree had are not here, because a stock phone does
    # not have them.** Workout Range is drawn only when Loop is built with
    # `FEATURE_OVERRIDES_DISABLED`; by default Workout is a preset. The Insulin
    # Model card needs `ADULT_CHILD_INSULIN_MODEL_SELECTION_ENABLED`, which
    # LoopWorkspace does not set. A sheet that asked for either would make the
    # user invent a number to get past the first run.
    #
    # Loop is also the extreme case for defaults: **onboarding walks the user
    # through every therapy value**, one education-and-editor screen at a time,
    # each inside a guardrail. The editor's "suggestion" is only where the
    # slider starts, so none of these rows is a default anyone kept — except
    # Pre-Meal Range, which onboarding lets you leave unset and which therefore
    # ships Off.
    #
    # The numbers are Loop's own formatter's: insulin amounts carry up to three
    # places and a carb ratio one, printed with only the places they need
    # (`trim`), and the steps are what the pumps in the Devices list can
    # deliver (0.05 U/hr on a pod, 0.025 under 1 U/hr on a Minimed 523).
    Loop = Tree.define(:loop, title: "Loop") do
      # Loop's Settings screen opens on Closed Loop and Dosing Strategy, and
      # only then reaches Configuration (Therapy Settings, Algorithm
      # Experiments) and the pump and CGM — so this is the order here. The
      # Algorithm Experiments fold stays with Closed Loop rather than after
      # Therapy Settings, because a row's key carries its section and moving it
      # would orphan what is saved under it.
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

      section :therapy, "Therapy Settings",
              note: "Loop walked you through these during setup, so none of them is a " \
                    "default. Pre-Meal Range is the one it lets you skip." do
        group do
          # Below this Loop delivers no bolus and suspends basal. Guardrail
          # 67–110 mg/dL, recommended 74–80.
          num :safety, "Glucose Safety Limit", unit: "@g", min: 67, max: 110
          # Loop targets a low–high band per segment, where Trio targets a
          # single number. Guardrail 87–180 mg/dL.
          sched :correction, "Correction Range", unit: "@g", min: 87, max: 180, range: true
          # One range, not a schedule: a one-tap preset. Onboarding lets you
          # skip it, so it is a switch over the range and ships Off. The top
          # is Loop's own 130 mg/dL, the bottom its safety limit's floor.
          boolnum :premeal, "Pre-Meal Range", unit: "@g", range: true, min: 67, max: 130,
                  default: { "on" => false, "val" => [ 80, 90 ] }
          # Whole and tenths pickers: Loop's carb ratio carries one place.
          sched :cr, "Carb Ratios", unit: "g/U", dec: 1, step: 0.1, min: 2, max: 150,
                trim: true
          # Bounds are what the pump supports, up to 30 U/hr.
          sched :basal, "Basal Rates", unit: "U/hr", dec: 3, step: 0.025, min: 0, max: 30,
                trim: true
        end

        group "Delivery Limits" do
          # Up to 70 g ÷ the lowest carb ratio, which on a Minimed reaches 35.
          num :maxbasal, "Maximum Basal Rate", unit: "U/hr", dec: 3, step: 0.025, min: 0.05,
              max: 35, trim: true
          num :maxbolus, "Maximum Bolus", unit: "U", dec: 3, step: 0.05, min: 0.05, max: 30,
              trim: true
        end

        group do
          sched :isf, "Insulin Sensitivities", unit: "@g/U", min: 9, max: 500
        end
      end

      # What Loop's Settings screen prints once a device is set up: the
      # manager's own title. A pod is named for its type (the pump list says
      # "All Omnipod Types" and the pod picker then says Classic, DASH or 5),
      # a Minimed for its model number.
      section :devices, "Devices" do
        group do
          enum :pump, "Insulin Pump",
               options: [ "Omnipod Classic", "Omnipod DASH", "Omnipod 5",
                          "Minimed 515", "Minimed 522", "Minimed 523", "Minimed 554",
                          "Minimed 715", "Minimed 722", "Minimed 723", "Minimed 754",
                          "Medtrum Nano" ]
          enum :cgm, "CGM",
               options: [ "Dexcom G5", "Dexcom G6", "Dexcom G7", "Dexcom Share",
                          "FreeStyle Libre", "Eversense E3", "Eversense 365",
                          "Nightscout Remote CGM" ]
          # Set in the pump's own settings, and only the types a pump can
          # deliver: Afrezza is Loop's insulin model but is not on this list.
          enum :insulintype, "Insulin Type",
               options: [ "Novolog (insulin aspart)", "Humalog (insulin lispro)",
                          "Apidra (insulin glulisine)", "Fiasp", "Lyumjev" ]
        end
      end

      # Loop's overrides are first-class settings objects — symbol, name,
      # insulin-needs scale, target range, duration — which is why its
      # `Temporary Override` uploads carry so much more than Trio's `Exercise`.
      section :adjust, "Presets",
              note: "Pre-Meal uses the Pre-Meal Range under Therapy Settings. These are " \
                    "the ones you built yourself.",
              presets: [ :preset ]

      # The rows follow Loop's New Preset form from the top; the symbol (an
      # emoji) and the name are the preset's own. A new preset there starts at
      # 100%, with no target range, for one hour — so does this one.
      preset_template :preset, caption: "Preset", label: "Preset",
                               placeholder: "Name it, like Sleep" do
        # Loop's picker runs 10% to 200% in tens.
        num :pct, "Overall Insulin Needs", unit: "%", dec: 0, step: 10, min: 10, max: 200,
            default: 100
        # A low and a high, which Loop lets you leave unset.
        boolnum :tgt, "Target Range", unit: "@g", range: true, min: 54, max: 250,
                default: { "on" => false, "val" => [ 108, 108 ] }
        bool :indef, "Enable Indefinitely", default: false
        # Loop's countdown picker moves in quarter hours and stops short of 24 h.
        num :dur, "Duration", unit: "min", hm: true, dec: 0, step: 15, min: 15, max: 1425,
            default: 60, child: true, shown_when: { indef: false }
      end
    end
  end
end
