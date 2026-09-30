class ReadWeightedAverageAsANumber < ActiveRecord::Migration[8.1]
  # Trio's Weighted Average of TDD is a per cent with no switch on it. The row
  # was first written as a toggle with a number under it, so a sheet holds
  # `{"on" => false, "val" => 35}` where the phone holds 0.35 — and it now
  # holds the number, the way every other ratio row does.
  #
  # The switch had no counterpart on the phone, so it is dropped rather than
  # read: whatever number was under it is the value. The log's old and new
  # values are turned the same way, or the timeline would print an object where
  # a percentage belongs.
  KEY = "algo/wtdd".freeze

  def up
    settings = Therapy::Setting.where(key: KEY).select { it.data.is_a?(Hash) }
    settings.each { |setting| setting.update!(data: number_in(setting.data)) }

    changes = Therapy::Change.where(setting_key: KEY)
    changes.each do |change|
      old_data = change.old_data
      new_data = change.new_data
      next unless old_data.is_a?(Hash) || new_data.is_a?(Hash)

      change.old_data = number_in(old_data) if old_data.is_a?(Hash)
      change.new_data = number_in(new_data) if new_data.is_a?(Hash)
      change.save!
    end

    say "read #{settings.length} weighted averages and #{changes.length} log lines as numbers"
  end

  # The switch is gone for good; a number reads back as itself.
  def down
    say "nothing to undo: the number is what the phone shows"
  end

  private

  # Whole per cent in the pair, a fraction in the row.
  def number_in(pair)
    percent = pair["val"]
    percent.nil? ? 0.35 : (percent.to_f / 100).round(2)
  end
end
