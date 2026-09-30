# Taking your data with you. Both downloads stream: memory stays flat whether
# the export covers a fortnight or five years (SPEC §8.8.6, §11.3).
class ExportController < ApplicationController
  include FreshPasskey

  # The archive is the one thing here that can be carried off, so it is asked
  # for with the device in your hand (SPEC §6.1).
  before_action :require_fresh_passkey

  SPANS = { "14" => "2 weeks", "30" => "1 month", "90" => "3 months",
            "180" => "6 months", "365" => "12 months", "all" => "Everything" }.freeze

  BATCH = Export::Sheet::BATCH

  SHEETS = [ Export::Readings, Export::Treatments, Export::Insulin, Export::Carbs ].freeze

  # A zip of spreadsheets, each deflated as it is written: a README that says
  # what they are, then readings, treatments, insulin and carbs (SPEC §8.8.6).
  def csv
    # Resolved once, not once per row: a five-year export is half a million
    # rows. Every file writes its times on the clock that was on the wall then,
    # and names that clock (SPEC §4.4, §8.8): "07:30" in Tokyo and "07:30" in
    # Oslo are not the same breakfast.
    zones = Current.zones
    since = from
    zip_stream do |zip|
      zip.write_deflated_file("README.txt") { |sink| sink << Export::Readme.text(unit: unit_label) }
      SHEETS.each do |sheet|
        zip.write_deflated_file(sheet::NAME) do |sink|
          sheet.new(from: since, zones: zones, units: units).write_to(sink)
        end
      end
    end
  end

  # Everything Diaberry holds, except the Nightscout secret and the passkeys —
  # neither is yours to carry anywhere else.
  def json
    stream("json", "application/json") do |out|
      out << %({"exported_at":#{Time.current.iso8601.to_json},)
      out << %("app":"Diaberry #{Diaberry::VERSION}",)
      out << %("profile":#{profile_json},)
      out << %("time_zones":#{time_zones_json},)
      write_collection(out, "readings", scope: readings,
                                        cursor: [ :day, :measured_at, :id ]) { |reading| reading_json(reading) }
      out << ","
      write_collection(out, "treatments", scope: treatments,
                                          cursor: [ :day, :occurred_at, :id ]) { |row| treatment_json(row) }
      out << ","
      write_collection(out, "on_board_samples", scope: on_board_samples,
                                                cursor: [ :day, :sampled_at, :id ]) { |row| on_board_json(row) }
      out << ","
      out << %("basal_profiles":#{profiles_json},)
      out << %("tags":#{tags_json},)
      out << %("questions":#{questions_json},)
      out << %("appointments":#{appointments_json},)
      out << %("reports":#{reports_json}})
    end
  end

  private

  # The buttons are far down a long page, and a sentence at the top would be a
  # scroll away from the thing that was pressed. Back to the section, on the
  # span that was picked, with the sentence under the buttons: a section-scoped
  # flash, the way the source panel speaks in its own place (SPEC §8.8).
  def refuse_without_passkey
    redirect_to profile_path(span: span, anchor: "export"), flash: { export_error: passkey_refusal }
  end

  # An Enumerator body: Rack pulls one chunk at a time, so memory stays flat
  # whether this is a fortnight or five years. ActionController::Live would run
  # the action in its own thread, which this does not need.
  def stream(extension, type)
    response.headers["Content-Type"] = type
    response.headers["Content-Disposition"] =
      ActionDispatch::Http::ContentDisposition.format(disposition: "attachment",
                                                      filename: filename(extension))
    response.headers["X-Accel-Buffering"] = "no"
    response.headers["Cache-Control"] = "no-store"

    self.response_body = Enumerator.new { |out| yield(out) }
  end

  # The same streaming, for a zip: zip_kit hands the block a Streamer and sends
  # each entry out as it is deflated, so memory is flat here too. It files the
  # response under a public: false cache control, which Rails turns into
  # "private" and, since never_store_health_data writes that hash as well,
  # discards a hand-set no-store on the way out. Directives Rails does not model
  # go in `extras`, which it prints as given. no-transform is the one
  # Rack::Deflater (config/application.rb) honours: without it the zip would be
  # gzipped a second time, for nothing.
  def zip_stream(&block)
    zip_kit_stream(filename: filename("zip"), type: "application/zip", &block)
    response.cache_control.replace(extras: %w[no-store no-transform])
  end

  def units = @units ||= Current.user.units
  def unit_label = @unit_label ||= Glucose::Units.label(units)

  def span = params[:span].presence_in(SPANS.keys) || "90"

  def from
    return nil if span == "all"
    Current.today - (span.to_i - 1)
  end

  # Batching walks the cursor columns, so the cursor IS the output order — a
  # scoped .order would be silently discarded by find_each. (day, time, id)
  # keeps the file chronological and rides each table's (day, time) index;
  # id order would come out in import order, which the backfill wrote
  # newest-window-first.
  def readings
    from ? GlucoseReading.where(day: from..) : GlucoseReading.all
  end

  def treatments
    from ? Treatment.where(day: from..) : Treatment.all
  end

  def on_board_samples
    from ? OnBoardSample.where(day: from..) : OnBoardSample.all
  end

  # Written a batch at a time so the response never holds the whole set.
  def write_collection(out, key, scope:, cursor:)
    out << %("#{key}":[)
    first = true
    scope.find_each(batch_size: BATCH, cursor: cursor, order: :asc) do |record|
      out << "," unless first
      first = false
      out << yield(record)
    end
    out << "]"
  end

  def reading_json(reading)
    {
      measured_at: reading.measured_at.iso8601,
      day: reading.day.iso8601,
      value: Glucose::Units.display(reading.value_mgdl, units: units),
      unit: unit_label,
      value_mgdl: reading.value_mgdl,
      trend: reading.trend
    }.to_json
  end

  def treatment_json(row)
    {
      occurred_at: row.occurred_at.iso8601, day: row.day.iso8601, kind: row.kind,
      insulin: row.insulin, carbs: row.carbs, rate: row.rate,
      duration_min: row.duration_min, automatic: row.automatic, label: row.label
    }.to_json
  end

  # What the loop said was on board, as it said it — including the negative
  # IOB no reconstruction could produce (SPEC §5.8). Full portability means
  # this leaves with everything else.
  def on_board_json(row)
    {
      sampled_at: row.sampled_at.iso8601, day: row.day.iso8601,
      iob: row.iob, basal_iob: row.basal_iob, bolus_iob: row.bolus_iob,
      cob: row.cob, device: row.device
    }.to_json
  end

  # Which clock, when (SPEC §3.23): the homes and trips the days are filed by,
  # so the `day` on every row above can be read back.
  def time_zones_json
    ZonePeriod.all.sort_by { it.starts_at || Time.at(0) }.map do |period|
      { kind: period.kind, city: period.city, zone: period.zone,
        starts_at: period.starts_at&.iso8601, ends_at: period.ends_at&.iso8601 }
    end.to_json
  end

  def profile_json
    user = Current.user
    {
      name: user.name, date_of_birth: user.date_of_birth&.iso8601,
      diagnosed_on: user.diagnosed_on&.iso8601,
      units: user.units, timezone: user.timezone,
      target_low: Glucose::Units.display(user.low_mgdl, units: units),
      target_high: Glucose::Units.display(user.high_mgdl, units: units),
      nightscout_url: user.nightscout_connection&.url
    }.to_json
  end

  # One query, and bounded to the requested span like readings and treatments —
  # a two-week export should not carry five years of tag days.
  # Shares are deliberately absent, here and in the README's list. They are
  # credentials, not the record: a copy of your export should not be a set of
  # working keys to your glucose (SPEC §8.8 item 6).
  #
  # The therapy settings the loop runs on. A handful of rows however long the
  # history, so no cursor: the whole document goes, because the ratios and the
  # targets are the half no basal schedule can be read back into (SPEC §3.6).
  # The devicestatus ring buffer is deliberately not here - a two-hour cache is
  # not part of anybody's record.
  def profiles_json
    BasalProfile.order(:starts_at).map do |profile|
      { starts_at: profile.starts_at.utc.iso8601, source_uid: profile.source_uid,
        schedule: profile.schedule, document: profile.document }
    end.to_json
  end

  def tags_json
    scope = from ? DayTag.where(day: from..) : DayTag.all
    days_by_tag = scope.joins(:tag).order(:day).pluck("tags.name", :day).group_by(&:first)
    Tag.ordered.map do |tag|
      { name: tag.name, days: (days_by_tag[tag.name] || []).map { it.last.iso8601 } }
    end.to_json
  end

  def questions_json
    Question.ordered.map { { text: it.text, done: it.done } }.to_json
  end

  def appointments_json
    Appointment.newest_first.map do |visit|
      { visited_on: visit.visited_on.iso8601, period: visit.period_label,
        stats: visit.stats_snapshot, questions: visit.question_lines,
        agreed: visit.agreed_text }
    end.to_json
  end

  def reports_json
    Report.newest_first.map do |report|
      { title: report.title, preset: report.preset, sections: report.toggles,
        period_start: report.period_start.iso8601, period_end: report.period_end.iso8601,
        made_at: report.created_at.iso8601 }
    end.to_json
  end

  def filename(extension)
    label = span == "all" ? "everything" : "#{span}days"
    "diaberry-#{label}-#{Current.today.iso8601}.#{extension}"
  end
end
