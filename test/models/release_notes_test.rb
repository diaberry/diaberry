require "test_helper"
require "open3"
require "tempfile"

# The release notes live in CHANGELOG.md and nowhere else (SPEC §13.4): the
# Promote workflow publishes a version's section as its GitHub Release, and
# refuses to ship a version that has none. GitHub's own generated notes list
# merged pull requests, work here lands as commits, and the pages they made were
# empty. Promote runs only on GitHub, so this runs the script it calls and reads
# the workflow for what must not drift.
class ReleaseNotesTest < ActiveSupport::TestCase
  ROOT = Rails.root
  SCRIPT = ROOT.join("script/release-notes").to_s
  CHANGELOG = ROOT.join("CHANGELOG.md")
  PROMOTE_YML = ROOT.join(".github/workflows/promote.yml")
  HEADING = /\A## (\d+\.\d+\.\d+) - (\d{4}-\d{2}-\d{2})\z/

  SAMPLE = <<~MD.freeze
    # Changelog

    Words before the first heading are nobody's notes.

    ## Unreleased

    - not shipped yet

    ## 1.2.0 - 2026-02-01

    ### Added
    - the new thing

    ### Fixed
    - the old thing

    ## 1.1.0 - 2026-01-01

    - last time

    ## 1.0.0 - 2025-12-01

    ## 0.9.01 - 2025-11-01

    - a version that only looks like 0.9.0
  MD

  # ---- the real file ---------------------------------------------------------

  test "the version in the VERSION file has notes, so a bump cannot ship without them" do
    version = ROOT.join("VERSION").read.strip
    out, err, status = run_script(version)

    assert status.success?, "CHANGELOG.md has nothing under '## #{version} - <date>', the version in VERSION: #{err}"
    assert_predicate out.strip, :present?
  end

  test "the changelog reads Unreleased, then every version once, newest first, each dated" do
    headings = CHANGELOG.read.lines.map(&:chomp).grep(/\A## /)

    assert_equal "## Unreleased", headings.first, "the heading for changes not yet shipped stays on top, even when empty"
    shipped = headings.drop(1)
    shipped.each { |heading| assert_match(HEADING, heading, "a version heading is '## 1.2.3 - 2026-01-31'") }

    versions = shipped.map { Gem::Version.new(it[HEADING, 1]) }
    assert_equal versions.uniq, versions, "a version has one section"
    assert_equal versions.sort.reverse, versions, "newest first"
    dates = shipped.map { it[HEADING, 2] }
    assert_equal dates.sort.reverse, dates, "a newer version is not dated before an older one"

    assert_equal ROOT.join("VERSION").read.strip, versions.first.to_s,
      "the newest section is the version in VERSION: changes not shipped yet go under Unreleased, and a bump turns Unreleased into the new version"
  end

  test "a section never names a newer version than its own, because it speaks for the day it shipped" do
    CHANGELOG.read.split(/^(?=## )/).each do |section|
      own = section[/\A## (\d+\.\d+\.\d+)/, 1] or next

      section.scan(/\b\d+\.\d+\.\d+\b/).each do |mentioned|
        assert_operator Gem::Version.new(mentioned), :<=, Gem::Version.new(own),
          "the #{own} notes mention #{mentioned}, which did not exist yet: say what was true then (not 'until #{mentioned}')"
      end
    end
  end

  test "every version the project has tagged has a section, none of them empty" do
    versions = CHANGELOG.read.scan(/^## (\d+\.\d+\.\d+) - /).flatten

    %w[0.1.0 1.0.0 1.0.1 2.0.0 2.0.1 3.0.0 3.0.1 3.0.2 3.0.3 3.5.0 3.6.0].each do |tagged|
      assert_includes versions, tagged, "v#{tagged} is a tag and has no section"
      assert_predicate run_script(tagged).last, :success?, "the section for #{tagged} is empty"
    end
  end

  # ---- the script ------------------------------------------------------------

  test "the script prints one version's section and nothing around it" do
    with_sample do |path|
      out, _, status = run_script("1.2.0", path)

      assert status.success?
      assert_equal "### Added\n- the new thing\n\n### Fixed\n- the old thing\n", out

      out, = run_script("1.1.0", path)
      assert_equal "- last time\n", out
    end
  end

  test "the script refuses a version with no section, and a section with nothing under it" do
    with_sample do |path|
      { "9.9.9" => "no notes for 9.9.9", "1.0.0" => "no notes for 1.0.0", "0.9.0" => "no notes for 0.9.0" }.each do |version, words|
        out, err, status = run_script(version, path)

        assert_not status.success?, "#{version} has no notes and was let through"
        assert_empty out
        assert_includes err, words
      end
    end
  end

  test "Unreleased is not a version, and neither is anything else that is not three numbers" do
    with_sample do |path|
      [ "Unreleased", "", "1.2", "v1.2.0", "1.2.0-rc1" ].each do |not_a_version|
        _, _, status = run_script(not_a_version, path)
        assert_equal 2, status.exitstatus, "#{not_a_version.inspect} was taken for a version"
      end
    end
  end

  test "a missing file is a refusal, not an empty release" do
    out, err, status = run_script("1.2.0", ROOT.join("tmp/no-such-changelog.md").to_s)

    assert_not status.success?
    assert_empty out
    assert_includes err, "does not exist"
  end

  # ---- promote.yml -----------------------------------------------------------

  test "promote refuses a version with no notes before it tags or moves anything, and makes the release from them" do
    steps = YAML.safe_load_file(PROMOTE_YML).fetch("jobs").fetch("promote").fetch("steps")
    run = steps.find { it["name"].to_s.start_with?("Promote edge HEAD") }["run"]
    gate = run.index('script/release-notes "$version"')

    assert gate, "promote never asks for the version's notes"
    assert_operator gate, :<, run.index("git tag -a")
    assert_operator gate, :<, run.index("git push origin")
    assert_operator gate, :<, run.index("docker buildx imagetools create")

    publish = steps.find { it["name"] == "Publish the GitHub Release" }["run"]
    assert_includes publish, 'script/release-notes "$version"'
    assert_includes publish, "--notes-file"
    assert_no_match(/--generate-notes/, PROMOTE_YML.read.gsub(/^\s*#.*$/, ""), "GitHub's generated notes list pull requests, and the pages they made were empty")
  end

  private
    def run_script(version, changelog = nil)
      out, err, status = Open3.capture3(*[ SCRIPT, version, changelog ].compact)
      [ out, err, status ]
    end

    def with_sample
      Tempfile.create([ "changelog", ".md" ]) do |file|
        file.write(SAMPLE)
        file.flush
        yield file.path
      end
    end
end
