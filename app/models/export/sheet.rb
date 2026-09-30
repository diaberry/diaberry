module Export
  # One spreadsheet in the zip: a header, then a row per record, oldest first,
  # written straight into the entry as the database yields them so memory stays
  # flat whether the span is a fortnight or five years (SPEC §8.8.6, §11.3).
  #
  # A subclass says its NAME, its COLUMNS, the CURSOR that is also its order,
  # the `records` it reads and the `cells` one record becomes.
  class Sheet
    BATCH = 5_000

    def initialize(from:, zones:, units:)
      @from = from
      @moment = Moment.new(zones)
      @units = units
    end

    def write_to(sink)
      sink << Row.line(self.class::COLUMNS)
      # Batching walks the cursor columns, so the cursor IS the output order: a
      # scoped .order would be silently discarded by find_each. (day, time, id)
      # keeps the file chronological, keeps a bolus and an SMB that share a
      # minute in a stable order, and rides each table's (day, time) index;
      # id order would come out in import order, which the backfill wrote
      # newest-window-first.
      relation.find_each(batch_size: BATCH, cursor: self.class::CURSOR, order: :asc) do |record|
        sink << Row.line(cells(record))
      end
    end

    private

    def relation = @from ? records.where(day: @from..) : records

    def unit_label = @unit_label ||= Glucose::Units.label(@units)

    # Plain text, without the picture a preset's name may carry (Export::Label).
    def label(row) = Label.plain(row.label)

    # A glucose value, or an empty cell where there is none: `format` says "—"
    # for nil, which would be text in a column of numbers.
    def glucose(mgdl) = mgdl.nil? ? nil : Glucose::Units.format(mgdl, units: @units)
  end
end
