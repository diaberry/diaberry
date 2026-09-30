class MergeTrioTogglesAndTheirNumbers < ActiveRecord::Migration[8.1]
  # Two of Trio's rows are a switch with the number it holds inside the same
  # row: Enable SMB With High Glucose (and its High Glucose Target) and Use
  # Custom Peak Time (and its Insulin Peak Time). The sheet drew each as two —
  # a switch, and a child row for the number — and now draws each as one, the
  # way it already draws Override Target: `{"on" => true, "val" => 110}`.
  #
  # The switch's row keeps its id, so its value and history stay where they
  # were, and takes the number under it. The number's row is left in the
  # database, unread, like any row a tree has dropped — but its history is not
  # left behind: an entry that said "High Glucose Target 110 → 120" is re-filed
  # under the merged row and reads as the same change. The switch was not
  # recorded alongside the number, so the entry takes the switch as it stands
  # now; the log never said what it was then.
  PAIRS = [
    [ "algo/smbhigh", "algo/smbhightgt", 110 ],
    [ "algo/peak", "algo/peakmin", 75 ]
  ].freeze

  def up
    merged = 0
    Therapy::Sheet.where(aid_app: "trio").find_each do |sheet|
      PAIRS.each { |flag, number, fallback| merged += 1 if merge(sheet, flag, number, fallback) }
    end
    say "merged #{merged} switch-and-number rows"
  end

  def down
    say "nothing to undo: the merged row holds the switch and the number"
  end

  private

  def merge(sheet, flag_key, number_key, fallback)
    flag = sheet.setting(flag_key)
    return false unless flag && [ true, false ].include?(flag.data)

    number = sheet.setting(number_key)
    held = number&.data.is_a?(Numeric) ? number.data : fallback
    state = [ flag, number ].compact.any?(&:own?) ? "own" : flag.state
    on = flag.data

    flag.update!(data: { "on" => on, "val" => held }, state: state)
    convert_log(sheet, flag_key, number_key, on, held)
    true
  end

  def convert_log(sheet, flag_key, number_key, on, held)
    sheet.entries.where(setting_key: flag_key).find_each do |entry|
      entry.old_data = { "on" => entry.old_data, "val" => held } if [ true, false ].include?(entry.old_data)
      entry.new_data = { "on" => entry.new_data, "val" => held } if [ true, false ].include?(entry.new_data)
      entry.save! if entry.changed?
    end

    sheet.entries.where(setting_key: number_key).find_each do |entry|
      entry.old_data = { "on" => on, "val" => entry.old_data } if entry.old_data.is_a?(Numeric)
      entry.new_data = { "on" => on, "val" => entry.new_data } if entry.new_data.is_a?(Numeric)
      entry.setting_key = flag_key
      entry.save!
    end
  end
end
