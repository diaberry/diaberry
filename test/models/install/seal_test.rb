require "test_helper"
require "open3"

# The seal at install time (SPEC §13.5). script/install is too much machine to
# run whole in a test (ports, launchd, systemd, a real /usr/local/bin), so the
# functions that make up the check are cut out of the real script, the same way
# installer_env_test.rb does it, and run in a shell with a fake `docker` and a
# fake `curl` around them. What is pinned is what the installer asks of docker,
# where the key comes from (never the image), and that a refusal starts nothing.
class Install::SealTest < ActiveSupport::TestCase
  SCRIPT = Rails.root.join("script/install").to_s
  SOURCE = File.read(SCRIPT)
  DIGEST = "sha256:#{"ab12" * 16}".freeze
  REPO_DIGEST = "ghcr.io/example/diaberry@#{DIGEST}".freeze
  KEY = OpenSSL::PKey::EC.generate("prime256v1").public_to_pem.freeze

  # What the harness needs from the script: its constants and the functions the
  # check is made of, each cut from its first line to the brace at column 0.
  CONSTANTS = %w[COSIGN_IMAGE SEAL_REQUIRED_DEFAULT SEAL_DOCS].map { |name| SOURCE[/^#{name}=.*$/] }.freeze
  FUNCTIONS = %w[image_ref image_repo check_seal find_seal_key install_seal_key verify_seal].map { |name|
    SOURCE[/^#{name}\(\) \{.*?^\}\n/m]
  }.freeze
  ONE_LINERS = %w[seal_required allow_unsigned].map { |name| SOURCE[/^#{name}\(\) \{[^\n]*\}$/] }.freeze

  HEAD = <<~'SH'.freeze
    set -euo pipefail
    OK="*"; NO="x"; DOT="o"
    step() { :; }
    IMAGE="ghcr.io/example/diaberry"
    CHANNEL=stable
    ALLOW_UNSIGNED="${TEST_ALLOW_UNSIGNED:-false}"
    RAW_BASE="https://example.invalid/script"
    SEAL_KEY_FILE=""
  SH

  FAKE_DOCKER = <<~'SH'.freeze
    #!/bin/bash
    echo "$*" >> "$FAKE_DOCKER_LOG"
    case "$1" in
      inspect) printf '%s' "${FAKE_REPO_DIGESTS:-}" ;;
      run)
        case "$*" in
          *sigstore/cosign*) [ -z "${FAKE_COSIGN_OUT:-}" ] || echo "$FAKE_COSIGN_OUT"; exit "${FAKE_COSIGN_RC:-0}" ;;
          *) exit 0 ;;
        esac ;;
      *) exit 0 ;;
    esac
  SH

  # Stands in for fetching the repository's raw copy of the key: writes the file
  # curl was told to write, or fails like a 404 does.
  FAKE_CURL = <<~'SH'.freeze
    #!/bin/bash
    echo "curl $*" >> "$FAKE_DOCKER_LOG"
    [ -n "${FAKE_RAW_KEY:-}" ] || exit 22
    while [ $# -gt 0 ]; do
      [ "$1" = "-o" ] && { printf '%s' "$FAKE_RAW_KEY" > "$2"; exit 0; }
      shift
    done
    exit 22
  SH

  test "the pieces were found in the script" do
    assert CONSTANTS.all?, "a constant is missing: #{CONSTANTS.inspect}"
    assert FUNCTIONS.all?, "a function is missing"
    assert ONE_LINERS.all?, "a one-line function is missing"
  end

  test "a sealed image: the checker is asked about the recorded digest with the key from the checkout, and the updater is given the key" do
    run_verify(checkout_key: KEY, digests: "#{REPO_DIGEST}\n") do |out, status, log, conf_dir|
      assert status.success?, out
      assert_includes out, "Signature checked: this is the project's own build"
      assert_equal KEY, File.read(File.join(conf_dir, "cosign.pub")), "the nightly updater needs its own copy"
      assert_equal "644", format("%o", File.stat(File.join(conf_dir, "cosign.pub")).mode & 0o777)

      checks = log.select { it.include?("sigstore/cosign") }
      assert_equal 1, checks.size
      assert_includes checks.first, "verify --key env://COSIGN_PUBLIC_KEY --insecure-ignore-tlog=true #{REPO_DIGEST}"
      assert_includes checks.first, "COSIGN_PUBLIC_KEY=#{KEY.strip}"
      assert_includes checks.first, "@sha256:", "the checker itself is pinned by digest"
      assert_equal "inspect --format {{range .RepoDigests}}{{println .}}{{end}} ghcr.io/example/diaberry:stable",
                   log.find { it.start_with?("inspect") }
    end
  end

  # The image is what the key is there to check, so it cannot also be where the
  # key comes from.
  test "the key comes from the repository, never from the image" do
    run_verify(checkout_key: nil, raw_key: KEY, digests: "#{REPO_DIGEST}\n") do |out, status, log, conf_dir|
      assert status.success?, out
      assert_equal KEY, File.read(File.join(conf_dir, "cosign.pub"))
      assert(log.any? { it.start_with?("curl") && it.include?("https://example.invalid/script/cosign.pub") })
      assert log.none? { it.start_with?("cp ") || it.include?("/rails/script") }, "nothing is copied out of the image: #{log.inspect}"
    end
  end

  test "a page that is not a key (a captive portal's) is not taken for one" do
    run_verify(checkout_key: nil, raw_key: "<html>please sign in</html>", digests: "#{REPO_DIGEST}\n", required: true) do |out, status, log, conf_dir|
      assert_not status.success?
      assert_includes out, "I couldn't check this Diaberry's signature: the project's public key is missing."
      assert_not File.exist?(File.join(conf_dir, "cosign.pub"))
      assert log.none? { it.include?("sigstore/cosign") }
    end
  end

  test "when sealing is required, no valid signature refuses to install, starts nothing and says what to do" do
    run_verify(checkout_key: KEY, digests: "#{REPO_DIGEST}\n", required: true, cosign_rc: 10, cosign_out: "Error: no signatures found") do |out, status, log, _|
      assert_equal 1, status.exitstatus
      assert_includes out, "Not installing: this Diaberry is not signed by the project, so I can't tell it is the real one."
      assert_includes out, "The check said: Error: no signatures found"
      assert_includes out, "Nothing was started."
      assert_includes out, "--allow-unsigned"
      assert_includes out, "#sealed-releases"
      assert log.none? { it.start_with?("rm ") || it.start_with?("volume ") }, log.inspect
      assert log.none? { it.include?("--entrypoint") || it.include?(" -d ") }, "no container is made from the image: #{log.inspect}"
    end
  end

  test "a checker that cannot run refuses too, with its own sentence" do
    run_verify(checkout_key: KEY, digests: "#{REPO_DIGEST}\n", required: true, cosign_rc: 125, cosign_out: "docker: no route to host") do |out, status, _, _|
      assert_equal 1, status.exitstatus
      assert_includes out, "Not installing: I couldn't check this Diaberry's signature: docker could not start the signature checker: docker: no route to host."
    end
  end

  test "an image with no registry digest (docker load) cannot be checked, and is refused when required" do
    run_verify(checkout_key: KEY, digests: "", required: true) do |out, status, _, _|
      assert_equal 1, status.exitstatus
      assert_includes out, "this copy did not come from a registry"
    end
  end

  test "DIABERRY_REQUIRE_SEAL=0 makes the same failure a note, and the install goes ahead" do
    run_verify(checkout_key: KEY, digests: "#{REPO_DIGEST}\n", required: false, cosign_rc: 10, cosign_out: "Error: no signatures found") do |out, status, _, _|
      assert status.success?, out
      assert_includes out, "No valid signature from the project (Error: no signatures found)."
      assert_includes out, "DIABERRY_REQUIRE_SEAL=0 is set, so this is only a note"
      assert_not_includes out, "Not installing"
    end
  end

  test "the shipped default refuses what is not sealed" do
    assert_equal "SEAL_REQUIRED_DEFAULT=1", CONSTANTS[1]
  end

  test "with nothing said about it, an image with no valid signature is refused" do
    run_verify(checkout_key: KEY, digests: "#{REPO_DIGEST}\n", cosign_rc: 10, cosign_out: "Error: no signatures found") do |out, status, _, _|
      assert_equal 1, status.exitstatus
      assert_includes out, "Not installing: this Diaberry is not signed by the project"
    end
  end

  test "--allow-unsigned looks nothing up, anywhere, and says so" do
    run_verify(checkout_key: KEY, digests: "#{REPO_DIGEST}\n", required: true, allow_unsigned: true, cosign_rc: 10) do |out, status, log, _|
      assert status.success?, out
      assert_includes out, "NOT checking who built this image (--allow-unsigned)"
      assert_empty log, "no docker call, no fetch: #{log.inspect}"
    end
  end

  test "DIABERRY_ALLOW_UNSIGNED=1 in the environment is the same as the flag" do
    lines = SOURCE[/^ALLOW_UNSIGNED=false\n\[ "\$\{DIABERRY_ALLOW_UNSIGNED:-\}" != 1 \] \|\| ALLOW_UNSIGNED=true\n/]
    assert lines, "the two lines that read the environment were not found"
    out, status = Open3.capture2e({ "DIABERRY_ALLOW_UNSIGNED" => "1" }, "bash", "-c", "#{lines}\necho $ALLOW_UNSIGNED")
    assert status.success?, out
    assert_equal "true", out.strip
    out, = Open3.capture2e({ "DIABERRY_ALLOW_UNSIGNED" => "" }, "bash", "-c", "#{lines}\necho $ALLOW_UNSIGNED")
    assert_equal "false", out.strip
  end

  test "the usage line names the flag" do
    out, status = Open3.capture2e("bash", SCRIPT, "--help")

    assert status.success?, out
    assert_includes out, "--allow-unsigned"
  end

  # The order is the whole point: the seal is checked after the download and
  # before anything of the image runs, and "anything" includes its version.
  test "the main sequence checks the seal between the download and the first start" do
    main = SOURCE[/^write_env\npull_image\n.*?^finish\n/m]

    assert main, "the main sequence was not found"
    assert_equal %w[write_env pull_image verify_seal announce_image start_app], main.lines.map(&:strip).first(5)
  end

  test "downloading an image does not run it" do
    pull = SOURCE[/^pull_image\(\) \{.*?^\}\n/m]

    assert_not_includes pull, "image_version", "image_version starts a container from the image"
    assert_not_includes pull, "docker run"
  end

  test "an opt-out is written into install.conf, so the nightly updater keeps honouring it" do
    write_env = SOURCE[/^write_env\(\) \{.*?^\}\n/m]

    assert_includes write_env, 'DIABERRY_ALLOW_UNSIGNED=\"1\"'
  end

  private
    # Runs verify_seal with a fake docker and curl. `checkout_key` puts a key
    # next to the harness, which is what a run from a checkout looks like to
    # `BASH_SOURCE`; `raw_key` is what the repository's raw copy would answer.
    # `required`: true sets DIABERRY_REQUIRE_SEAL=1, false sets 0 (the opt-out),
    # and leaving it out says nothing, so the shipped default applies.
    def run_verify(checkout_key:, digests:, raw_key: nil, required: nil, allow_unsigned: false, cosign_rc: 0, cosign_out: "")
      Dir.mktmpdir("diaberry-seal") do |dir|
        bin = File.join(dir, "bin")
        conf_dir = File.join(dir, "conf")
        checkout = File.join(dir, "checkout")
        FileUtils.mkdir_p [ bin, conf_dir, checkout ]
        File.write(File.join(bin, "docker"), FAKE_DOCKER)
        File.write(File.join(bin, "curl"), FAKE_CURL)
        FileUtils.chmod 0o755, [ File.join(bin, "docker"), File.join(bin, "curl") ]
        File.write(File.join(checkout, "cosign.pub"), checkout_key) if checkout_key
        log = File.join(dir, "calls.log")
        File.write(log, "")

        harness = File.join(checkout, "harness.sh")
        File.write(harness, <<~SH)
          #{HEAD}
          CONF_DIR="#{conf_dir}"
          #{CONSTANTS.join("\n")}
          #{ONE_LINERS.join("\n")}
          #{FUNCTIONS.join("\n")}
          verify_seal
        SH

        env = { "PATH" => "#{bin}:#{ENV['PATH']}", "FAKE_DOCKER_LOG" => log, "FAKE_REPO_DIGESTS" => digests,
                "FAKE_COSIGN_RC" => cosign_rc.to_s, "FAKE_COSIGN_OUT" => cosign_out, "FAKE_RAW_KEY" => raw_key.to_s,
                "TEST_ALLOW_UNSIGNED" => allow_unsigned.to_s, "HOME" => dir, "DOCKER_CONFIG" => File.join(dir, "none") }
        env["DIABERRY_REQUIRE_SEAL"] = required ? "1" : "0" unless required.nil?
        out, status = Open3.capture2e(env, "bash", harness)

        yield out, status, File.read(log).split(/\n(?=(?:curl|inspect|run|rm|volume|cp|exec) )/), conf_dir
      end
    end
end
