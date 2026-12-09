require "test_helper"
require "tmpdir"
require_relative "../../support/age_archives"

# The padlock a host with no terminal keeps beside the diary (SPEC §13.3). Every
# test works in a temporary directory: a key written to the real `storage/`
# would be a padlock the nightly job then used.
class Backup::RecipientTest < ActiveSupport::TestCase
  PUBLIC_KEY = "age1pq1#{"q" * 120}".freeze
  PRIVATE_KEY = "AGE-SECRET-KEY-PQ-1#{"Z" * 40}".freeze

  setup do
    @dir = Pathname(Dir.mktmpdir("diaberry-recipient"))
    @path = @dir.join("backup_recipient")
  end

  teardown { FileUtils.remove_entry(@dir) }

  # An age-keygen that prints what the real one does (`-pq`), and a line of its
  # environment to the file named in its first argument.
  def fake_keygen(public_line: "# public key: #{PUBLIC_KEY}", private_line: PRIVATE_KEY, exit_status: 0)
    @dir.join("age-keygen").tap do |script|
      script.write(<<~SH)
        #!/bin/bash
        env > "$1"
        echo "# created: 2026-12-09T10:00:00Z"
        echo "#{public_line}"
        echo "#{private_line}"
        exit #{exit_status}
      SH
      script.chmod(0o755)
    end
  end

  test "it keeps a public key as one line, readable by its owner only" do
    assert_equal PUBLIC_KEY, Backup::Recipient.keep!(PUBLIC_KEY, path: @path)

    assert_equal "#{PUBLIC_KEY}\n", @path.read
    assert_equal 0o600, @path.stat.mode & 0o777
    assert_equal PUBLIC_KEY, Backup::Recipient.read(@path)
    assert Backup::Recipient.kept?(@path)
    assert_equal [ @path.basename.to_s ], @dir.children.map { it.basename.to_s }, "no half-written file is left beside it"
  end

  test "it never replaces a key that is kept" do
    Backup::Recipient.keep!(PUBLIC_KEY, path: @path)

    assert_raises(Backup::Recipient::Kept) { Backup::Recipient.keep!("age1pq1#{"p" * 120}", path: @path) }

    assert_equal PUBLIC_KEY, Backup::Recipient.read(@path)
    assert_equal [ @path.basename.to_s ], @dir.children.map { it.basename.to_s }
  end

  test "it keeps nothing that is not a post-quantum public key" do
    [ "", "garbage", "age1#{"q" * 58}", PRIVATE_KEY, "#{PUBLIC_KEY} extra", "age1pq1ABC" ].each do |offered|
      assert_raises(Backup::Recipient::Malformed, offered) { Backup::Recipient.keep!(offered, path: @path) }
    end

    assert_not @path.exist?
  end

  test "there is no key until one is kept, and a file that is not one is none" do
    assert_nil Backup::Recipient.read(@path)
    assert_not Backup::Recipient.kept?(@path)

    @path.write("not a key\n")
    assert_nil Backup::Recipient.read(@path)

    @path.write("")
    assert_nil Backup::Recipient.read(@path)
  end

  test "a key reached through a symlink is not read" do
    elsewhere = @dir.join("elsewhere").tap { it.write("#{PUBLIC_KEY}\n") }
    @path.make_symlink(elsewhere)

    assert_nil Backup::Recipient.read(@path)
  end

  test "it makes a pair from age-keygen, and a pair prints as its public half only" do
    out = @dir.join("environment.txt")
    pair = Backup::Recipient.generate(command: [ fake_keygen.to_s, out.to_s ])

    assert_equal PRIVATE_KEY, pair.private_key
    assert_equal PUBLIC_KEY, pair.public_key
    assert_not_includes pair.inspect, PRIVATE_KEY
    assert_not_includes pair.to_s, PRIVATE_KEY
    assert_not_includes "#{[ pair ]}", PRIVATE_KEY
  end

  test "age-keygen is given a PATH and nothing else of ours" do
    out = @dir.join("environment.txt")
    was = ENV["SECRET_KEY_BASE"]
    ENV["SECRET_KEY_BASE"] = "not-for-a-child"

    Backup::Recipient.generate(command: [ fake_keygen.to_s, out.to_s ])

    names = out.read.lines.map { it.split("=", 2).first }
    assert_includes names, "PATH"
    assert_not_includes names, "SECRET_KEY_BASE"
  ensure
    ENV["SECRET_KEY_BASE"] = was
  end

  test "a key that is not post-quantum is not used" do
    out = @dir.join("environment.txt").to_s
    classical = fake_keygen(public_line: "# public key: age1#{"q" * 58}",
                            private_line: "AGE-SECRET-KEY-1#{"Z" * 40}")

    assert_raises(Backup::Recipient::Unavailable) { Backup::Recipient.generate(command: [ classical.to_s, out ]) }
  end

  test "a failing or missing age-keygen is unavailable, and says nothing of what it printed" do
    out = @dir.join("environment.txt").to_s
    failing = fake_keygen(exit_status: 1)

    error = assert_raises(Backup::Recipient::Unavailable) { Backup::Recipient.generate(command: [ failing.to_s, out ]) }
    assert_not_includes error.message, PRIVATE_KEY

    assert_raises(Backup::Recipient::Unavailable) { Backup::Recipient.generate(command: [ @dir.join("nope").to_s ]) }
  end

  test "the real age-keygen makes a post-quantum pair" do
    skip AgeArchives::SKIP unless AgeArchives.post_quantum_capable?

    pair = Backup::Recipient.generate

    assert_match(/\Aage1pq1/, pair.public_key)
    assert_match(/\AAGE-SECRET-KEY-PQ-1/, pair.private_key)
    assert_equal pair.public_key, Backup::Recipient.keep!(pair.public_key, path: @path)
  end
end
