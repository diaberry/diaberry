require "test_helper"
require "open3"
require "digest"
require "tmpdir"

# The age the image ships (SPEC §13.3). Debian's own is 1.2.1, which cannot make
# a post-quantum key, so the Dockerfile downloads the project's release binary at
# an exact version and checks it against a SHA-256 written in the Dockerfile.
# The image cannot be built inside a test, so this holds the parts of that
# arrangement that can drift unseen: a version bump that forgets a checksum, a
# download that is no longer checked, an apt line that brings Debian's age back.
#
# AGE_PINS=1 also downloads the two release files and compares them with the
# pins, for the day the version is changed. It needs the network, so it is off
# by default, like the performance suite is.
class DockerfileAgeTest < ActiveSupport::TestCase
  DOCKERFILE = Rails.root.join("Dockerfile").read.freeze
  CI = Rails.root.join(".github/workflows/ci.yml").read.freeze

  def pin(name) = DOCKERFILE[/^ARG #{name}=(\S+)$/, 1]

  # The `age` stage, from its FROM to the next one.
  def age_stage = DOCKERFILE[/^FROM base AS age$.*?(?=^FROM )/m]

  test "the version is exact and new enough to make post-quantum keys" do
    assert_match(/\A\d+\.\d+\.\d+\z/, pin("AGE_VERSION"), "an exact version, not a range or a tag like latest")
    assert_operator Gem::Version.new(pin("AGE_VERSION")), :>=, Gem::Version.new("1.3.0"),
                    "age-keygen -pq arrived in 1.3.0"
  end

  test "both architectures have a checksum" do
    %w[AGE_SHA256_AMD64 AGE_SHA256_ARM64].each do |name|
      assert_match(/\A\h{64}\z/, pin(name), name)
    end
    assert_not_equal pin("AGE_SHA256_AMD64"), pin("AGE_SHA256_ARM64")
  end

  test "Debian's age is not installed, which is the old one" do
    installs = DOCKERFILE.scan(/apt-get install[^\n]*(?:\\\n[^\n]*)*/).join(" ")

    assert_predicate installs, :present?
    assert_no_match(/(?<![\w-])age(?![\w-])/, installs)
  end

  test "the download is the project's release, and is checked before it is unpacked" do
    stage = age_stage

    assert stage, "the age stage was not found"
    assert_includes stage, "https://github.com/FiloSottile/age/releases/download/v${AGE_VERSION}/"
    code = stage.lines.reject { it.lstrip.start_with?("#") }.join
    assert_equal 1, code.scan("https://").size, "no other address is fetched in this stage"
    assert_operator stage.index("sha256sum -c -"), :<, stage.index("tar -xzf"), "checked first, then unpacked"
    assert_includes stage, 'echo "${sha256}  /tmp/age.tar.gz"'
    assert_includes stage, "dpkg --print-architecture"
    assert_includes stage, "amd64) sha256=\"$AGE_SHA256_AMD64\""
    assert_includes stage, "arm64) sha256=\"$AGE_SHA256_ARM64\""
    assert_match(/\*\) echo "No age build is pinned for \$arch" >&2; exit 1/, stage, "another architecture stops the build")
  end

  test "the build proves the binary it unpacked, and that it can make a post-quantum key" do
    assert_includes age_stage, 'test "$(age --version)" = "v${AGE_VERSION}"'
    assert_includes age_stage, "age-keygen -pq"
  end

  # A locked backup (SPEC §8.12.7) is made with `age -e -j batchpass`, which
  # starts age-plugin-batchpass from PATH. Without the plugin beside age the
  # download would fail on every install.
  test "the plugin that reads a passphrase from a pipe is unpacked, proved, and shipped" do
    assert_includes age_stage, "age/age age/age-keygen age/age-plugin-batchpass"
    assert_includes age_stage, "age -e -j batchpass"
    assert_includes age_stage, "age -d -j batchpass"
    assert_includes DOCKERFILE[/^FROM base$.*/m], "/usr/local/bin/age-plugin-batchpass"
    assert_includes CI, "age/age age/age-keygen age/age-plugin-batchpass"
  end

  test "only the binaries and the licence reach the final image" do
    final = DOCKERFILE[/^FROM base$.*/m]

    assert_includes final, "COPY --from=age /usr/local/bin/age /usr/local/bin/age-keygen /usr/local/bin/age-plugin-batchpass /usr/local/bin/"
    assert_includes final, "COPY --from=age /usr/share/doc/age /usr/share/doc/age"
    assert_equal 2, final.scan("--from=age").size
  end

  # The tests of the real thing need an age that can make a post-quantum key,
  # and an ubuntu runner has one that cannot. CI installs the image's own, read
  # from the same lines, so the two cannot be different versions.
  test "CI installs the version the image ships, from the Dockerfile's own lines" do
    assert_includes CI, "sed -n 's/^ARG AGE_VERSION=//p' Dockerfile"
    assert_includes CI, "sed -n 's/^ARG AGE_SHA256_AMD64=//p' Dockerfile"
    assert_includes CI, "sha256sum -c -"
    assert_equal pin("AGE_VERSION"), DOCKERFILE.lines.grep(/^ARG AGE_VERSION=/).first.strip.split("=").last
  end

  test "the pins are the release's own files (AGE_PINS=1, needs the network)" do
    skip "AGE_PINS=1 downloads both release files to compare them with the pins" unless ENV["AGE_PINS"] == "1"

    { "amd64" => pin("AGE_SHA256_AMD64"), "arm64" => pin("AGE_SHA256_ARM64") }.each do |arch, pinned|
      Dir.mktmpdir("age-pin") do |dir|
        file = File.join(dir, "age.tar.gz")
        url = "https://github.com/FiloSottile/age/releases/download/v#{pin("AGE_VERSION")}/" \
              "age-v#{pin("AGE_VERSION")}-linux-#{arch}.tar.gz"
        _out, err, status = Open3.capture3("curl", "-fsSL", "--retry", "3", "-o", file, url)

        assert status.success?, err
        assert_equal pinned, Digest::SHA256.file(file).hexdigest, "#{arch} does not match the release"
      end
    end
  end
end
