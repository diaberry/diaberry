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
  Record = Data.define(:type, :model, :mode, :columns, :skipped, :order, :cursor) do
    def initialize(type:, model:, mode:, columns:, skipped: {}, order: nil, cursor: nil)
      super(type: type, model: model, mode: mode, skipped: skipped, order: order, cursor: cursor,
            columns: columns.to_h { |name, kind| [ name, Column.new(name, *Array(kind)) ] }.freeze)
    end

    def table = model&.table_name
    def authored? = mode == :replace
    def machine? = mode == :add
  end

  # `values` is nil when any value of the type will do.
  Column = Data.define(:name, :type, :values) do
    def initialize(name:, type:, values: nil) = super
  end
end
