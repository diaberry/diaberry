require "test_helper"

# The loop app's own settings hierarchy, as data (SPEC §8.11.1). These tests
# are the contract between the three tree files and everything that reads them:
# the sheet, the editors, the first-run gate and the timeline.
class Therapy::TreeTest < ActiveSupport::TestCase
  TREES = %w[trio loop androidaps].freeze

  def tree(app) = Therapy::Tree.for(app)

  def each_tree
    TREES.each { |app| yield tree(app), app }
  end

  # Every row of every tree, plus the rows a preset is built from — those are
  # ordinary rows too, and a typo in one is just as broken.
  def all_rows(tree) = tree.rows + tree.preset_templates.flat_map(&:rows)

  test "there is a tree for every AID app and none for Sidecar" do
    User::AID_APPS.each do |app|
      assert_equal app, tree(app).aid_app, "no tree for #{app}"
    end

    assert_nil Therapy::Tree.for(nil), "Sidecar mode has no tree, and so no tab"
    assert_nil Therapy::Tree.for("")
    assert_nil Therapy::Tree.for("openaps")
  end

  test "each app's sheet has the sections its own settings screen has" do
    assert_equal 5, tree("trio").sections.length
    assert_equal 4, tree("loop").sections.length
    assert_equal 6, tree("androidaps").sections.length

    assert_equal %w[Devices Therapy Algorithm Features Adjustments],
                 tree("trio").sections.map(&:name)
    assert_equal [ "Devices", "Therapy Settings", "Dosing and algorithm", "Presets" ],
                 tree("loop").sections.map(&:name)
    assert_equal [ "Devices", "Profile", "Loop and safety", "OpenAPS SMB", "Absorption",
                   "Temp Target presets" ],
                 tree("androidaps").sections.map(&:name)
  end

  test "every row has a known type and a key nothing else uses" do
    each_tree do |subject, app|
      keys = subject.rows.map(&:key)
      assert_equal keys.uniq, keys, "#{app} has a duplicate row key"

      all_rows(subject).each do |row|
        assert_includes Therapy::Row::TYPES, row.type, "#{app} #{row.key} is a #{row.type}"
        assert row.name.present?, "#{app} #{row.key} has no name"
      end
    end
  end

  test "a row can be found by the key the URL carries" do
    row = tree("trio").row("therapy/basal")

    assert_equal "Basal Rates", row.name
    assert_equal "sched", row.type
    assert_nil tree("trio").row("therapy/nothing")
  end

  # The gate is on all of them, deliberately: the user is recording a starting
  # point, and a starting point with holes in it is not one (Therapy.md §8).
  test "the first run gates on the rows each app ships no default for" do
    assert_equal 12, tree("trio").class_one_rows.length
    assert_equal 13, tree("loop").class_one_rows.length
    assert_equal 13, tree("androidaps").class_one_rows.length
  end

  test "Trio's twelve are its devices, its four schedules and its five limits" do
    assert_equal %w[devices/pump devices/cgm devices/insulintype
                    therapy/iob therapy/bolus therapy/maxbasal therapy/cob therapy/thresh
                    therapy/targets therapy/basal therapy/cr therapy/isf],
                 tree("trio").class_one_rows.map(&:key)
  end

  # Loop is the extreme case: its onboarding walks the user through every
  # therapy value, so not one of the ten is a default anyone kept.
  test "Loop's thirteen are its devices and every one of its therapy settings" do
    keys = tree("loop").class_one_rows.map(&:key)

    assert_equal 3, keys.count { it.start_with?("devices/") }
    assert_equal 10, keys.count { it.start_with?("therapy/") }
    assert_equal tree("loop").section("therapy").rows.map(&:key),
                 keys.select { it.start_with?("therapy/") }
  end

  test "AndroidAPS's thirteen include the profile it ships none of, and the safety three" do
    keys = tree("androidaps").class_one_rows.map(&:key)

    assert_includes keys, "profile/pname"
    assert_includes keys, "profile/dia"
    %w[targets basal ic isf].each { assert_includes keys, "profile/#{it}" }
    # They ship defaults and the doc says ask anyway: they scale everything else.
    %w[ptype maxbolus maxcarbs].each { assert_includes keys, "loop/#{it}" }
  end

  test "a class-two row carries its default and a class-one row carries none" do
    autosens = tree("trio").row("algo/asmax")
    assert_not autosens.class_one?
    assert_equal 1.2, autosens.default

    # Ships at zero on purpose — which delivers no SMBs at all, so it is a real
    # decision rather than a default. Nil is not "no default"; absence is.
    max_iob = tree("trio").row("therapy/iob")
    assert max_iob.class_one?
    assert_nil max_iob.default

    # And a default of false is a default.
    smooth = tree("trio").row("devices/smooth")
    assert_not smooth.class_one?
    assert_equal false, smooth.default
  end

  # ---- units (SPEC §4.1) ------------------------------------------------

  test "no tree writes a glucose unit down, so every sheet is in the reader's own" do
    each_tree do |subject, app|
      all_rows(subject).each do |row|
        assert_no_match(/mmol|mg\/dL/i, row.unit,
                        "#{app} #{row.key} hard-codes a glucose unit; use @g or @g/U")
      end
    end
  end

  test "@g and @g/U resolve to the reader's unit" do
    target = tree("trio").row("therapy/thresh")
    assert target.glucose?
    assert_equal "mmol/L", target.unit_label("mmol")
    assert_equal "mg/dL", target.unit_label("mgdl")

    sensitivity = tree("trio").row("therapy/isf")
    assert sensitivity.glucose?
    assert_equal "mmol/L/U", sensitivity.unit_label("mmol")
    assert_equal "mg/dL/U", sensitivity.unit_label("mgdl")

    insulin = tree("trio").row("therapy/bolus")
    assert_not insulin.glucose?
    assert_equal "U", insulin.unit_label("mmol")
  end

  # A glucose default written 6.1 would be mmol/L that never got converted, so
  # every glucose value in a tree is a whole number of mg/dL.
  test "every glucose value in a tree is stored as whole mg/dL" do
    each_tree do |subject, app|
      all_rows(subject).select(&:glucose?).each do |row|
        [ row.default, row.min_for("mgdl"), row.max_for("mgdl") ].compact.each do |value|
          number = value.is_a?(Hash) ? value["val"] : value
          assert_equal number.to_i, number,
                       "#{app} #{row.key} carries #{number.inspect}, which reads as mmol/L"
        end
      end
    end
  end

  test "a glucose row's places and step follow the unit, not the tree" do
    row = tree("trio").row("algo/smbhightgt")

    assert_equal 1, row.dec_for("mmol")
    assert_equal 0.1, row.step_for("mmol")
    assert_equal 3.9, row.min_for("mmol")
    assert_equal 11.1, row.max_for("mmol")

    assert_equal 0, row.dec_for("mgdl")
    assert_equal 1, row.step_for("mgdl")
    assert_equal 70, row.min_for("mgdl")
    assert_equal 200, row.max_for("mgdl")
  end

  test "a row that is not glucose keeps the places and step the tree gave it" do
    row = tree("trio").row("therapy/basal")

    assert_equal 2, row.dec_for("mmol")
    assert_equal 0.05, row.step_for("mmol")
    assert_equal 2, row.dec_for("mgdl"), "a basal rate is the same number in either unit"
    assert_equal 0, row.min_for("mmol")
    assert_equal 5, row.max_for("mmol")
  end

  test "every schedule says what it is a schedule of" do
    each_tree do |subject, app|
      subject.rows.select(&:schedule?).each do |row|
        assert row.unit.present?, "#{app} #{row.key} is a schedule of nothing"
        assert_not_nil row.min_for("mgdl"), "#{app} #{row.key} has no lower bound"
        assert_not_nil row.max_for("mgdl"), "#{app} #{row.key} has no upper bound"
        assert_not_nil row.dec_for("mmol")
        assert_not_nil row.step_for("mmol")
      end
    end
  end

  # ---- what each app does and does not have ----------------------------

  test "the settings most people never touch are folded away" do
    assert tree("trio").group("algo/additionals").fold?
    assert_equal "Most users do not need to adjust these.",
                 tree("trio").group("algo/additionals").note

    assert tree("loop").group("algo/algorithm-experiments").fold?
    assert tree("androidaps").group("algo/dynamic-isf").fold?

    each_tree do |subject, app|
      folds = subject.groups.select(&:fold?)
      assert_equal 1, folds.length, "#{app} has #{folds.length} folded groups"
      assert folds.sole.note.present?, "#{app}'s fold does not say why it is folded"
    end
  end

  # Loop's insulin duration follows the model it was told to use — six hours
  # for every rapid preset, five for Afrezza. The user picks a model, never
  # hours, so a DIA row would be a question Loop never asks.
  test "Loop has no DIA and the other two do" do
    assert_nil tree("loop").rows.find { it.name.match?(/insulin action|\ADIA\z/i) }
    assert tree("loop").row("therapy/model").options.include?("Afrezza")

    assert_equal "Duration of Insulin Action", tree("trio").row("algo/dia").name
    assert_equal "DIA", tree("androidaps").row("profile/dia").name
  end

  # Cut from all three: the sheet is in the user's own unit throughout, so the
  # row would only ever repeat a Profile setting.
  test "no tree has a units row" do
    each_tree do |subject, app|
      assert_nil all_rows(subject).find { it.name.match?(/\Aunits\z|glucose units/i) },
                 "#{app} still has a units row"
    end
  end

  test "the ranges the phones hold are ranges, not single numbers" do
    correction = tree("loop").row("therapy/correction")
    assert correction.schedule?
    assert correction.range?, "Loop targets a low-high band per segment"

    assert_equal "range", tree("loop").row("therapy/premeal").type
    assert_equal "range", tree("loop").row("therapy/workout").type

    target = tree("androidaps").row("profile/targets")
    assert target.schedule?
    assert target.range?

    # Trio's is a single number per segment, which is the difference.
    assert_not tree("trio").row("therapy/targets").range?
  end

  test "child rows are the ones that only apply when their toggle is on" do
    assert tree("trio").row("algo/smbhightgt").child?, "High Glucose Target"
    assert tree("trio").row("algo/peakmin").child?, "Insulin Peak Time"
    assert tree("trio").row("features/fpdelay").child?, "Fat and Protein Delay"
    assert_not tree("trio").row("algo/smbhigh").child?, "the toggle itself is not a child"

    assert tree("androidaps").row("algo/dynaf").child?
  end

  test "AndroidAPS ships the SMB family on, where older documentation says off" do
    %w[smb smbalways smbcob smblowtt smbcarbs uam].each do |id|
      assert_equal true, tree("androidaps").row("algo/#{id}").default,
                   "algo/#{id} should ship on"
    end
    # The one that really does ship off.
    assert_equal false, tree("androidaps").row("algo/smbhightt").default
    # And Trio ships every one of its own off.
    %w[smbalways smbcob smbtt smbcarbs smbhigh smbhtt uam].each do |id|
      assert_equal false, tree("trio").row("algo/#{id}").default
    end
  end

  # ---- presets (Therapy.md §7, §9) -------------------------------------

  test "each app offers exactly the kinds of preset it actually has" do
    assert_equal %w[adjustment temp_target], tree("trio").preset_kinds
    assert_equal %w[preset], tree("loop").preset_kinds
    # AndroidAPS has no override presets at all.
    assert_equal %w[temp_target], tree("androidaps").preset_kinds

    each_tree do |subject, app|
      section = subject.sections.find(&:presets?)
      assert_equal subject.preset_kinds, section.preset_kinds,
                   "#{app}'s preset section and its templates disagree"
      assert_empty section.groups, "#{app}'s preset section has fixed rows"
    end
  end

  test "a Trio adjustment is built as Trio's form asks it, and a temp target with two" do
    adjustment = tree("trio").preset_template("adjustment")

    assert_equal "Adjustment", adjustment.caption
    assert_equal "Adjustment", adjustment.label, "Adjustment, not Override: Trio's own word"
    assert_equal [ "Basal Rate Adjustment", "Also Inversely Change", "Override Target",
                   "Disable SMBs", "Disable SMBs From", "Disable SMBs To",
                   "Override Max SMB Minutes", "SMB Minutes", "UAM Minutes",
                   "Enable Indefinitely", "Duration" ],
                 adjustment.rows.map(&:name)

    temp_target = tree("trio").preset_template("temp_target")
    assert_equal "Temp Target", temp_target.caption
    assert_equal "Temporary Target", temp_target.label
    assert_equal [ "Target Glucose", "Duration" ], temp_target.rows.map(&:name)
  end

  test "a Loop preset is built with its three fields" do
    preset = tree("loop").preset_template("preset")

    assert_equal "Preset", preset.caption
    assert_equal [ "Overall Insulin Needs", "Target Range", "Duration" ],
                 preset.rows.map(&:name)
  end

  test "an AndroidAPS preset is a temp target and nothing else" do
    assert_nil tree("androidaps").preset_template("adjustment")
    assert_equal [ "Target", "Duration" ],
                 tree("androidaps").preset_template("temp_target").rows.map(&:name)
  end

  test "a preset's duration is an enum where the app has an indefinite option" do
    duration = tree("loop").preset_template("preset").rows.find { it.id == "dur" }

    assert_equal "enum", duration.type
    assert_equal "Indefinite", duration.options.first
    assert_equal "Indefinite", duration.default

    # Trio asks it as a switch and a length: Enable Indefinitely, and when that
    # is off, hours and minutes.
    adjustment = tree("trio").preset_template("adjustment")
    assert_equal "bool", adjustment.rows.find { it.id == "indef" }.type
    assert adjustment.rows.find { it.id == "indef" }.default
    length = adjustment.rows.find { it.id == "dur" }
    assert_equal "num", length.type
    assert length.hm?, "read as 1 h 30 m"

    # A temp target always ends, so its duration is a number of minutes.
    %w[trio androidaps].each do |app|
      duration = tree(app).preset_template("temp_target").rows.find { it.id == "dur" }
      assert_equal "num", duration.type
      assert_equal "min", duration.unit
    end
  end

  test "every preset row ships a default, so a new preset is never blank" do
    each_tree do |subject, app|
      subject.preset_templates.flat_map(&:rows).each do |row|
        assert_not row.class_one?, "#{app} #{row.id} would make a new preset blank"
      end
    end
  end

  test "a section note explains a shape the user did not choose" do
    assert_match "Loop walked you through every one of these",
                 tree("loop").section("therapy").note
    assert_match "live in a named profile", tree("androidaps").section("profile").note
    assert_match "Pre-Meal and Workout use the ranges above",
                 tree("loop").section("adjust").note
  end

  test "a row type nobody has heard of is refused at boot" do
    assert_raises ArgumentError do
      Therapy::Row.new(id: :x, name: "X", type: "slider", section: "devices")
    end
  end
end
