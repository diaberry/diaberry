require "test_helper"

# The .berry format is a list (SPEC §8.12): what goes in the file, and for
# everything that does not, the reason. These tests hold that list against the
# database itself, so a table or a column added without a decision fails here
# instead of quietly missing from every file made after it.
class BerryRecordsTest < ActiveSupport::TestCase
  TABLES = ActiveRecord::Base.connection.tables.freeze

  test "every table is a record or is left out on purpose" do
    decided = Berry::RECORDS.filter_map(&:table) + TABLES.select { Berry.left_out?(it) }

    assert_empty TABLES - decided,
                 "These tables are in neither Berry::RECORDS nor Berry::LEFT_OUT. Decide each: " \
                 "does it belong in a file that moves a diary house?"
  end

  test "no table is both in the file and left out" do
    assert_empty Berry::RECORDS.filter_map(&:table) & Berry::LEFT_OUT.keys
  end

  test "nothing is left out, or carried, that is not a table" do
    assert_empty Berry::LEFT_OUT.keys - TABLES, "a stale line in Berry::LEFT_OUT"
    assert_empty Berry::RECORDS.filter_map(&:table) - TABLES
  end

  test "a type is named once" do
    types = Berry::RECORDS.map(&:type)

    assert_equal types.uniq, types
    assert_equal types.length, Berry::BY_TYPE.length
  end

  test "every column of a table in the file is carried, or has a reason it is not" do
    Berry::RECORDS.select(&:model).each do |record|
      carried = record.columns.keys.map(&:to_s)
      skipped = record.skipped.keys.map(&:to_s)

      assert_empty carried & skipped, "#{record.type}: a column cannot be carried and skipped"
      assert_empty record.model.column_names - carried - skipped,
                   "#{record.type}: columns with no decision. Carry them in Berry::RECORDS or " \
                   "say why not in `skipped`."
      assert_empty (carried + skipped) - record.model.column_names,
                   "#{record.type}: names a column the table does not have"
    end
  end

  test "a skipped column always says why" do
    Berry::RECORDS.each do |record|
      record.skipped.each { |name, reason| assert_predicate reason, :present?, "#{record.type}.#{name}" }
    end
    Berry::LEFT_OUT.each { |table, reason| assert_predicate reason, :present?, table }
  end

  # The file says the type each column is written as; a mismatch would write a
  # number where the reader expects a time.
  test "each column is written as the type the model reads it as" do
    seen = { text: :string, string: :string, integer: :integer, float: :float, boolean: :boolean,
             date: :date, datetime: :time, json: :json }
    # Serialized through a JSON coder before it is sealed, so the model hands
    # back an object although the column is text.
    objects = [ [ "basal_profiles", "document" ] ]

    Berry::RECORDS.select(&:model).each do |record|
      record.columns.each_value do |column|
        expected = objects.include?([ record.table, column.name.to_s ]) ? :json : seen.fetch(record.model.type_for_attribute(column.name).type)
        assert_equal expected, column.type, "#{record.type}.#{column.name}"
      end
    end
  end

  # What a restore validates is what the database would refuse, so the two
  # lists cannot be allowed to drift (rule 3: the chunked write cannot be rolled
  # back as a whole, so the check pass has to catch a bad value first).
  test "the allowed values of a column are exactly what its CHECK constraint allows" do
    Berry::RECORDS.select(&:model).each do |record|
      constraints = ActiveRecord::Base.connection.check_constraints(record.table).map(&:expression)

      record.columns.each_value.select(&:values).each do |column|
        allowed = constraints.filter_map { allowed_by(it, column.name) }.first
        next if allowed.nil? # the model validates it; the database does not

        assert_equal allowed.map(&:to_s).sort, column.values.map(&:to_s).sort, "#{record.type}.#{column.name}"
      end
    end
  end

  test "every CHECK constraint on a carried column has its values in the registry" do
    Berry::RECORDS.select(&:model).each do |record|
      ActiveRecord::Base.connection.check_constraints(record.table).map(&:expression).each do |expression|
        record.columns.each_value do |column|
          next unless allowed_by(expression, column.name)

          assert_predicate column.values, :present?,
                           "#{record.type}.#{column.name} has a CHECK constraint the check pass would not enforce"
        end
      end
    end
  end

  # A table that is written again whole is refused before anything is written
  # when two rows would share a key the database insists be unique.
  test "a record's unique keys are the unique indexes of its table" do
    Berry::RECORDS.select(&:authored?).each do |record|
      indexes = ActiveRecord::Base.connection.indexes(record.table).select(&:unique).map do |index|
        index.columns.is_a?(String) ? [ index.columns[/LOWER\((\w+)\)/i, 1] ] : index.columns
      end

      assert_equal indexes.sort, record.unique.map { |columns| columns.map(&:to_s) }.sort, record.type
    end
  end

  test "a record's references are the foreign keys of its table, and nothing else" do
    tables = Berry::RECORDS.index_by(&:table)

    Berry::RECORDS.select(&:authored?).each do |record|
      keys = ActiveRecord::Base.connection.foreign_keys(record.table)
      declared = keys.to_h { |key| [ key.column.to_sym, tables.fetch(key.to_table).type ] }

      assert_equal declared, record.references, record.type
    end
  end

  # T20: the erase list and this one are two answers to "what is a diary", and
  # they must not disagree.
  test "the erase list and the file agree on what a diary is" do
    erased = Account::ERASED_IN_ORDER.map(&:table_name)
    in_the_file = Berry::RECORDS.filter_map(&:table)

    assert_empty erased - in_the_file - Berry::LEFT_OUT.keys,
                 "erased by Account.erase!, but neither carried nor left out of a .berry"
    assert_empty in_the_file - erased, "carried in a .berry, but Account.erase! would leave it behind"
  end

  test "nothing that unlocks the account or the followers is ever a record" do
    keys = %w[ passkeys devices shares reveal_links upload_credentials nightscout_connections ]

    assert_empty keys & Berry::RECORDS.filter_map(&:table)
    assert_equal keys, keys & Berry::LEFT_OUT.keys
    profile = Berry::BY_TYPE.fetch("profile")
    assert_empty %i[ aid_app source_mode webauthn_id recovery_nonce authenticated_at ] & profile.columns.keys
  end

  test "the small records come first and the three big collections last" do
    types = Berry::RECORDS.map(&:type)

    assert_equal %w[ profile avatar ], types.first(2)
    assert_equal %w[ treatment on_board_sample reading ], types.last(3)
  end

  private

  # The values a constraint of the form `column IN (...)` allows, or nil when
  # the expression says nothing about that column.
  def allowed_by(expression, name)
    list = expression[/(?:\A|\s)#{name}\s+IN\s*\(([^)]*)\)/i, 1] or return nil
    list.scan(/'([^']*)'|(\d+)/).map { |text, number| text || number.to_i }
  end
end
