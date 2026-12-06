require "test_helper"
require "tmpdir"
require_relative "../../support/age_archives"

# Which kind of key an archive was locked with (SPEC §8.8 item 7, §13.3), read
# from the first lines age writes in the clear. These are the real first lines
# of files made by age 1.4.0, cut short, so no age is needed to run the test
# (the round trip with a real one is in key_round_trip_test.rb).
class Backup::KeyTest < ActiveSupport::TestCase
  CLASSICAL = AgeArchives::CLASSICAL
  POST_QUANTUM = AgeArchives::POST_QUANTUM

  setup { @dir = Pathname(Dir.mktmpdir("diaberry-key")) }
  teardown { FileUtils.remove_entry(@dir) }

  def of(content)
    path = @dir.join("diaberry-2026-11-27.tar.age")
    path.binwrite(content)
    Backup::Key.of(path)
  end

  test "an X25519 recipient is the classical kind" do
    assert_equal :classical, of(CLASSICAL)
  end

  test "a hybrid ML-KEM-768 recipient is the post-quantum kind, though its line is longer than what is read" do
    assert_operator POST_QUANTUM.bytesize, :>, Backup::Key::PEEK
    assert_equal :post_quantum, of(POST_QUANTUM)
  end

  test "only the first two lines are read, never more than a few hundred bytes" do
    assert_equal 256, Backup::Key::PEEK
    # What follows is binary and health data, and is never looked at.
    assert_equal :classical, of(CLASSICAL + (0..255).map(&:chr).join.b * 100)
  end

  test "what is neither is nobody's business: a plugin, a passphrase, a plaintext archive" do
    {
      "a passphrase" => "age-encryption.org/v1\n-> scrypt c2FsdA 18\nbody\n",
      "an ssh key" => "age-encryption.org/v1\n-> ssh-ed25519 abcd efgh\nbody\n",
      "a hardware plugin" => "age-encryption.org/v1\n-> piv-p256 abcd efgh\nbody\n",
      "a plaintext tar" => "diaberry.sqlite3\x00\x00\x00ustar".b,
      "an armored file" => "-----BEGIN AGE ENCRYPTED FILE-----\nYWdl\n-----END AGE ENCRYPTED FILE-----\n",
      "a file of another age version" => "age-encryption.org/v2\n-> X25519 abcd\n",
      "a header with no recipient" => "age-encryption.org/v1\n",
      "a header cut off in the type" => "age-encryption.org/v1\n-> X25",
      "an empty file" => "",
      "a stanza that is only an arrow" => "age-encryption.org/v1\n-> \n"
    }.each do |what, content|
      assert_nil of(content), what
    end
  end

  test "a file that is not there, or cannot be opened, says nothing and raises nothing" do
    assert_nil Backup::Key.of(@dir.join("gone.tar.age"))
    assert_nil Backup::Key.of(@dir)
    skip "root can open anything" if Process.uid.zero?

    path = @dir.join("shut.tar.age").tap { it.binwrite(CLASSICAL) }
    path.chmod(0o000)
    assert_nil Backup::Key.of(path)
  ensure
    path&.chmod(0o644)
  end
end
