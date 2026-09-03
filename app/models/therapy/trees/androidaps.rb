module Therapy
  module Trees
    # AndroidAPS's settings, read from `nightscout/AndroidAPS` @ `master` on
    # 2026-09-02. Its defaults are the cleanest of the three apps to read:
    # every preference is an enum constant carrying key, default and bounds in
    # `core/keys`. Written up in `docs/2.0/aaps-settings-tree.md`.
    #
    # Six sections, and two AndroidAPS facts drive the shape:
    #
    # - **There is no single settings tree.** Everything is a plugin, chosen in
    #   Config Builder, and each brings its own preferences screen. The Devices
    #   section is that choice.
    # - **The therapy schedules are not settings at all** — they live in named
    #   *profiles*, which the user keeps several of and switches between with a
    #   percentage and a time shift. That is why a profile switch is a
    #   treatment at the Beacon door (SPEC §5.6) and why this section carries a
    #   profile name and says so in its note.
    #
    # Master ships the SMB family **on** — SMB, SMB-always, with-COB,
    # with-low-TT, after-carbs and UAM — where older documentation says off;
    # the source comments literally say "change from default false". Those are
    # the defaults here.
    #
    # The Units row is cut, as it is from the other two: the sheet is in the
    # user's own unit throughout.
    Androidaps = Tree.define(:androidaps, title: "AndroidAPS") do
      section :devices, "Devices" do
        group do
          enum :pump, "Pump",
               options: [ "Omnipod DASH", "Omnipod Eros", "Dana-i", "Dana RS",
                          "Accu-Chek Combo", "Accu-Chek Insight", "Medtronic", "Medtrum",
                          "Diaconn G8", "EOPatch 2", "Equil", "Virtual Pump" ]
          enum :cgm, "BG Source",
               options: [ "xDrip+", "Dexcom (BYODA)", "Libre via patched app", "Glunovo",
                          "Intelligo", "Syai", "PocTech", "Glimp", "MM640g",
                          "Nightscout as source" ]
          enum :insulintype, "Insulin type",
               options: %w[Novolog Humalog Apidra Fiasp Lyumjev]
          # The insulin plugin, which is what actually decides the curve — and
          # unlike Trio, AndroidAPS has no default for it.
          enum :insulin, "Insulin curve",
               options: [ "Rapid-Acting Oref", "Ultra-Rapid Oref", "Lyumjev",
                          "Free-Peak Oref" ]
          enum :aps, "APS algorithm", options: [ "OpenAPS SMB", "OpenAPS AutoISF" ],
               default: "OpenAPS SMB"
          # On by default, and it hides most rows below and even decides their
          # effective values (`defaultedBySM`).
          bool :simple, "Simple Mode", default: true
        end
      end

      section :profile, "Profile",
              note: "Your schedules live in a named profile, not in settings. " \
                    "Switching profile changes all of these at once." do
        group do
          text :pname, "Profile name"
          # User-set but floor-bounded at 5 h — between Trio's fixed-default
          # 10 h and Loop's no-DIA-at-all.
          num :dia, "DIA", unit: "h", dec: 0, step: 1, min: 5, max: 12
        end

        # AndroidAPS ships no default profile at all, so every value here is
        # the user's own by definition: typed, imported from a settings export,
        # or received from Nightscout.
        group "Schedules" do
          sched :targets, "Target", unit: "@g", min: 72, max: 216, range: true
          sched :basal, "Basal", unit: "U/h", dec: 2, step: 0.05, min: 0, max: 5
          sched :ic, "IC · carb ratio", unit: "g/U", dec: 0, step: 0.5, min: 1, max: 40
          sched :isf, "ISF · sensitivity", unit: "@g/U", min: 9, max: 216
        end

        group "Profile switch" do
          num :psPct, "Percentage", unit: "%", dec: 0, step: 5, min: 10, max: 200,
              default: 100
          num :psShift, "Timeshift", unit: "h", dec: 0, step: 1, min: -12, max: 12,
              default: 0
        end
      end

      section :loop, "Loop and safety" do
        group "Loop" do
          enum :apsmode, "APS Mode", options: [ "Closed", "Open", "Low Glucose Suspend" ],
               default: "Closed"
          num :olnotify, "Open loop: min % change to notify", unit: "%", dec: 0, step: 5,
              min: 0, max: 50, default: 30
          num :lgs, "LGS threshold", unit: "@g", min: 60, max: 100, default: 65
        end

        # Patient type and the two maximums ship defaults, and are class one
        # anyway: they scale everything else, and `aaps-settings-tree.md` says
        # ask for them explicitly rather than assume.
        group "Safety" do
          enum :ptype, "Patient type", options: %w[adult teen child]
          num :maxbolus, "Max allowed bolus", unit: "U", dec: 1, step: 0.5, min: 0.1, max: 60
          num :maxcarbs, "Max allowed carbs", unit: "g", dec: 0, step: 1, min: 1, max: 200
        end
      end

      section :algo, "OpenAPS SMB" do
        group "Limits" do
          num :maxbasal, "Max basal", unit: "U/h", dec: 1, step: 0.1, min: 0.1, max: 25,
              default: 1.0
          num :maxiob, "Max IOB (SMB)", unit: "U", dec: 1, step: 0.5, min: 0, max: 70,
              default: 3.0
          num :mdsm, "Max daily safety multiplier", dec: 1, step: 0.5, min: 1, max: 10,
              default: 3
          num :cbsm, "Current basal safety multiplier", dec: 1, step: 0.5, min: 1, max: 10,
              default: 4
        end

        group "Autosens" do
          bool :useas, "Use Autosens", default: true
          num :asmin, "Autosens Min", dec: 1, step: 0.1, min: 0.1, max: 1, default: 0.7
          num :asmax, "Autosens Max", dec: 1, step: 0.1, min: 0.5, max: 3, default: 1.2
          bool :astgt, "Autosens adjusts targets", default: true
          num :asper, "Autosens period", unit: "h", dec: 0, step: 1, min: 4, max: 24,
              default: 24
        end

        group "SMB" do
          bool :smb, "Enable SMB", default: true
          bool :smbalways, "Enable SMB Always", default: true
          bool :smbcob, "Enable SMB with COB", default: true
          bool :smblowtt, "Enable SMB with low Temp Target", default: true
          bool :smbcarbs, "Enable SMB after carbs", default: true
          bool :smbhightt, "Enable SMB with high Temp Target", default: false
          bool :uam, "Enable UAM", default: true
          num :smbint, "SMB interval", unit: "min", dec: 0, step: 1, min: 1, max: 10,
              default: 3
          num :smbmin, "Max minutes of basal as SMB", unit: "min", dec: 0, step: 5,
              min: 15, max: 120, default: 30
          num :uammin, "Max minutes of basal as SMB (UAM)", unit: "min", dec: 0, step: 5,
              min: 15, max: 120, default: 30
        end

        group "Target behaviour" do
          bool :srt, "Sensitivity raises target", default: true
          bool :rlt, "Resistance lowers target", default: true
          num :ci5, "Min 5m carb impact", unit: "@g", min: 18, max: 126, default: 8
          num :carbsreq, "Carbs required threshold", unit: "g", dec: 0, step: 1, min: 1,
              max: 100, default: 1
        end

        group "Dynamic ISF", fold: true, note: "Off unless you switched it on." do
          bool :dynisf, "Use Dynamic Sensitivity", default: false
          num :dynaf, "DynISF Adjustment Factor", unit: "%", dec: 0, step: 5, min: 1,
              max: 300, default: 100, child: true
          bool :dynsens, "DynISF also adjusts sensitivity", default: false, child: true
        end
      end

      section :absorb, "Absorption" do
        group do
          num :abscut, "Absorption cutoff", unit: "h", dec: 0, step: 1, min: 4, max: 10,
              default: 6
          num :maxabs, "Max absorption time", unit: "h", dec: 0, step: 1, min: 4, max: 10,
              default: 6
        end
      end

      # AndroidAPS has no override presets at all, so the add flow offers one
      # kind.
      section :adjust, "Temp Target presets", presets: [ :temp_target ]

      preset_template :temp_target, caption: "Temp Target", label: "Temporary Target",
                                    placeholder: "Name it, like Walk" do
        num :tgt, "Target", unit: "@g", min: 72, max: 270, default: 144
        num :dur, "Duration", unit: "min", dec: 0, step: 15, min: 15, max: 480, default: 60
      end

      # And these three are on every AndroidAPS phone, shipped as numbers in
      # settings rather than as objects the user built (2026-09-03).
      # A sheet that started at "None yet" was wrong about what the user's loop
      # can already do — and these are the three temp targets an AAPS user
      # actually reaches for. Removing one removes it for good: `Seed.ship`
      # runs once, when the sheet is created, and never again.
      ships_preset :temp_target, "Eating Soon", tgt: 90, dur: 45
      ships_preset :temp_target, "Activity", tgt: 140, dur: 90
      ships_preset :temp_target, "Hypo", tgt: 160, dur: 60
    end
  end
end
