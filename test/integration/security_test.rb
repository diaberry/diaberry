require "test_helper"

# The security posture, asserted rather than assumed (SPEC §6).
class SecurityTest < ActionDispatch::IntegrationTest
  # Every 🔒 column in SPEC §3, and a value that would be unmistakable in the
  # raw bytes if it were not encrypted.
  ENCRYPTED_COLUMNS = {
    "users" => { name: "Encrypted Name Marker", date_of_birth: nil },
    "nightscout_connections" => { url: "https://encrypted-url-marker.example.com",
                                  api_secret: "encrypted-secret-marker" },
    "questions" => { text: "encrypted question marker" },
    "appointments" => { questions_text: "encrypted asked marker",
                        agreed_text: "encrypted agreed marker" },
    "reports" => { questions_snapshot: "encrypted snapshot marker" },
    "devices" => { ip_address: "203.0.113.199", user_agent: "EncryptedAgentMarker/1.0" }
  }.freeze

  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
  end

  # ---- encryption at rest ----------------------------------------------

  # An empty nonce is not "no nonce": `script-src 'nonce-'` matches nothing, so
  # every inline script on the page is blocked and the app quietly stops
  # working. A page with no session at all - the ones a share link opens - is
  # where that bites (SPEC §6.2, §8.10).
  # Everything a share made possible goes with the account, credentials first:
  # an erase that left a working address behind would be the worst kind of
  # failure, because the person would believe they had finished (SPEC §6.5).
  test "erasing the account leaves no share, link, credential or ring-buffer row" do
    user = User.sole_user || create_user
    user.update!(source_mode: "default")
    Current.user = user
    Share.mint!(name: "Mum", kind: "person")
    device, = Share.mint!(name: "Kitchen display", kind: "device", icon: "display")
    RevealLink.mint!(kind: "share_setup", share: device)
    RevealLink.mint!(kind: "upload_setup", secret: "kq7f-8w2d-3m2p", app_label: "Trio")
    UploadCredential.mint!(claimed: true)
    DeviceStatusDocument.create!(recorded_at: 1.minute.ago, source_uid: "ds",
                                 document: { "device" => "Trio" })

    Account.erase!

    [ Share, RevealLink, UploadCredential, DeviceStatusDocument ].each do |model|
      assert_equal 0, model.count, "#{model.name} should be empty"
    end
  end

  test "a page with no session still gets a usable CSP nonce" do
    user = User.sole_user || create_user
    user.update!(source_mode: "default")
    Current.user = user
    share, = Share.mint!(name: "Mum", kind: "person")

    get "/i/#{share.invite.token}"

    nonce = response.headers["Content-Security-Policy"][/'nonce-([^']*)'/, 1]
    assert nonce.present?, "the nonce must never be empty"
    assert_select "script[nonce=?]", nonce
  end

  test "every column marked as encrypted really is encrypted on disk" do
    @user.update!(name: ENCRYPTED_COLUMNS["users"][:name], date_of_birth: Date.new(1987, 4, 9))
    @user.create_nightscout_connection!(**ENCRYPTED_COLUMNS["nightscout_connections"])
    Question.create!(text: ENCRYPTED_COLUMNS["questions"][:text])
    Appointment.create!(visited_on: Date.current, **ENCRYPTED_COLUMNS["appointments"])
    Report.create!(title: "R", preset: "clinic", sections: Report::PRESETS["clinic"],
                   period_start: Date.current - 13, period_end: Date.current,
                   questions_snapshot: ENCRYPTED_COLUMNS["reports"][:questions_snapshot])
    Device.sole.update!(**ENCRYPTED_COLUMNS["devices"])

    ENCRYPTED_COLUMNS.each do |table, columns|
      raw = ActiveRecord::Base.connection.select_one(
        "SELECT #{columns.keys.join(', ')} FROM #{table} LIMIT 1"
      )
      assert raw.present?, "#{table} should have a row to check"

      columns.each do |column, marker|
        stored = raw[column.to_s].to_s
        assert stored.present?, "#{table}.#{column} should hold something"
        assert stored.start_with?("{"), "#{table}.#{column} should hold an encrypted envelope"
        assert_match(/"p":/, stored, "#{table}.#{column} should hold ciphertext")
        assert_no_match(/#{Regexp.escape(marker)}/, stored) if marker
      end
    end
  end

  test "the date of birth is unreadable on disk but a Date in Ruby" do
    @user.update!(date_of_birth: Date.new(1987, 4, 9))

    stored = User.connection.select_value("SELECT date_of_birth FROM users LIMIT 1").to_s

    assert_no_match(/1987/, stored)
    assert_equal Date.new(1987, 4, 9), @user.reload.date_of_birth
  end

  test "glucose readings are deliberately not column-encrypted" do
    # SPEC §6.3: encrypting half a million rows would break the SQL that makes
    # the app fast, for little gain once the identifying fields are sealed.
    day = Date.current
    GlucoseReading.import([ { measured_at: Time.current, value_mgdl: 137,
                              source_uid: "x", day: day } ])

    stored = GlucoseReading.connection.select_value("SELECT value_mgdl FROM glucose_readings LIMIT 1")

    assert_equal 137, stored.to_i
  end

  # ---- headers ---------------------------------------------------------

  test "the content security policy allows nothing external and no inline anything" do
    get diary_path

    policy = response.headers["Content-Security-Policy"]
    assert policy.present?

    assert_includes policy, "default-src 'none'"
    assert_includes policy, "script-src 'self'"
    assert_includes policy, "style-src 'self'"
    assert_includes policy, "img-src 'self' data:"
    assert_includes policy, "frame-ancestors 'none'"
    assert_includes policy, "form-action 'self'"

    assert_no_match(/unsafe-inline/, policy)
    assert_no_match(/unsafe-eval/, policy)
    assert_no_match(%r{https?://(?!\z)}, policy.gsub("'self'", ""))
  end

  test "authenticated pages are revalidated, never stored" do
    [ diary_path, patterns_path, appointment_desk_path, profile_path ].each do |path|
      get path

      cache = response.headers["Cache-Control"].to_s
      assert_includes cache, "private", "#{path} must not be cached by a shared cache"
      assert_includes cache, "must-revalidate", "#{path} must be revalidated"
      assert_no_match(/max-age=[1-9]/, cache, "#{path} must not be stored")
    end
  end

  # Apple applies its Liquid Glass icon treatment to a home-screen web app only
  # when an apple-touch-icon link is in the head; manifest icons alone get the
  # default style.
  test "the Apple home-screen icon is declared in the head, at the size Apple wants" do
    get diary_path

    assert_select "link[rel='apple-touch-icon'][sizes='180x180']", 1 do |links|
      href = links.first["href"]
      assert_match(/apple-touch-icon.*\.png\z/, href)
    end
    # -precomposed would opt out of the effects this is here to get
    assert_select "link[rel='apple-touch-icon-precomposed']", 0
  end

  # 512, not the 180 the link declares: every Apple screen that matters renders
  # it at 2x or better. Basecamp's PWA icon — the one that gets the Liquid Glass
  # treatment properly — ships 512 the same way.
  test "the Apple icon asset is a real 512 square PNG" do
    path = Rails.root.join("app/assets/images/apple-touch-icon.png")
    assert path.exist?, "the flattened Apple icon should be committed"

    header = path.binread(24)
    assert header.start_with?("\x89PNG".b), "should be a PNG"
    width, height = header[16, 8].unpack("N2")
    assert_equal [ 512, 512 ], [ width, height ]
  end

  test "the manifest still carries its own icons for everywhere else" do
    get pwa_manifest_path(format: :json)

    icons = JSON.parse(response.body)["icons"]
    assert_equal 5, icons.length
    assert_includes icons.map { it["sizes"] }, "512x512"
    assert_includes icons.map { it["purpose"] }, "maskable"
    assert icons.none? { it["src"].include?("apple-touch-icon") },
           "the Apple icon is declared in the head, not the manifest"
  end

  test "the app asks not to be indexed" do
    get diary_path

    assert_select "meta[name=robots][content*=noindex]"
  end

  # ---- escaping --------------------------------------------------------

  # SPEC §6.5. `"title=#{name.inspect}".html_safe` looks like quoting and is
  # not: inspect escapes a double quote the Ruby way, as \", and HTML has never
  # heard of a backslash — it reads the quote as the end of the attribute and
  # takes whatever follows as more attributes. tag.attributes escapes for HTML.
  test "nothing in app marks a string html_safe" do
    globs = [ Rails.root.join("app/**/*.rb"), Rails.root.join("app/**/*.erb") ]
    offenders = Dir[*globs].select do |path|
      File.read(path).match?(/html_safe|<%==|\braw\(/)
    end

    assert_empty offenders.map { it.delete_prefix("#{Rails.root}/") },
                 "build varying attributes with tag.attributes, which escapes for HTML"
  end

  # ---- on-disk permissions ---------------------------------------------

  # SPEC §6.3 claims the database is 0600. SQLite creates it with whatever the
  # umask allows, and the default leaves it readable by every account on the
  # machine, so the entrypoint is the only thing making that sentence true.
  test "the container entrypoint keeps health data off other accounts" do
    entrypoint = Rails.root.join("bin/docker-entrypoint").read

    assert_match(/^umask 0077$/, entrypoint)
    assert_match(/chmod 0600/, entrypoint, "files written before the umask must be tightened too")
  end

  # Thruster logs the path and query of every request it relays, and unlike
  # Rails it has no filter: a share link, an upload password in a handshake path
  # and `?token=` would all reach the container's stdout (SPEC §6.5).
  test "the container does not run Thruster's access log" do
    dockerfile = Rails.root.join("Dockerfile").read

    assert_match(/^ENV LOG_REQUESTS="0"$/, dockerfile)
  end

  # ---- rate limiting ---------------------------------------------------

  test "sign-in attempts are rate limited" do
    delete session_path

    11.times { post options_session_path }

    assert_response :too_many_requests
  end

  test "the claim endpoint is rate limited too" do
    Passkey.delete_all

    11.times { post claim_options_path }

    assert_response :too_many_requests
  end

  test "the recovery link is rate limited" do
    11.times { get recovery_path("nonsense") }

    assert_response :too_many_requests
  end

  # ---- logging ---------------------------------------------------------

  test "secrets and personal fields are redacted before they reach a log" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)

    params = {
      "api_secret" => "supersecretvalue",
      "credential" => "webauthn-payload",
      "public_key" => "a-public-key",
      "challenge" => "a-challenge",
      "name" => "Mia Molvik",
      "date_of_birth" => "2001-03-14",
      "dob_year" => "2001",
      "text" => "a private worry",
      "agreed_text" => "what the clinic said",
      "questions_text" => "what I asked",
      "questions_snapshot" => "frozen questions",
      "url" => "mia.example.com",
      "nightscout_url" => "https://mia.example.com",
      "dx_day" => "3", "dx_month" => "9", "dx_year" => "2011",
      "diagnosed_on" => "2011-09-03",
      "photo" => "Mia Molvik at the beach.jpg",
      "avatar" => "mia.jpg",
      "berry" => "mia.berry",
      # and the things that are fine to log
      "length" => "14",
      "span" => "90"
    }

    filtered = filter.filter(params)

    params.keys.excluding("length", "span").each do |key|
      assert_equal "[FILTERED]", filtered[key], "#{key} must never reach a log"
    end
    assert_equal "14", filtered["length"]
    assert_equal "90", filtered["span"]
  end

  # `berry_import[file]` is the backup's upload, logged by its file name.
  test "a backup's file name is redacted" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)

    filtered = filter.filter("berry_import" => { "file" => "mia.berry" })

    assert_no_match(/mia/, filtered.to_s)
  end

  test "a Nightscout secret does not appear in the log when it is saved" do
    log = StringIO.new
    original = Rails.logger
    Rails.logger = ActiveSupport::Logger.new(log)

    stub_request(:get, %r{https://logged.example.com/api/v1/status.json})
      .to_return(body: "{}", headers: { "Content-Type" => "application/json" })
    stub_request(:get, %r{https://logged.example.com/api/v1/profile.json})
      .to_return(body: "[]", headers: { "Content-Type" => "application/json" })
    stub_request(:get, %r{https://logged.example.com/api/v1/entries})
      .to_return(body: "[]", headers: { "Content-Type" => "application/json" })
    stub_request(:get, %r{https://logged.example.com/api/v1/treatments})
      .to_return(body: "[]", headers: { "Content-Type" => "application/json" })

    patch nightscout_connection_path,
          params: { nightscout_connection: { url: "logged.example.com",
                                             api_secret: "supersecretvalue" } }

    assert_no_match(/supersecretvalue/, log.string)
    assert_no_match(/logged\.example\.com/, log.string, "the address is a 🔒 column too")
  ensure
    Rails.logger = original
  end

  # ---- the gate --------------------------------------------------------

  test "nothing is reachable without a session" do
    delete session_path

    [ diary_path, patterns_path, appointment_desk_path, reports_path, profile_path,
      day_path(Date.current) ].each do |path|
      get path
      assert_redirected_to new_session_path, "#{path} must not be reachable"
    end

    # The gate comes before the fresh-passkey check: a stranger is turned away
    # for having no session, not asked to prove whose device this is.
    [ [ :post, questions_path ], [ :post, day_tags_path ], [ :post, tags_path ],
      [ :patch, profile_path ], [ :delete, account_path ],
      [ :post, csv_export_path ], [ :post, berry_export_path ] ].each do |verb, path|
      send(verb, path)
      assert_redirected_to new_session_path, "#{verb.upcase} #{path} must not be reachable"
    end
  end

  test "the session expires and cannot be resumed" do
    get diary_path
    assert_response :success

    travel Diaberry::SESSION_MAX_AGE + 1.day do
      get diary_path
      assert_redirected_to new_session_path
    end
  end
  # Turbo's progress bar injects a <style> element, which a bare style-src
  # 'self' blocks and logs to the console. A nonce lets that one through
  # without opening the door to 'unsafe-inline'.
  test "inline styles need a nonce, and nothing else gets in" do
    get diary_path

    policy = response.headers["Content-Security-Policy"]
    style = policy[/style-src ([^;]+)/, 1]

    assert_match(/'self'/, style)
    assert_match(/'nonce-[a-z0-9]+'/, style)
    refute_match(/unsafe-inline/, policy)
    assert_select "meta[name=csp-nonce]"
  end

  test "the page waits on two stylesheets, not eight" do
    get diary_path

    assert_select "link[rel=stylesheet]", 2
    assert_select "link[rel=stylesheet][href*=?]", "tokens"
    assert_select "link[rel=stylesheet][href*=?]", "app"
  end

  # default_url_options adds the window to every URL, and it was landing on the
  # manifest too: a different URL per period, so never a cache hit.
  test "the manifest is the same URL whatever period you are looking at" do
    get diary_path(length: 90, start: (Date.current - 100).iso8601)

    assert_select "link[rel=manifest][href=?]", "/manifest.json"
  end
end
