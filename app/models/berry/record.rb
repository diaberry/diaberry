module Berry
  # One kind of line in the file: its `t`, the table it comes from and how it
  # lands on arrival (SPEC §8.12).
  #
  # `mode` says what a restore does with it. `:replace` is written by hand, so
  # the table is cleared and the file's rows go in with their own ids. `:add` is
  # a machine's, so a row is inserted only if its `source_uid` is not there, and
  # nothing is ever deleted. `:fields` is the account itself, of which only the
  # profile is taken, and `:attachment` is the photo.
  #
  # `columns` is what the file carries, each with the type it is written as:
  # a column is `:string`, `:integer`, `:float`, `:boolean`, `:date`, `:time` or
  # `:json`, or `[type, allowed values]` when the database refuses anything
  # else. `skipped` is every other column of the table, with the reason.
  #
  # `unique` and `references` are the rest of what the database insists on for a
  # table that is written again whole, so a file that would break one is refused
  # before anything is written: sets of columns no two rows may share, and
  # columns that point at another record's `id`.
  Record = Data.define(:type, :model, :mode, :columns, :skipped, :order, :cursor, :unique, :references) do
    def initialize(type:, model:, mode:, columns:, skipped: {}, order: nil, cursor: nil, unique: [], references: {})
      super(type: type, model: model, mode: mode, skipped: skipped, order: order, cursor: cursor,
            unique: unique, references: references,
            columns: columns.to_h { |name, kind| [ name, Column.new(name, *Array(kind)) ] }.freeze)
    end

    def table = model&.table_name
    def authored? = mode == :replace
    def machine? = mode == :add

    # Profile and photo: one line at most, and a file without the profile is
    # not a whole file.
    def single? = %i[fields attachment].include?(mode)

    # What the file's attributes become, read against the table: every column
    # the format names, cast to its type and checked against the values the
    # database allows. A column the file leaves out takes the table's default,
    # and is refused when the table has none to give. A key the format does not
    # name is dropped here, which is the whole of "unknown fields are ignored".
    # Nothing in the file is used as a method or a column name.
    def coerce(attributes, now: Time.current)
      columns.each_value.to_h do |column|
        [ column.name, cast(column, attributes, now) ]
      end
    end

    private

    def cast(column, attributes, now)
      key = column.name.to_s
      known = model&.columns_hash&.[](key)

      if attributes.key?(key)
        value = attributes[key]
        known&.null && value.nil? ? nil : column.cast(value)
      elsif %w[created_at updated_at].include?(key)
        # A row that says nothing of when it was written was written now.
        now
      elsif known && (known.null || !known.default.nil?)
        model.column_defaults[key]
      else
        raise Refused.new(:invalid, detail: column.name)
      end
    end
  end

  # `values` is nil when any value of the type will do.
  class Column < Data.define(:name, :type, :values)
    def initialize(name:, type:, values: nil) = super

    INT64 = (-2**63...2**63)
    DATE = /\A\d{4}-\d\d-\d\d\z/
    TIME = /\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{1,9})?(?:Z|[+-]\d\d:\d\d)\z/

    # The value as Ruby holds it, or a refusal naming this column and never the
    # value: what a file says is not something to print back.
    def cast(value)
      cast = case type
      when :string then string(value)
      when :integer then integer(value)
      when :float then float(value)
      when :boolean then boolean(value)
      when :date then date(value)
      when :time then time(value)
      when :json then value
      end
      raise bad unless values.nil? || values.include?(cast)

      cast
    end

    private

    def bad = Refused.new(:invalid, detail: name)

    def string(value) = value.is_a?(String) && value.valid_encoding? ? value : raise(bad)

    def integer(value) = value.is_a?(Integer) && INT64.cover?(value) ? value : raise(bad)

    def float(value)
      raise bad unless value.is_a?(Integer) || value.is_a?(Float)

      float = value.to_f
      float.finite? ? float : raise(bad)
    end

    def boolean(value) = [ true, false ].include?(value) ? value : raise(bad)

    def date(value)
      raise bad unless value.is_a?(String) && DATE.match?(value)

      Date.strptime(value, "%Y-%m-%d")
    rescue Date::Error
      raise bad
    end

    # ISO-8601 with its zone written out. Ruby's own parser would take an
    # instant with none and read it on the server's clock.
    def time(value)
      raise bad unless value.is_a?(String) && TIME.match?(value)

      Time.iso8601(value).utc
    rescue ArgumentError
      raise bad
    end
  end
end
