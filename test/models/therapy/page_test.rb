require "test_helper"

# What is on the sheet right now (SPEC §8.11.1, §8.11.2): a row the phone does
# not draw is not drawn, and a screen the phone does not have is not a section.
# AndroidAPS is where it matters most, because Simple Mode ships on and takes
# whole screens off the phone.
class Therapy::PageTest < ActiveSupport::TestCase
  setup do
    Current.user = create_user(aid_app: "androidaps")
    @sheet = Therapy::Sheet.current
  end

  def set(key, value) = @sheet.setting(key).update!(data: value, state: "own")

  def page = Therapy::Page.new(@sheet.reload, units: "mgdl")

  def section_ids = page.sections.map(&:id)

  def names(section_id)
    page.sections.find { it.id == section_id }.groups.flat_map(&:rows).map(&:name)
  end

  def advanced_off
    set("general/simple", false)
  end

  test "Simple Mode, which ships on, leaves a sheet of what the phone lets the user change" do
    assert_equal %w[general devices profile safety absorb], section_ids

    assert_equal [ "Meal max absorption time" ], names("absorb")
    assert_equal [ "Patient type", "Max allowed bolus", "Max allowed carbs" ], names("safety")
    assert_includes names("devices"), "Sensitivity detection"
  end

  test "with Simple Mode off every screen is there" do
    advanced_off

    assert_equal %w[general devices profile adjust safety loop algo absorb], section_ids
    assert_equal 6, names("adjust").length
    assert_equal [ "Minimal request change" ], names("loop")
  end

  test "Max basal and Max IOB are not offered under Simple Mode, which calculates them" do
    assert_not_includes section_ids, "algo"

    advanced_off

    assert_includes names("algo"), "Max U/h a Temp Basal can be set to"
    assert_includes names("algo"), "Maximum total IOB OpenAPS can't go over"
  end

  test "Dynamic ISF swaps Autosens for its own rows, as the phone does" do
    advanced_off
    assert_includes names("algo"), "Use Autosens feature"
    assert_not_includes names("algo"), "DynamicISF Adjustment Factor"
    assert_includes names("algo"), "Sensitivity raises target"

    set("algo/dynisf", true)

    assert_not_includes names("algo"), "Use Autosens feature"
    assert_includes names("algo"), "DynamicISF Adjustment Factor"
    assert_includes names("algo"), "BG level below which low glucose suspend occurs"
    assert_not_includes names("algo"), "Sensitivity raises target",
                        "its ratio is off, so there is no target for it to move"

    set("algo/dynsens", true)

    assert_includes names("algo"), "Sensitivity raises target"
  end

  test "Sensitivity raises and lowers target only while Autosens is on" do
    advanced_off
    set("algo/useas", false)

    assert_not_includes names("algo"), "Sensitivity raises target"
    assert_not_includes names("algo"), "Resistance lowers target"
  end

  test "turning SMB off takes its own rows with it" do
    advanced_off
    set("devices/cgm", "BYODA")
    assert_includes names("algo"), "Enable SMB always"
    assert_includes names("algo"), "How frequently SMBs will be given"

    set("algo/smb", false)

    assert_includes names("algo"), "Enable SMB"
    %w[Enable\ SMB\ always How\ frequently\ SMBs\ will\ be\ given Enable\ SMB\ with\ high\ temp\ targets
       Max\ minutes\ of\ basal\ to\ limit\ SMB\ to].each do |name|
      assert_not_includes names("algo"), name
    end
  end

  test "UAM's own minutes need UAM" do
    advanced_off
    assert_includes names("algo"), "Max minutes of basal to limit SMB to for UAM"

    set("algo/uam", false)

    assert_not_includes names("algo"), "Max minutes of basal to limit SMB to for UAM"
  end

  # `OpenAPSSMBPlugin#preprocessPreferences`: with a source that can filter, SMB
  # always makes the other three redundant; with one that cannot, it is not
  # offered at all and the other two always are.
  test "SMB always replaces the others where the BG source can filter" do
    advanced_off
    set("devices/cgm", "BYODA")

    assert_includes names("algo"), "Enable SMB always"
    assert_not_includes names("algo"), "Enable SMB with COB"
    assert_not_includes names("algo"), "Enable SMB after carbs"

    set("algo/smbalways", false)

    assert_includes names("algo"), "Enable SMB with COB"
    assert_includes names("algo"), "Enable SMB with temp targets"
    assert_includes names("algo"), "Enable SMB after carbs"
  end

  test "a BG source that cannot filter is never offered SMB always or after carbs" do
    advanced_off
    set("devices/cgm", "Glunovo")

    assert_not_includes names("algo"), "Enable SMB always"
    assert_not_includes names("algo"), "Enable SMB after carbs"
    assert_includes names("algo"), "Enable SMB with COB", "even though always ships on"
    assert_includes names("algo"), "Enable SMB with temp targets"
  end

  test "a BG source nobody has chosen yet is assumed to filter" do
    advanced_off

    assert_includes names("algo"), "Enable SMB always"
  end

  test "Absorption settings follow the Sensitivity plugin" do
    advanced_off
    assert_equal [ "min_5m_carbimpact", "Meal max absorption time", "Max autosens ratio",
                   "Min autosens ratio" ],
                 names("absorb")

    set("devices/sens", "AAPS")

    assert_equal [ "Meal max absorption time", "Interval for autosens", "Max autosens ratio",
                   "Min autosens ratio" ],
                 names("absorb")
    keys = page.sections.find { it.id == "absorb" }.groups.first.rows.map(&:key)
    assert_includes keys, "absorb/maxabs"
    assert_not_includes keys, "absorb/abscut"
  end

  test "Peak Time is there only for the Free-Peak insulin" do
    assert_not_includes names("devices"), "Peak Time"

    set("devices/insulin", "Lyumjev")
    assert_not_includes names("devices"), "Peak Time"

    set("devices/insulin", "Free-Peak Oref")
    assert_includes names("devices"), "Peak Time"
  end

  test "a hidden row keeps what was written in it" do
    advanced_off
    set("algo/maxiob", 12)

    set("general/simple", true)
    assert_not_includes section_ids, "algo"

    set("general/simple", false)
    assert_equal 12, @sheet.setting("algo/maxiob").data
  end

  test "the first run does not count a row the phone is not drawing" do
    section = page.sections.find { it.id == "absorb" }

    assert_equal 1, section.groups.flat_map(&:rows).length
    assert_equal "1 to check", section.count, "one row, standing on the phone's own number"
    assert_equal "Meal max absorption time matches", section.keep_label
  end

  test "Trio's conditional rows still work as they did" do
    Current.user.update!(aid_app: "trio")
    sheet = Therapy::Sheet.current
    shown = ->(sheet) { Therapy::Page.new(sheet.reload, units: "mgdl").sections.flat_map { it.groups.flat_map(&:rows) }.map(&:name) }

    assert_includes shown.(sheet), "Enable SMB With COB"
    sheet.setting("algo/smbalways").update!(data: true, state: "own")
    assert_not_includes shown.(sheet), "Enable SMB With COB"
  end
end
