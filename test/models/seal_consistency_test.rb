require "test_helper"

# What cannot be run from a test, pinned by reading it (SPEC §13.5): GitHub's
# workflows run only on GitHub, so this reads them. It asserts the properties
# whose loss would be silent: a signing step that quietly writes to a public
# log, a retag that is not checked, a checker pinned in one place and not in
# another, a public key that is really the private one.
class SealConsistencyTest < ActiveSupport::TestCase
  ROOT = Rails.root
  INSTALL = ROOT.join("script/install").read
  UPDATE = ROOT.join("script/update").read
  DOCKER_YML = ROOT.join(".github/workflows/docker.yml")
  PROMOTE_YML = ROOT.join(".github/workflows/promote.yml")
  COSIGN_IMAGE = /ghcr\.io\/sigstore\/cosign\/cosign:v\d+\.\d+\.\d+@sha256:\h{64}/

  # ---- the checker, pinned once, in every place that uses it -------------

  test "every place that runs the checker names the same image, pinned by digest" do
    found = {
      "script/install" => INSTALL[/^COSIGN_IMAGE="([^"]+)"/, 1],
      "script/update" => UPDATE[/^COSIGN_IMAGE="([^"]+)"/, 1],
      "docker.yml" => DOCKER_YML.read[/COSIGN_IMAGE: (\S+)/, 1],
      "promote.yml" => PROMOTE_YML.read[/COSIGN_IMAGE: (\S+)/, 1],
      "maintainer's guide" => ROOT.join("docs/guide/maintainers.md").read[COSIGN_IMAGE]
    }

    found.each { |where, image| assert_match(/\A#{COSIGN_IMAGE}\z/, image.to_s, "#{where} does not pin the checker by digest") }
    assert_equal 1, found.values.uniq.size, "the checker is pinned differently in different places: #{found.inspect}"
  end

  test "the two scripts carry the same check, word for word, and the same default" do
    %w[image_repo check_seal].each do |name|
      from_install = INSTALL[/^#{name}\(\) \{.*?^\}\n/m]
      from_update = UPDATE[/^#{name}\(\) \{.*?^\}\n/m]

      assert from_install, "#{name} is not in script/install"
      assert_equal from_update, from_install, "#{name} differs between script/install and script/update"
    end
    assert_equal UPDATE[/^SEAL_REQUIRED_DEFAULT=\d$/], INSTALL[/^SEAL_REQUIRED_DEFAULT=\d$/]
    assert_equal UPDATE[/^SEAL_DOCS=.*$/], INSTALL[/^SEAL_DOCS=.*$/]
  end

  test "the refusal points at a heading that exists" do
    anchor = UPDATE[/^SEAL_DOCS=".*#([a-z-]+)"$/, 1]

    assert_equal "sealed-releases", anchor
    assert_match(/^#+ Sealed releases$/, ROOT.join("docs/guide/operating.md").read)
  end

  # ---- signing, and what it must never do -------------------------------

  test "no workflow can ask for an identity token, so keyless signing cannot happen" do
    [ DOCKER_YML, PROMOTE_YML, ROOT.join(".github/workflows/ci.yml") ].each do |path|
      assert_no_match(/id-token/, without_comments(path), "#{path.basename} must not be able to mint an OIDC token (it would put the owner's identity in a public log)")
    end
  end

  test "every cosign sign call is key-based and keeps off the public log" do
    signs = commands(DOCKER_YML, PROMOTE_YML).select { it.match?(/\bcosign sign\b/) }

    assert_equal 1, signs.size, "one place signs: #{signs.inspect}"
    signs.each do |call|
      assert_includes call, "--key env://COSIGN_PRIVATE_KEY"
      assert_includes call, "--tlog-upload=false", "without this cosign writes to Sigstore's public log"
      assert_includes call, "--use-signing-config=false", "cosign 3 contacts Sigstore's services for a signing config by default"
      assert_no_match(/--(identity-token|fulcio|oidc)/, call)
    end
  end

  test "every verify reads with the project's key and does not ask a transparency log" do
    verifies = commands(DOCKER_YML, PROMOTE_YML).select { it.match?(/\bverify --key\b/) }

    assert_equal 2, verifies.size, "docker.yml reads its own seal back; promote.yml has one function that checks"
    verifies.each { |call| assert_includes call, "--insecure-ignore-tlog=true" }
    assert_includes verifies.join("\n"), "--key env://COSIGN_PUBLIC_KEY"
  end

  test "the private key and its password are only ever read from secrets, and never printed" do
    [ DOCKER_YML, PROMOTE_YML ].each do |path|
      text = without_comments(path)
      assert_no_match(/(echo|printf|cat)[^\n]*\$\{?COSIGN_(PRIVATE_KEY|PASSWORD)/, text, "a secret's value must never reach the log")
      assert_no_match(/set -\w*x|bash -\w*x/, text, "a traced shell prints every command, secrets included")
      text.scan(/secrets\.(\w+)/).flatten.uniq.each do |name|
        assert_includes %w[GITHUB_TOKEN PROMOTE_TOKEN COSIGN_PRIVATE_KEY COSIGN_PASSWORD], name
      end
    end
    assert_no_match(/COSIGN_PRIVATE_KEY/, without_comments(PROMOTE_YML), "promote.yml verifies; it never needs the private key")
  end

  # ---- docker.yml: nothing is tagged until it is sealed -----------------

  test "the build refuses without the key before it builds, and the tag moves only after the seal" do
    steps = workflow_steps(DOCKER_YML, "edge")
    names = steps.map { it["name"] || it["uses"] }
    refuse = names.index("Refuse to build without the signing key")
    build = names.index("Build and push by digest (amd64 + arm64)")
    seal = names.index("Seal the image")
    move = names.index("Point :edge at the sealed image")

    assert [ refuse, build, seal, move ].all?, names.inspect
    assert_operator refuse, :<, build
    assert_operator build, :<, seal
    assert_operator seal, :<, move

    build_step = steps[build]
    assert_nil build_step["with"]["tags"], "a tag here would publish the image before it is sealed"
    assert_includes build_step["with"]["outputs"], "push-by-digest=true"
    assert_equal "build", build_step["id"]
    assert_includes steps[seal]["env"]["DIGEST"], "steps.build.outputs.digest"

    # A missing secret is a red job that says what is missing and how to fix it.
    gate = steps[refuse]
    assert_equal({ "COSIGN_PRIVATE_KEY" => "${{ secrets.COSIGN_PRIVATE_KEY }}", "COSIGN_PASSWORD" => "${{ secrets.COSIGN_PASSWORD }}" }, gate["env"])
    assert_includes gate["run"], "maintainers.md"
    assert_includes gate["run"], "exit 1"
    assert_includes gate["run"], "script/cosign.pub"
  end

  test "the Docker workflow reads the seal back with the committed key before it moves :edge" do
    seal = workflow_steps(DOCKER_YML, "edge").find { it["name"] == "Seal the image" }

    assert_operator seal["run"].index("cosign sign"), :<, seal["run"].index("cosign verify")
    assert_includes seal["run"], "COSIGN_PUBLIC_KEY=\"$(cat script/cosign.pub)\""
  end

  test "the end-to-end job runs the host's own check against what was just pushed" do
    install = workflow_steps(DOCKER_YML, "install_test")
    texts = install.filter_map { it["run"] }.join("\n")

    assert_includes texts, 'grep -q "Signature checked" install.log'
    assert_includes texts, "diaberry-update --seal"
  end

  # ---- promote.yml: refuse first, retag, read both tags back ------------

  test "promote refuses an unsealed :edge before it tags, moves main or retags, and checks both tags afterwards" do
    run = workflow_steps(PROMOTE_YML, "promote").find { it["name"].to_s.start_with?("Promote edge HEAD") }["run"]
    verify_edge = run.index('verify_sealed "$IMAGE@$digest"')

    assert verify_edge, "the digest is never verified"
    assert_operator verify_edge, :<, run.index("git tag -a")
    assert_operator verify_edge, :<, run.index("git push origin")
    assert_operator verify_edge, :<, run.index("docker buildx imagetools create")

    after = run[run.index("docker buildx imagetools create")..]
    assert_includes after, 'for tag in "$version" stable'
    assert_includes after, 'verify_sealed "$IMAGE:$tag"'
    assert_equal 2, run.scan("verify_sealed \"").size, "the digest before anything moves, and each tag (in the loop) after"
    assert_includes after, '"$got" != "$digest"'
  end

  # ---- the public key, once the maintainer has committed it -------------

  # Nothing here is the real key and nothing may stand in for it: until the
  # maintainer makes the pair and commits the public half, there is no file, and
  # this says so rather than passing. Once there is one, it must be what the
  # guide asked for.
  test "script/cosign.pub, once committed, is a P-256 public key and not the private one" do
    path = ROOT.join("script/cosign.pub")
    skip "script/cosign.pub is not committed yet: the maintainer makes the key pair (docs/guide/maintainers.md, 'Sealing releases')" unless path.exist?

    pem = path.read
    assert_no_match(/PRIVATE/, pem, "this must be the PUBLIC half (cosign.pub), never cosign.key")
    assert_match(/\A-----BEGIN PUBLIC KEY-----\n/, pem)

    key = OpenSSL::PKey.read(pem)
    assert_kind_of OpenSSL::PKey::EC, key
    assert_equal "prime256v1", key.group.curve_name, "cosign generate-key-pair makes P-256 keys"
    assert_not key.private?
  end

  test "the key file is shipped in the image the hosts take it from" do
    assert_no_match(%r{^/?script\b}, ROOT.join(".dockerignore").read, "script/ is the image's /rails/script, where the updater reads the key from")
  end

  private
    def without_comments(path) = path.read.gsub(/^\s*#.*$/, "")

    def workflow_steps(path, job) = YAML.safe_load_file(path).fetch("jobs").fetch(job).fetch("steps")

    # The shell lines of every `run:` block, with line continuations joined, so a
    # call split over three lines is one string.
    def commands(*paths)
      paths.flat_map { |path|
        YAML.safe_load_file(path)["jobs"].values.flat_map { |job| job["steps"].filter_map { it["run"] } }
      }.flat_map { it.gsub(/\\\n\s*/, " ").lines.map(&:strip) }
    end
end
