require "test_helper"

# The .berry download over HTTP (SPEC §8.12): what the browser is sent, through
# the same middleware a real request goes through, Rack::Deflater included.
class BerryExportTest < ActionDispatch::IntegrationTest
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

  # The one way to ruin this file is for our own code to say it is gzip-encoded:
  # the body already is gzip, so the browser would undo the only layer and save
  # readable text under a .berry name (T1, measured 2026-09-30). And the stack's
  # own Rack::Deflater must leave it alone, which is no-transform's job.
  test "it is sent as a plain binary download, gzip bytes, never content-encoded" do
    post berry_export_path, params: { credential: passkey_proof }, headers: { "Accept-Encoding" => "gzip" }

    assert_response :success
    assert_equal "application/octet-stream", response.media_type
    assert_nil response.headers["Content-Encoding"], "Content-Encoding would make a browser save readable text"
    assert_equal "\x1f\x8b".b, response.body.b.byteslice(0, 2), "the bytes are gzip's"
    # Rails prints a "private" beside them, as it does for the zip; no-store is what rules.
    assert_empty %w[ no-store no-transform ] - response.headers["Cache-Control"].split(/,\s*/)
    assert_equal "no", response.headers["X-Accel-Buffering"]
    assert_match(/attachment; filename="?diaberry-2026-08-21\.berry"?/, response.headers["Content-Disposition"])
  end

  test "the same without asking for gzip" do
    post berry_export_path, params: { credential: passkey_proof }

    assert_nil response.headers["Content-Encoding"]
    assert_equal "\x1f\x8b".b, response.body.b.byteslice(0, 2)
    assert_equal "berry", berry_lines(response.body).first["t"]
  end

  test "it reads back as one gzip layer of text, the way gunzip shows it" do
    post berry_export_path, params: { credential: passkey_proof }

    assert_equal "{\"t\":\"berry\",\"format\":1,", berry_text(response.body).byteslice(0, 24)
    Zlib::GzipReader.wrap(StringIO.new(response.body.b)) do |gzip|
      assert_equal "Diaberry .berry file, format 1", gzip.comment
      assert_equal "diaberry.jsonl", gzip.orig_name
    end
  end

  test "it is always everything: the span chips do not reach it" do
    lines = nil
    [ "14", "all" ].each do |span|
      post berry_export_path(span: span), params: { credential: passkey_proof }
      lines = berry_lines(response.body)

      assert_equal 2, lines.last["counts"]["reading"], "span #{span}: the June reading is in it"
    end
  end

  test "it needs the device in your hand, like the CSV" do
    post berry_export_path(span: "30")

    assert_redirected_to profile_path(span: "30", anchor: "export")
    assert_match(/needs your passkey/, flash[:export_error])
  end

  test "the JSON export is gone" do
    assert_not Rails.application.routes.url_helpers.respond_to?(:json_export_path)

    post "/export/json", params: { credential: passkey_proof }
    assert_response :not_found
  end

  # Nobody knows what a .berry is, so the button does not say it: it is a full
  # copy, beside the CSV files where the JSON download used to be, with no
  # sentence to explain it.
  test "the profile offers a full backup beside the CSV files, and no JSON" do
    get profile_path

    assert_select ".export__downloads form[action=?]", csv_export_path(span: "90"), count: 1
    assert_select ".export__downloads form[action=?]", berry_export_path(span: "90"), count: 1
    assert_select ".export__downloads button", text: /Download CSV files/
    assert_select ".export__downloads button", text: /Download a full backup/
    words = css_select("turbo-frame#export").map(&:text).join(" ")
    assert_no_match(/berry|JSON/i, words, "people have no idea what a .berry is, and the JSON is gone")
  end
end
