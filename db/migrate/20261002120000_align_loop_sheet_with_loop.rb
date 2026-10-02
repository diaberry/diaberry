class AlignLoopSheetWithLoop < ActiveRecord::Migration[8.1]
  # The Loop sheet was written against a reading of Loop that did not match
  # what a Loop user holds in their hand, and a sheet already saved carries the
  # old answers:
  #
  # - **Devices** are spelled the way Loop's Settings screen prints them: a
  #   pod is "Omnipod Classic" (never "Eros"), a G6 is "Dexcom G6", and the
  #   insulin type is "Novolog (insulin aspart)". A name that has no single
  #   answer now ("Dexcom G6 / ONE / G5", "Medtronic 515/715") is left as it
  #   was written, which the sheet reads as an `Other…` the user typed.
  # - **A preset's Target Range** is a low and a high, where the draft held one
  #   number under its switch. One number reads as the same number twice.
  # - **A preset's Duration** is Enable Indefinitely and, if that is off, a
  #   length in quarter hours — the way Trio's already was — where the draft
  #   held one of six chips.
  #
  # Every row keeps its id, because the id is the key the value and its history
  # sit under. The standing value is converted here and so is the log, where it
  # can be: a duration of "Indefinite" stays that word in the log and reads as
  # it was written. Workout Range and Insulin Model are no longer on the tree.
  # They are left in the database, unread, as every removed row is.
  INSULIN_TYPES = { "Novolog" => "Novolog (insulin aspart)",
                    "Humalog" => "Humalog (insulin lispro)",
                    "Apidra" => "Apidra (insulin glulisine)" }.freeze
  PUMPS = { "Omnipod Eros" => "Omnipod Classic" }.freeze
  CGMS = { "Dexcom G7 / ONE+" => "Dexcom G7",
           "Dexcom G6 / ONE / G5" => "Dexcom G6",
           "Dexcom Share (follower)" => "Dexcom Share" }.freeze
  DEVICES = { "devices/pump" => PUMPS, "devices/cgm" => CGMS,
              "devices/insulintype" => INSULIN_TYPES }.freeze

  CHIPS = { "30 min" => 30, "1 h" => 60, "2 h" => 120, "4 h" => 240, "8 h" => 480 }.freeze
  DEFAULT_DURATION = 60
  QUARTER_HOUR = 15
  LONGEST = 1425

  def up
    sheet = Therapy::Sheet.find_by(aid_app: "loop")
    return say("no Loop sheet to align") if sheet.nil?

    Therapy::Seed.fill(sheet)
    DEVICES.each { |key, names| rename(sheet, key, names) }

    presets = sheet.presets.where(kind: "preset").to_a
    presets.each { |preset| convert(preset) }
    presets.each { |preset| convert_log(preset) }

    say "aligned the Loop sheet and #{presets.length} presets"
  end

  # The old answers cannot be told from the new ones once a preset has been
  # edited under the new form, and nothing was lost by the way up.
  def down
    say "nothing to undo: the new answers hold everything the old ones did"
  end

  private

  def rename(sheet, key, names)
    setting = sheet.setting(key)
    setting.update!(data: names[setting.data]) if setting && names.key?(setting.data)

    sheet.entries.where(setting_key: key).find_each do |entry|
      entry.old_data = names[entry.old_data] if names.key?(entry.old_data)
      entry.new_data = names[entry.new_data] if names.key?(entry.new_data)
      entry.save! if entry.changed?
    end
  end

  def convert(preset)
    Therapy::Seed.top_up_preset(preset)
    rows = preset.settings.index_by { it.key.split("/").last }

    target = rows["tgt"]
    target.update!(data: pair(target.data)) if target

    duration(rows["dur"], rows["indef"])
  end

  # `{ on:, val: 6.0 }` becomes `{ on:, val: [6.0, 6.0] }`; anything already a
  # pair is left alone.
  def pair(data)
    return data unless data.is_a?(Hash) && data["val"].is_a?(Numeric)

    data.merge("val" => [ data["val"], data["val"] ])
  end

  def duration(dur, indef)
    return unless dur && dur.data.is_a?(String)

    minutes = minutes_in(dur.data)
    dur.update!(data: minutes || DEFAULT_DURATION)
    indef&.update!(data: minutes.nil?)
  end

  # "2 h", "45 min", "1 h 30 m" — a chip, or something typed under Other…, in
  # minutes and on Loop's quarter-hour grid. Nil for anything that is not a
  # length, which is how "Indefinite" is told from the rest.
  def minutes_in(text)
    return CHIPS[text] if CHIPS.key?(text)

    found = text.strip.match(/\A(?:(\d+)\s*h)?\s*(?:(\d+)\s*m(?:in)?)?\z/i)
    return nil if found.nil? || (found[1].nil? && found[2].nil?)

    total = found[1].to_i * 60 + found[2].to_i
    ((total / QUARTER_HOUR.to_f).round * QUARTER_HOUR).clamp(QUARTER_HOUR, LONGEST)
  end

  def convert_log(preset)
    keys = %w[tgt dur].index_with { preset.setting_key(it) }
    Therapy::Change.where(setting_key: keys.values).find_each do |change|
      if change.setting_key == keys["tgt"]
        change.old_data = pair(change.old_data)
        change.new_data = pair(change.new_data)
      else
        change.old_data = minutes_in(change.old_data) || change.old_data if change.old_data.is_a?(String)
        change.new_data = minutes_in(change.new_data) || change.new_data if change.new_data.is_a?(String)
      end
      change.save! if change.changed?
    end
  end
end
