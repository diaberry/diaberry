require "test_helper"

# The .berry download over HTTP (SPEC §8.12, §8.12.7): what the browser is sent,
# through the same middleware a real request goes through, Rack::Deflater
# included. It is locked with a password before it leaves, by the real age, so
# these skip where there is none (CI installs the one the image ships).
class BerryExportTest < ActionDispatch::IntegrationTest
  PASSWORD = BERRY_PASSWORD

  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
    travel_to Time.utc(2026, 8, 21, 12)
    %w[ 2026-08-19 2026-06-01 ].each do |date|
      day = Date.parse(date)
      GlucoseReading.import([ { measured_at: day.in_time_zone("UTC") + 8.hours, value_mgdl: 120,
                                source_uid: "r-#{date}", day: day } ])
    end
  end

  teardown { travel_back }

  def lock_and_download(password: PASSWORD, confirmation: password, headers: {}, **path)
    post berry_export_path(**path), headers: headers,
         params: { credential: passkey_proof, lock: { password: password, password_confirmation: confirmation } }
  end

  def need_age!
    skip AgeArchives::LOCK_SKIP unless Berry::Lock.available?
  end

  # ---- the file ---------------------------------------------------------

  # The one way to ruin this file is for our own code to say it is encoded: the
  # body is an age file, and a Content-Encoding would have a browser try to undo
  # something that is not a codec's. And the stack's own Rack::Deflater must
  # leave it alone, which is no-transform's job.
  test "it is sent as a plain binary download, an age file, never content-encoded" do
    need_age!
    lock_and_download(headers: { "Accept-Encoding" => "gzip" })

    assert_response :success
    assert_equal "application/octet-stream", response.media_type
    assert_nil response.headers["Content-Encoding"], "Content-Encoding would have a browser undo what it must not"
    assert_equal "age-encryption.org/v1\n".b, response.body.b.byteslice(0, 22), "age's bytes, and not a gzip"
    # Rails prints a "private" beside them, as it does for the zip; no-store is what rules.
    assert_empty %w[ no-store no-transform ] - response.headers["Cache-Control"].split(/,\s*/)
    assert_equal "no", response.headers["X-Accel-Buffering"]
    assert_match(/attachment; filename="?diaberry-2026-08-21\.berry"?/, response.headers["Content-Disposition"])
  end

  test "nothing of the diary is readable in it, not even what it is" do
    need_age!
    lock_and_download
    body = response.body.b

    [ "diaberry.jsonl", "Diaberry .berry", "value_mgdl", "profile", @user.name ].each do |text|
      assert_not_includes body, text.b
    end
    assert_equal "-> scrypt", body.lines[1].split(" ").first(2).join(" ")
  end

  test "opened with the password it is the .berry it always was, one gzip layer of text" do
    need_age!
    lock_and_download
    plain = open_locked_berry(response.body)

    assert_equal "\x1f\x8b".b, plain.b.byteslice(0, 2)
    assert_equal "{\"t\":\"berry\",\"format\":1,", berry_text(plain).byteslice(0, 24)
    Zlib::GzipReader.wrap(StringIO.new(plain.b)) do |gzip|
      assert_equal "Diaberry .berry file, format 1", gzip.comment
      assert_equal "diaberry.jsonl", gzip.orig_name
    end
    assert_equal "berry", berry_lines(plain).first["t"]
  end

  test "another password does not open it" do
    need_age!
    lock_and_download

    error = assert_raises(Berry::Refused) { open_locked_berry(response.body, "not the one that was typed") }
    assert_equal :wrong_password, error.reason
  end

  test "it is always everything: the span chips do not reach it" do
    need_age!
    [ "14", "all" ].each do |span|
      lock_and_download(span: span)
      lines = berry_lines(open_locked_berry(response.body))

      assert_equal 2, lines.last["counts"]["reading"], "span #{span}: the June reading is in it"
    end
  end

  test "the suggested password, kept as it was, is a password that opens it" do
    need_age!
    suggestion = Berry::Password.suggest
    lock_and_download(password: suggestion)

    assert_response :success
    assert_equal "berry", berry_lines(open_locked_berry(response.body, suggestion)).first["t"]
  end

  # ---- the door ------------------------------------------------------------

  test "it needs the device in your hand, like the CSV" do
    post berry_export_path(span: "30"), params: lock_params

    assert_redirected_to profile_path(span: "30", anchor: "export")
    assert_match(/needs your passkey/, flash[:lock_error])
  end

  test "the passkey is asked first: a stranger learns nothing about what a password has to be" do
    post berry_export_path, params: { lock: { password: "x", password_confirmation: "y" } }

    assert_match(/needs your passkey/, flash[:lock_error])
    assert_no_match(/characters|same/, flash[:lock_error])
  end

  test "the JSON export is gone" do
    assert_not Rails.application.routes.url_helpers.respond_to?(:json_export_path)

    post "/export/json", params: { credential: passkey_proof }
    assert_response :not_found
  end

  # ---- the password ---------------------------------------------------------

  test "a backup with no password is not made" do
    post berry_export_path(span: "30"), params: { credential: passkey_proof }

    assert_redirected_to profile_path(span: "30", anchor: "export")
    assert_equal Berry::Password.message(:too_short), flash[:lock_error]
    assert_equal "export", flash[:lock_from]
    assert_empty response.body
  end

  test "each way a password can be refused is said, and nothing is downloaded" do
    {
      "short one" => [ :too_short, "short one" ],
      "fifteen chars!" => [ :too_short, "fifteen chars!" ],
      "a" * 20 => [ :too_plain, "a" * 20 ],
      "a good long password here" => [ :mismatch, "a good long password hear" ],
      "a good long password\nhere" => [ :line_break, "a good long password\nhere" ],
      "pass " * 60 => [ :too_long, "pass " * 60 ]
    }.each do |password, (problem, confirmation)|
      lock_and_download(password: password, confirmation: confirmation)

      assert_redirected_to profile_path(span: "90", anchor: "export"), problem.to_s
      assert_equal Berry::Password.message(problem), flash[:lock_error], problem.to_s
      assert_nil response.headers["Content-Disposition"], "nothing was sent for #{problem}"
    end
  end

  test "a refusal from the delete dialog goes back to the dialog" do
    lock_and_download(password: "short", from: "danger")

    assert_redirected_to profile_path(anchor: "danger")
    assert_equal "danger", flash[:lock_from]
    follow_redirect!
    assert_select "#danger dialog[open]"
    assert_select "#danger dialog .lock__card:not([hidden]) .field-error", text: Berry::Password.message(:too_short)
  end

  test "the card comes back open with the sentence in it, under the buttons it belongs to" do
    lock_and_download(password: "short")
    follow_redirect!

    assert_select "#export .lock__card:not([hidden])"
    assert_select "#export .lock__card .field-error", text: Berry::Password.message(:too_short)
    assert_select "#danger dialog:not([open])"
  end

  # Rails turns a parameter that is not valid text away before any of this runs,
  # which is the door doing its job; what reaches the action is text.
  test "a password that is not text never reaches the action" do
    lock_and_download(password: "caf\xC3 au lait, s'il vous plait".b.force_encoding("UTF-8"))

    assert_response :bad_request
  end

  test "an age that is not there says so, and downloads nothing" do
    old = ENV["PATH"]
    ENV["PATH"] = Dir.tmpdir
    Berry::Lock.instance_variable_set(:@available, nil)

    lock_and_download

    assert_redirected_to profile_path(span: "90", anchor: "export")
    assert_equal I18n.t("berry.lock.unavailable"), flash[:lock_error]
  ensure
    ENV["PATH"] = old
    Berry::Lock.instance_variable_set(:@available, nil)
  end

  # ---- what happens to the password ---------------------------------------------

  test "the password is in no log, in the request line or the parameters" do
    need_age!
    captured = StringIO.new
    listener = ActiveSupport::Logger.new(captured)
    Rails.logger.broadcast_to(listener)
    secret = "a-password-nobody-may-read-in-a-log"

    lock_and_download(password: secret)
    lock_and_download(password: secret[0, 10], confirmation: secret) # a refusal as well

    assert_no_match(/#{Regexp.escape(secret)}|#{Regexp.escape(secret[0, 10])}/, captured.string)
    assert_match(/"password"=>"\[FILTERED\]"|"lock"=>"\[FILTERED\]"|lock.*\[FILTERED\]/, captured.string,
                 "the parameter is logged, filtered, so that it is known to have been seen")
  ensure
    Rails.logger.stop_broadcasting_to(listener)
  end

  test "the filter knows both boxes, wherever they sit" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    filtered = filter.filter("lock" => { "password" => "one two three", "password_confirmation" => "one two three" })

    assert_no_match(/one two three/, filtered.to_s)
  end

  test "it is not in the session or the flash afterwards, after a download or a refusal" do
    need_age!
    secret = "a-password-nobody-may-keep-in-a-session"

    lock_and_download(password: secret)
    assert_not_includes session.to_h.to_s, secret

    lock_and_download(password: secret, confirmation: secret.sub("keep", "kept"))
    assert_not_includes flash.to_h.to_s, secret
    assert_not_includes session.to_h.to_s, secret
    follow_redirect!
    assert_not_includes response.body, secret, "the card comes back with a new suggestion, not the password that failed"
  end

  # ---- the screen ------------------------------------------------------------------

  # Nobody knows what a .berry is, so the button does not say it. It is a full
  # backup, beside the CSV files where the JSON download used to be, and its card
  # is the one place the password is chosen (SPEC §8.12.7).
  test "the profile offers a full backup beside the CSV files, and no JSON" do
    get profile_path

    assert_select ".export__downloads form[action=?]", csv_export_path(span: "90"), count: 1
    assert_select ".export__downloads button", text: /Download CSV files/
    assert_select ".export__downloads button[aria-controls=lock-export]", text: /Download a full backup/
    assert_select "#lock-export form[action=?]", berry_export_path(span: "90"), count: 1
    words = css_select("turbo-frame#export").map(&:text).join(" ")
    assert_no_match(/\.berry|berry file|JSON/i, words, "people have no idea what a .berry is, and the JSON is gone")
  end

  test "the card is a title, one sub line and buttons, and the warning is that line" do
    get profile_path

    card = css_select("#lock-export").first
    assert_select "#lock-export .lock__title", text: "Lock this backup with a password"
    assert_select "#lock-export .meta", count: 1, text: "If you forget it, nobody can open the file, not even Diaberry."
    assert_select "#lock-export .field-error[hidden]", count: 1, text: ""
    texts = card.xpath(".//text()[normalize-space()]").map { it.text.strip } - [ "" ]
    assert_equal [ "Lock this backup with a password", "If you forget it, nobody can open the file, not even Diaberry.",
                   "Copy", "Lock and download", "Cancel" ], texts
    assert_select "#lock-export[hidden]", 1, "closed until it is asked for"
  end

  # The two boxes are the setup link's white box, the Copy inside the first, and
  # the buttons are a pair of one size: the look is the app's own classes.
  test "the card's boxes are the setup link's, with the Copy inside the first, and its buttons are a pair" do
    get profile_path

    assert_select "#lock-export .connect-field__box.connect-field__box--on-tint.lock__field", count: 2
    assert_select "#lock-export .lock__field--suggestion input[name='lock[password]'] ~ button.pill.pill--sm", text: "Copy"
    assert_select "#lock-export .lock__field input[name='lock[password_confirmation]']"
    assert_select "#lock-export .row button.pill.pill--primary.pill--sm", text: "Lock and download"
    assert_select "#lock-export .row button.pill.pill--sm:not(.pill--primary)", text: "Cancel"
    assert_select "#lock-export .link-button", count: 0
    assert_select "#lock-export form .field-error[role=alert]", 1, "the error is under the boxes it is about"
  end

  test "the delete dialog's offer is one block the card can take over" do
    get profile_path

    assert_select "#danger dialog .dialog__body > .lock-offer .lock__card#lock-danger"
    assert_select "#danger dialog .dialog__body > .lock-offer > .meta", text: "Want a backup of your Diaberry data (just in case)?"
  end

  test "the card suggests a hundred bits, in the first box, and has a second box to type it into" do
    get profile_path

    value = css_select("#lock-export input[name='lock[password]']").first["value"]
    assert_match(/\A([a-km-z2-9]{4}-){4}[a-km-z2-9]{4}\z/, value)
    assert_nil Berry::Password.problem(value)
    assert_select "#lock-export input[type=text][name='lock[password]'][autocomplete=off]"
    assert_select "#lock-export input[type=password][name='lock[password_confirmation]']"
    assert_select "#lock-export input[name='lock[password_confirmation]'][value]", 0, "typed, never pre-filled"

    get profile_path
    assert_not_equal value, css_select("#lock-export input[name='lock[password]']").first["value"],
                     "a suggestion is made new each time"
  end

  test "the card hands the browser the same rules and sentences the server uses" do
    get profile_path

    card = css_select("#export [data-controller=lock]").first
    assert_equal Berry::Password::MINIMUM.to_s, card["data-lock-minimum-value"]
    assert_equal Berry::Password::DISTINCT.to_s, card["data-lock-distinct-value"]
    assert_equal Berry::Password.message(:mismatch), card["data-lock-mismatch-value"]
    assert_equal Berry::Password.message(:too_short), card["data-lock-short-value"]
    assert_equal Berry::Password.message(:too_plain), card["data-lock-plain-value"]
  end

  test "one line between the buttons and the card says that only the full backups are encrypted" do
    get profile_path

    assert_select "#export .meta", text: "Only full backups are encrypted.", count: 1
    assert_select "#export .lock > .meta", text: "Only full backups are encrypted.", count: 1
  end

  test "the delete dialog offers the same locked backup, with a card of its own" do
    get profile_path

    assert_select "#danger dialog .lock__card#lock-danger form[action=?]", berry_export_path(from: "danger"), count: 1
    assert_select "#danger dialog button[aria-controls=lock-danger]", text: /Download a full backup/
  end
end
