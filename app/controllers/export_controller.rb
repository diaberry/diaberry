# Taking your data with you. Both downloads stream: memory stays flat whether
# the export covers a fortnight or five years (SPEC §8.8.6, §11.3). The CSV zip
# is for reading; the .berry is for moving house (SPEC §8.12).
class ExportController < ApplicationController
  include FreshPasskey

  # The archive is the one thing here that can be carried off, so it is asked
  # for with the device in your hand (SPEC §6.1).
  before_action :require_fresh_passkey
  # After the passkey, which is the door: a request that cannot prove who it is
  # learns nothing about what a password has to be.
  before_action :require_a_good_lock, only: :berry

  SPANS = { "14" => "2 weeks", "30" => "1 month", "90" => "3 months",
            "180" => "6 months", "365" => "12 months", "all" => "Everything" }.freeze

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

  # Everything a person wrote, set or logged, as one file a new Diaberry can
  # take in (SPEC §8.12), **locked with the password it was asked for** (§8.12.7):
  # the .berry is written into age, and age's output is what is sent. It ignores
  # the span chips: reports redraw from the readings, so a short span would bring
  # them back hollow.
  #
  # The body is a standard age file, so it is sent as a plain binary download and
  # never with a Content-Encoding. no-transform is what keeps Rack::Deflater from
  # compressing what is already random, and it rides in `extras` with no-store for
  # the reason `zip_stream` gives.
  def berry
    response.content_type = Berry::MEDIA_TYPE
    response.headers["Content-Disposition"] =
      ActionDispatch::Http::ContentDisposition.format(disposition: "attachment",
                                                      filename: "diaberry-#{Current.today.iso8601}.berry")
    response.headers["X-Accel-Buffering"] = "no"
    response.cache_control.replace(extras: %w[no-store no-transform])

    # An Enumerator body: Rack pulls one chunk at a time, so memory stays flat
    # whether this is a fortnight or five years. ActionController::Live would
    # run the action in its own thread, which this does not need. The password
    # is held by this block until age has it, which is when the body is first
    # asked for, and by nothing else: not the session, not the flash, not a log
    # (`password` is a filtered parameter).
    user = Current.user
    password = lock_params[:password]
    self.response_body = Enumerator.new do |chunks|
      Berry::Lock.seal(password, to: Berry::Sink.new(chunks)) do |sealed|
        Berry::Writer.new(user: user, io: sealed).write
      end
    end
  end

  private

  # The two boxes of the card (`profile/_backup_download`). Only what is asked
  # for, and only as text.
  def lock_params
    given = params[:lock]
    given.respond_to?(:permit) ? given.permit(:password, :password_confirmation) : {}
  end

  # The browser has already said the same: this is for a request that did not
  # go through the card. Nothing is downloaded, and the card comes back drawn
  # open with the sentence in it. No password goes into the flash or anywhere
  # else on the way back; there is a new suggestion, and nothing was used.
  def require_a_good_lock
    problem = Berry::Password.problem(lock_params[:password], lock_params[:password_confirmation])
    return refuse_lock(Berry::Password.message(problem)) if problem

    refuse_lock(I18n.t("berry.lock.unavailable")) unless Berry::Lock.available?
  end

  def refuse_lock(message)
    if params[:from] == "danger"
      redirect_to profile_path(anchor: "danger"), flash: { lock_error: message, lock_from: "danger" }
    else
      redirect_to profile_path(span: span, anchor: "export"), flash: { lock_error: message, lock_from: "export" }
    end
  end

  # The buttons are far down a long page, and a sentence at the top would be a
  # scroll away from the thing that was pressed. Back to the section, on the
  # span that was picked, with the sentence under the buttons: a section-scoped
  # flash, the way the source panel speaks in its own place (SPEC §8.8).
  #
  # **The full backup says it inside its own card**, which comes back open
  # (`refuse_lock`): that is where the person is, and where the second try is.
  # So does a refusal from the delete dialog's copy, which goes back to that
  # dialog, open (SPEC §8.8 item 9): sending someone out of a dialog they are
  # leaving their data in would lose the dialog.
  def refuse_without_passkey
    return refuse_lock(passkey_refusal) if action_name == "berry"

    redirect_to profile_path(span: span, anchor: "export"), flash: { export_error: passkey_refusal }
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

  def filename(extension)
    label = span == "all" ? "everything" : "#{span}days"
    "diaberry-#{label}-#{Current.today.iso8601}.#{extension}"
  end
end
