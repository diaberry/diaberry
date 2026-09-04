# Ignore, with an expiry (SPEC §3.22, §8.4.2). A pattern the person has read
# and decided about should stop asking, but a pattern that stops being true and
# then starts again is news — so an ignore lasts a season rather than forever,
# and a second one lasts a year.
#
# Keyed on `(rule, subject)`, because a rule can be about more than one thing:
# ignoring "you run high in the afternoon" must not silence the same rule when
# it starts firing about the evenings. `subject` is the empty string for the
# rules that can only be about one thing, which is why it is not nullable —
# NULL would not take part in the unique index.
class CreatePatternMutes < ActiveRecord::Migration[8.1]
  def change
    create_table :pattern_mutes do |t|
      t.string :rule, null: false
      t.string :subject, null: false, default: ""
      t.date :muted_until, null: false

      t.timestamps
    end

    add_index :pattern_mutes, [ :rule, :subject ], unique: true
  end
end
