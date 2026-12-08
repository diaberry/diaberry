require "test_helper"
require "open3"

# The seal on an update (SPEC §13.5). This runs the real script/update, installed
# as diaberry-update, beside a fake `docker` on PATH that logs every call and
# answers from variables: what the pull found, what the registry recorded as the
# image's digest, and what the signature checker (cosign, run from its own image)
# says. So what is pinned here is what the updater asks of docker, in what order,
# and above all what it does NOT do when the answer is no: the running container,
# the snapshot and the new image's own code are all left alone.
class Updater::SealTest < ActiveSupport::TestCase
  SCRIPT = Rails.root.join("script/update").to_s
  DIGEST = "sha256:#{"ab12" * 16}".freeze
  REPO_DIGEST = "ghcr.io/example/diaberry@#{DIGEST}".freeze
  # A throwaway key made in memory for the run: the test needs the shape of a
  # public key, and the real one is the maintainer's to make and commit.
  KEY = OpenSSL::PKey::EC.generate("prime256v1").public_to_pem.freeze
  OTHER_KEY = OpenSSL::PKey::EC.generate("prime256v1").public_to_pem.freeze

  # Everything the script asks of docker. `exec` runs inside a scratch directory
  # that stands in for the container (and maps /rails/… into it); `run` is told
  # apart by what it runs: the checker, the version probe, or the new container.
  FAKE_DOCKER = <<~'SH'.freeze
    #!/bin/bash
    [ -z "${FAKE_DOCKER_LOG:-}" ] || echo "$*" >> "$FAKE_DOCKER_LOG"
    case "$1" in
      pull) exit "${FAKE_PULL_RC:-0}" ;;
      inspect)
        case "$3" in
          '{{.Id}}')    echo "${FAKE_NEW_ID:-sha256:new}" ;;
          '{{.Image}}') echo "${FAKE_CUR_ID:-sha256:cur}" ;;
          *RepoDigests*) printf '%s' "${FAKE_REPO_DIGESTS:-}" ;;
          *) exit 1 ;;
        esac ;;
      exec)
        shift
        [ "$1" != "-i" ] || shift
        [ "$1" = diaberry ] || exit 1
        shift
        args=()
        for a in "$@"; do
          case "$a" in /rails/*) args+=("$FAKE_CONTAINER_ROOT$a") ;; *) args+=("$a") ;; esac
        done
        cd "$FAKE_CONTAINER_ROOT" && exec "${args[@]}" ;;
      run)
        case "$*" in
          *sigstore/cosign*)
            if [ -n "${FAKE_COSIGN_OK_DIGEST:-}" ]; then
              case "$*" in *"$FAKE_COSIGN_OK_DIGEST"*) exit 0 ;; *) echo "Error: no matching signatures"; exit 12 ;; esac
            fi
            [ -z "${FAKE_COSIGN_OUT:-}" ] || echo "$FAKE_COSIGN_OUT"
            exit "${FAKE_COSIGN_RC:-0}" ;;
          *"--entrypoint cat"*) echo "4.0.0" ;;
          *) exit 0 ;;
        esac ;;
      *) exit 0 ;;
    esac
  SH

  test "a sealed update asks the checker about the recorded digest and the project's key, then goes ahead" do
    with_install(key: KEY) do |env|
      out, ok = update(env, "FAKE_REPO_DIGESTS" => "#{REPO_DIGEST}\n")

      assert ok, out
      assert_includes out, "Signature checked: this is the project's own build."
      assert_includes out, "Updated to Diaberry 4.0.0 and healthy."

      check = checker_calls(env)
      assert_equal 1, check.size, "one digest, one check: #{check.inspect}"
      call = check.first
      assert_includes call, Updater::SealTest.cosign_image, "the checker is the pinned image"
      assert_includes call, "verify --key env://COSIGN_PUBLIC_KEY --insecure-ignore-tlog=true #{REPO_DIGEST}"
      assert_includes call, "COSIGN_PUBLIC_KEY=#{KEY.strip}", "the project's key goes in as the key to check against"
      assert_not_includes call, "--tlog-upload", "checking never writes anywhere"

      assert_operator calls(env).index { it.start_with?("run --rm --user") }, :<, calls(env).index { it.include?("--entrypoint cat") },
                      "the new image is not started, even to read its version, until it has been checked"
      assert_equal "updated_from", JSON.parse(File.read(env[:status_path]))["result"]
    end
  end

  test "an image with two recorded digests is sealed if any one of them is" do
    other = "ghcr.io/example/diaberry@sha256:#{"cd34" * 16}"
    with_install(key: KEY, required: true) do |env|
      out, ok = update(env, "FAKE_REPO_DIGESTS" => "#{other}\n#{REPO_DIGEST}\n", "FAKE_COSIGN_OK_DIGEST" => DIGEST)

      assert ok, out
      assert_includes out, "Signature checked"
      assert_equal 2, checker_calls(env).size
    end
  end

  test "when the seal is required, a missing or wrong signature refuses and touches nothing" do
    with_install(key: KEY, required: true) do |env|
      out, ok = update(env, "FAKE_REPO_DIGESTS" => "#{REPO_DIGEST}\n", "FAKE_COSIGN_RC" => "10",
                            "FAKE_COSIGN_OUT" => "Error: no signatures found")

      assert_not ok
      assert_includes out, "Not updating: the new Diaberry is not signed by the project, so I can't tell it is the real one."
      assert_includes out, "The check said: Error: no signatures found"
      assert_includes out, "Your current Diaberry keeps running, untouched."
      assert_includes out, "#sealed-releases"
      assert_untouched env

      # About tells the person the same thing as every other failed update.
      assert_equal "update_failed", JSON.parse(File.read(env[:status_path]))["result"]
      assert_predicate Updater::Status.read(root: Pathname.new(File.join(env[:root], "storage"))), :failure_line
    end
  end

  test "a checker that could not confirm anything, for any reason, refuses with a different sentence" do
    with_install(key: KEY, required: true) do |env|
      out, ok = update(env, "FAKE_REPO_DIGESTS" => "#{REPO_DIGEST}\n", "FAKE_COSIGN_RC" => "1",
                            "FAKE_COSIGN_OUT" => "Error: GET https://ghcr.io/v2/: UNAUTHORIZED")

      assert_not ok
      assert_includes out, "Not updating: I couldn't check the new Diaberry's signature: the signature could not be confirmed: Error: GET https://ghcr.io/v2/: UNAUTHORIZED."
      assert_not_includes out, "is not signed by the project"
      assert_untouched env
    end
  end

  test "a checker docker cannot start refuses, and says docker was the problem" do
    with_install(key: KEY, required: true) do |env|
      out, ok = update(env, "FAKE_REPO_DIGESTS" => "#{REPO_DIGEST}\n", "FAKE_COSIGN_RC" => "125",
                            "FAKE_COSIGN_OUT" => "docker: Error response from daemon: no route to host")

      assert_not ok
      assert_includes out, "docker could not start the signature checker: docker: Error response from daemon: no route to host"
      assert_untouched env
    end
  end

  test "no public key on the machine refuses, and never runs a checker without one" do
    with_install(key: nil, required: true) do |env|
      out, ok = update(env, "FAKE_REPO_DIGESTS" => "#{REPO_DIGEST}\n")

      assert_not ok
      assert_includes out, "I couldn't check the new Diaberry's signature: the project's public key is missing."
      assert_empty checker_calls(env)
      assert_untouched env
    end
  end

  test "a copy that did not come from a registry has no digest to check and is refused when sealing is required" do
    with_install(key: KEY, required: true) do |env|
      out, ok = update(env, "FAKE_REPO_DIGESTS" => "")

      assert_not ok
      assert_includes out, "this copy did not come from a registry, so there is no signature to look up"
      assert_empty checker_calls(env)
      assert_untouched env
    end
  end

  # The way out for one machine: DIABERRY_REQUIRE_SEAL=0 in install.conf makes
  # the same failure a note, and the update goes ahead.
  test "DIABERRY_REQUIRE_SEAL=0 makes the same failure a note and the update goes ahead" do
    with_install(key: KEY, required: false) do |env|
      out, ok = update(env, "FAKE_REPO_DIGESTS" => "#{REPO_DIGEST}\n", "FAKE_COSIGN_RC" => "10",
                            "FAKE_COSIGN_OUT" => "Error: no signatures found")

      assert ok, out
      assert_includes out, "Note: the new Diaberry has no valid signature from the project (Error: no signatures found)."
      assert_includes out, "DIABERRY_REQUIRE_SEAL=0 is set here, so this is only a note"
      assert_includes out, "Updated to Diaberry 4.0.0 and healthy."
      assert_equal "updated_from", JSON.parse(File.read(env[:status_path]))["result"]
    end
  end

  test "the shipped default refuses what is not sealed" do
    assert_match(/^SEAL_REQUIRED_DEFAULT=1$/, File.read(SCRIPT), "1 in both scripts: every image is signed, so an unsigned one is refused; 0 would only report")
  end

  test "an install.conf that says nothing about it refuses an unsigned image and touches nothing" do
    with_install(key: KEY) do |env|
      out, ok = update(env, "FAKE_REPO_DIGESTS" => "#{REPO_DIGEST}\n", "FAKE_COSIGN_RC" => "10",
                            "FAKE_COSIGN_OUT" => "Error: no signatures found")

      assert_not ok
      assert_includes out, "Not updating: the new Diaberry is not signed by the project"
      assert_untouched env
    end
  end

  # BACKUP_ALLOW_PLAINTEXT's sister: deliberate, loud, and every run.
  test "DIABERRY_ALLOW_UNSIGNED=1 skips the check, says so loudly, and updates" do
    with_install(key: KEY, required: true) do |env|
      out, ok = update(env, "DIABERRY_ALLOW_UNSIGNED" => "1", "FAKE_COSIGN_RC" => "10")

      assert ok, out
      assert_includes out, "DIABERRY_ALLOW_UNSIGNED=1: NOT checking who built this image."
      assert_empty checker_calls(env), "an image you built yourself is not looked up anywhere"
      assert_includes out, "Updated to Diaberry 4.0.0 and healthy."
    end
  end

  test "the installer's opt-out, written into install.conf, is honoured by the nightly run" do
    with_install(key: KEY, required: true, conf: %(DIABERRY_ALLOW_UNSIGNED="1")) do |env|
      out, ok = update(env, "FAKE_COSIGN_RC" => "10")

      assert ok, out
      assert_includes out, "NOT checking who built this image."
      assert_empty checker_calls(env)
    end
  end

  test "an install that is already current checks nothing: there is nothing new to run" do
    with_install(key: KEY, required: true) do |env|
      out, ok = update(env, "FAKE_NEW_ID" => "sha256:cur", "FAKE_REPO_DIGESTS" => "#{REPO_DIGEST}\n", "FAKE_COSIGN_RC" => "10")

      assert ok, out
      assert_includes out, "already current"
      assert_empty checker_calls(env)
    end
  end

  # ---- the key ---------------------------------------------------------

  test "an install with no key yet takes it from the Diaberry already running, once" do
    with_install(key: nil, required: true, container_key: KEY) do |env|
      out, ok = update(env, "FAKE_REPO_DIGESTS" => "#{REPO_DIGEST}\n")

      assert ok, out
      assert_equal KEY, File.read(env[:key_path])
      assert_includes checker_calls(env).first, "COSIGN_PUBLIC_KEY=#{KEY.strip}"
    end
  end

  test "and on a quiet night with nothing to update, so the first run after a release that carries one is enough" do
    with_install(key: nil, container_key: KEY) do |env|
      out, ok = update(env, "FAKE_NEW_ID" => "sha256:cur")

      assert ok, out
      assert_equal KEY, File.read(env[:key_path])
    end
  end

  test "something that is not a public key is never taken as one" do
    with_install(key: nil, container_key: "-----BEGIN ENCRYPTED SIGSTORE PRIVATE KEY-----\nnope\n-----END ENCRYPTED SIGSTORE PRIVATE KEY-----\n") do |env|
      update(env, "FAKE_NEW_ID" => "sha256:cur")

      assert_not File.exist?(env[:key_path])
    end
  end

  test "an update that passed the check brings the project's new key with it, keeping the old one aside" do
    with_install(key: KEY, container_key: OTHER_KEY) do |env|
      out, ok = update(env, "FAKE_REPO_DIGESTS" => "#{REPO_DIGEST}\n")

      assert ok, out
      assert_includes out, "The project's signing key was brought up to date."
      assert_equal OTHER_KEY.strip, File.read(env[:key_path]).strip
      assert_equal KEY, File.read("#{env[:key_path]}.bak")
    end
  end

  # The one way an image could hand a machine a key of its own.
  test "an update that was not checked never changes the key" do
    with_install(key: KEY, container_key: OTHER_KEY, required: false) do |env|
      out, ok = update(env, "FAKE_REPO_DIGESTS" => "#{REPO_DIGEST}\n", "FAKE_COSIGN_RC" => "10")

      assert ok, out
      assert_equal KEY, File.read(env[:key_path])
      assert_not File.exist?("#{env[:key_path]}.bak")
    end
  end

  test "and neither does one run with the opt-out" do
    with_install(key: KEY, container_key: OTHER_KEY) do |env|
      update(env, "DIABERRY_ALLOW_UNSIGNED" => "1")

      assert_equal KEY, File.read(env[:key_path])
    end
  end

  # ---- diaberry-update --seal -----------------------------------------

  test "--seal says the running Diaberry is sealed, reading the digests of the image that runs" do
    with_install(key: KEY) do |env|
      out, status = run_update([ "--seal" ], env, "FAKE_REPO_DIGESTS" => "#{REPO_DIGEST}\n", "FAKE_CUR_ID" => "sha256:running")

      assert status.success?, out
      assert_includes out, "Sealed: the Diaberry running here carries the project's signature."
      assert_includes calls(env), "inspect --format {{range .RepoDigests}}{{println .}}{{end}} sha256:running"
      assert_includes checker_calls(env).first, REPO_DIGEST
      assert_not calls(env).any? { it.start_with?("pull") }, "it looks, it does not fetch"
    end
  end

  test "--seal exits 1 for an unsigned one and 2 when it could not check" do
    with_install(key: KEY) do |env|
      out, status = run_update([ "--seal" ], env, "FAKE_REPO_DIGESTS" => "#{REPO_DIGEST}\n", "FAKE_COSIGN_RC" => "10",
                                                  "FAKE_COSIGN_OUT" => "Error: no signatures found")
      assert_equal 1, status.exitstatus
      assert_includes out, "Not sealed: the Diaberry running here has no valid signature from the project."

      out, status = run_update([ "--seal" ], env, "FAKE_REPO_DIGESTS" => "")
      assert_equal 2, status.exitstatus
      assert_includes out, "Not checked: this copy did not come from a registry"
    end
  end

  test "an unknown flag's usage line names --seal" do
    with_install(key: KEY) do |env|
      out, status = run_update([ "--nonsense" ], env)

      assert_not status.success?
      assert_includes out, "--seal"
    end
  end

  # ---- the registry's own sign-in ------------------------------------

  test "a private registry's sign-in, when docker keeps it in its own file, is handed to the checker read-only" do
    with_install(key: KEY) do |env|
      cfg = File.join(env[:home], "docker-config")
      FileUtils.mkdir_p(cfg)
      File.write(File.join(cfg, "config.json"), { auths: { "ghcr.io" => { auth: "dXNlcjpwYXNz" } } }.to_json)

      update(env, "FAKE_REPO_DIGESTS" => "#{REPO_DIGEST}\n", "DOCKER_CONFIG" => cfg)

      assert_includes checker_calls(env).first, "-v #{cfg}/config.json:/seal-docker/config.json:ro -e DOCKER_CONFIG=/seal-docker"
    end
  end

  # A helper (a Mac's keychain) cannot be reached from inside a container, and
  # a config that names one would make the checker fail on a public image too.
  test "a config that names a credential helper is not handed over" do
    with_install(key: KEY) do |env|
      cfg = File.join(env[:home], "docker-config")
      FileUtils.mkdir_p(cfg)
      File.write(File.join(cfg, "config.json"), { auths: {}, credsStore: "osxkeychain" }.to_json)

      update(env, "FAKE_REPO_DIGESTS" => "#{REPO_DIGEST}\n", "DOCKER_CONFIG" => cfg)

      assert_not_includes checker_calls(env).first, "/seal-docker"
    end
  end

  test "the checker runs as whoever runs the updater, so a file it is handed can be read" do
    with_install(key: KEY) do |env|
      update(env, "FAKE_REPO_DIGESTS" => "#{REPO_DIGEST}\n")

      assert_includes checker_calls(env).first, "--user #{Process.uid}:#{Process.gid}"
    end
  end

  # ---- what is pinned -------------------------------------------------

  test "the checker's image is pinned by digest" do
    assert_match(/\Aghcr\.io\/sigstore\/cosign\/cosign:v\d+\.\d+\.\d+@sha256:\h{64}\z/, self.class.cosign_image)
  end

  def self.cosign_image = File.read(SCRIPT)[/^COSIGN_IMAGE="([^"]+)"$/, 1]

  private
    # A fake HOME holding install.conf (and, if asked, the key), a fake container
    # root, a fake docker, and a fake curl so the health check answers at once.
    def with_install(key:, required: nil, conf: nil, container_key: nil)
      skip "a real install lives in /etc/diaberry" if File.exist?("/etc/diaberry/install.conf")

      Dir.mktmpdir do |dir|
        conf_dir = File.join(dir, "home/.config/diaberry")
        root = File.join(dir, "container")
        bin = File.join(dir, "bin")
        FileUtils.mkdir_p [ conf_dir, File.join(root, "storage/updater"), File.join(root, "rails/script"), bin ]
        File.write(File.join(conf_dir, "install.conf"), <<~CONF)
          DIABERRY_IMAGE="ghcr.io/example/diaberry"
          DIABERRY_CHANNEL="stable"
          DIABERRY_RUN_ARGS="-p 3000:3000"
          DIABERRY_ENV_FILE="/dev/null"
          #{%(DIABERRY_REQUIRE_SEAL="#{required ? 1 : 0}") unless required.nil?}
          #{conf}
        CONF
        key_path = File.join(conf_dir, "cosign.pub")
        File.write(key_path, key) if key
        File.write(File.join(root, "rails/script/cosign.pub"), container_key) if container_key
        File.write(File.join(bin, "docker"), FAKE_DOCKER)
        File.write(File.join(bin, "curl"), "#!/bin/bash\nexit 0\n")
        FileUtils.chmod 0o755, [ File.join(bin, "docker"), File.join(bin, "curl") ]
        FileUtils.cp(SCRIPT, File.join(bin, "diaberry-update"))
        FileUtils.chmod 0o755, File.join(bin, "diaberry-update")
        File.write(File.join(root, "VERSION"), "3.0.4\n")

        yield conf: File.join(conf_dir, "install.conf"), conf_dir: conf_dir, key_path: key_path, home: File.join(dir, "home"),
              root: root, bin: bin, status_path: File.join(root, "storage/updater/status.json"),
              log: File.join(dir, "docker.log")
      end
    end

    def run_update(args, env, extra = {})
      vars = { "HOME" => env[:home], "PATH" => "#{env[:bin]}:#{ENV['PATH']}", "FAKE_CONTAINER_ROOT" => env[:root],
               "FAKE_DOCKER_LOG" => env[:log], "DOCKER_CONFIG" => File.join(env[:home], "no-docker-config") }.merge(extra)
      Open3.capture2e(vars, "bash", File.join(env[:bin], "diaberry-update"), *args)
    end

    def update(env, extra = {})
      out, status = run_update([], env, extra)
      [ out, status.success? ]
    end

    # The log is one line per call, except that a call carrying the key spans
    # the key's own lines; calls start where a line starts with a docker verb.
    def calls(env)
      return [] unless File.exist?(env[:log])
      File.read(env[:log]).split(/\n(?=(?:pull|inspect|exec|run|rm|image|logs) )/)
    end

    def checker_calls(env) = calls(env).select { it.include?("sigstore/cosign") }

    # Refused: the running container, the data and the new image's own code were
    # all left exactly as they were, and the update did not leave a half-step.
    def assert_untouched(env)
      log = calls(env)
      assert log.none? { it.start_with?("rm ") }, "the running container is not removed: #{log.inspect}"
      assert log.none? { it.start_with?("run -d") }, "no new container is started: #{log.inspect}"
      assert log.none? { it.include?("--entrypoint cat") }, "the new image is not run, even to read its version: #{log.inspect}"
      assert log.none? { it.include?("storage/pre-update") }, "no snapshot is taken for an update that will not happen: #{log.inspect}"
      assert_not File.exist?(File.join(env[:conf_dir], "previous-image")), "nothing to roll back to, because nothing changed"
    end
end
