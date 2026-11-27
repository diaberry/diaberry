require "test_helper"
require "tmpdir"

# Whether the nightly backup is happening, as Profile → About and the card say
# it (SPEC §8.8 item 7). It reads the newest archive's name and time and
# nothing else, so every test here builds a temporary directory and sets times
# with File.utime. The clock is 27 November 2026, 15:00 UTC, and with no account
# the user's day is UTC's.
class Backup::StatusTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 11, 27, 15, 0)

  setup do
    @dir = Pathname(Dir.mktmpdir("diaberry-backup-status"))
    travel_to NOW
  end

  teardown do
    travel_back
    Current.reset
    FileUtils.chmod_R(0o755, @dir)
    FileUtils.remove_entry(@dir)
  end

  def archive(name, at, content: "x")
    @dir.join(name).tap do |file|
      file.write(content)
      stamp = Time.zone.parse(at).to_time
      File.utime(stamp, stamp, file)
    end
  end

  def status(updater: true, directory: @dir) = Backup::Status.read(directory: directory, updater: updater)

  # What About would hold: an updater that checked at `checked_at`.
  def update(checked_at: "2026-11-27T04:12:00Z", result: "up_to_date")
    Updater::Status.new(result: result, detail: "", channel: "stable", production: true,
                        checked_at: checked_at && Time.zone.parse(checked_at), updated_at: nil)
  end

  def no_updater
    Updater::Status.new(result: nil, detail: "", channel: nil, checked_at: nil, updated_at: nil, production: true)
  end

  # ---- where it looks ----------------------------------------------------

  test "a directory that is not there is no backup, and nothing raises" do
    gone = status(directory: @dir.join("not-here"))

    assert_equal :none, gone.state
    assert_nil gone.made_at
  end

  test "something that is not a directory is no backup either" do
    file = @dir.join("a-file").tap { it.write("x") }

    assert_equal :none, status(directory: file).state
  end

  test "a directory that cannot be listed is no backup, and nothing raises" do
    skip "root can list anything" if Process.uid.zero?
    shut = @dir.join("shut").tap(&:mkpath)
    shut.join("diaberry-2026-11-27.tar.age").write("x")
    shut.chmod(0o000)

    assert_equal :none, status(directory: shut).state
  ensure
    shut&.chmod(0o755)
  end

  test "an empty directory is no backup" do
    assert_equal :none, status.state
    assert_nil status.made_at
  end

  # ---- the newest, by time -----------------------------------------------

  test "the newest archive wins, by modification time and not by name" do
    archive("diaberry-2026-11-20.tar.age", "2026-11-20T03:30:00Z")
    archive("diaberry-2026-11-26.tar.age", "2026-11-26T03:30:00Z")
    # The name says December, the file says it was written long ago: the clock
    # in a container is UTC and a name is only a name.
    archive("diaberry-2026-12-31.tar.age", "2026-11-10T03:30:00Z")

    assert_equal Time.utc(2026, 11, 26, 3, 30), status.made_at
  end

  test "a plaintext .tar counts" do
    archive("diaberry-2026-11-26.tar", "2026-11-26T03:30:00Z")

    assert_equal :fresh, status.state
  end

  test "only archives count: not a symlink, a directory, a partial file or a stranger" do
    old = archive("diaberry-2026-11-01.tar.age", "2026-11-01T03:30:00Z")
    elsewhere = Pathname(Dir.mktmpdir("diaberry-elsewhere"))
    target = elsewhere.join("diaberry-2026-11-27.tar.age").tap { it.write("x") }
    File.symlink(target, @dir.join("diaberry-2026-11-27.tar.age"))
    @dir.join("diaberry-2026-11-27.tar").mkpath
    archive("diaberry-2026-11-27.tar.age.partial", "2026-11-27T10:00:00Z")
    archive("notes.txt", "2026-11-27T10:00:00Z")
    archive("other.tar.age", "2026-11-27T10:00:00Z")
    (@dir / "older").mkpath
    archive("older/diaberry-2026-11-27.tar.age", "2026-11-27T10:00:00Z")

    assert_equal File.mtime(old), status.made_at
    assert_equal :stale, status.state
  ensure
    FileUtils.remove_entry(elsewhere) if elsewhere
  end

  # A file's contents are health data and are not this class's business: only
  # its name and its time are read, which a file that cannot be opened proves.
  test "an archive that cannot be opened still counts" do
    skip "root can open anything" if Process.uid.zero?
    closed = archive("diaberry-2026-11-26.tar.age", "2026-11-26T03:30:00Z")
    closed.chmod(0o000)

    assert_equal :fresh, status.state
  ensure
    closed&.chmod(0o644)
  end

  # ---- fresh, stale, none --------------------------------------------------

  test "three days is the limit, to the second" do
    assert_equal 3.days, Backup::Status::STALE_AFTER

    archive("diaberry-a.tar.age", "2026-11-24T15:00:00Z")
    assert_equal :fresh, status.state, "exactly three days is not past it"

    archive("diaberry-a.tar.age", "2026-11-24T14:59:59Z")
    assert_equal :stale, status.state
  end

  test "a time in the future is not stale" do
    archive("diaberry-a.tar.age", "2026-11-27T17:00:00Z")

    assert_equal :fresh, status.state
  end

  # ---- the line ------------------------------------------------------------

  test "a fresh backup says when it was made, in the words About already uses" do
    {
      "2026-11-27T04:12:00Z" => "Backup made this morning",
      "2026-11-27T13:00:00Z" => "Backup made today",
      "2026-11-26T03:30:00Z" => "Backup made last night",
      "2026-11-25T03:30:00Z" => "Backup made on 25 November"
    }.each do |at, line|
      archive("diaberry-a.tar.age", at)

      assert_equal line, status.line, at
      assert_equal :fresh, status.state
    end
  end

  test "an old backup says when, as a fact" do
    archive("diaberry-a.tar.age", "2026-11-22T03:30:00Z")

    assert_equal :stale, status.state
    assert_equal "Last backup made on 22 November", status.line
  end

  test "no archive, with an updater reporting, says how to start" do
    assert_equal "No backup yet. Run diaberry-backup on the server to start nightly backups.", status.line
  end

  test "no archive and no updater reporting says nothing, because the command is not there" do
    assert_nil status(updater: false).line
    assert_nil status(updater: nil).line
  end

  test "an archive is told wherever the copy runs" do
    archive("diaberry-a.tar.age", "2026-11-26T03:30:00Z")

    assert_equal "Backup made last night", status(updater: false).line
  end

  # ---- what needs saying to the person ---------------------------------------

  test "the card is for backups that are not on or have stopped, and only where the command exists" do
    assert_predicate status, :needs_attention?, "none, with an updater"
    assert_not_predicate status(updater: false), :needs_attention?, "none, without one"

    archive("diaberry-a.tar.age", "2026-11-22T03:30:00Z")
    assert_predicate status, :needs_attention?, "stale, with an updater"
    assert_not_predicate status(updater: false), :needs_attention?, "stale, without one"

    archive("diaberry-a.tar.age", "2026-11-27T03:30:00Z")
    assert_not_predicate status, :needs_attention?, "fresh"
    assert_not_predicate status(updater: false), :needs_attention?
  end

  # ---- the lines About prints after the update lines ------------------------

  test "a normal night is one line, the check and the backup together" do
    archive("diaberry-a.tar.age", "2026-11-26T03:30:00Z")

    assert_equal [ "Backup made last night (updates checked last night)" ],
                 status.about_lines(update(checked_at: "2026-11-26T04:12:00Z"))
  end

  test "the two halves of the combined line each say their own time" do
    archive("diaberry-a.tar.age", "2026-11-27T03:30:00Z")

    assert_equal [ "Backup made this morning (updates checked on 25 November)" ],
                 status.about_lines(update(checked_at: "2026-11-25T04:12:00Z"))
  end

  test "a check that is not fresh keeps its own line, and the backup follows" do
    archive("diaberry-a.tar.age", "2026-11-26T03:30:00Z")

    assert_equal [ "Last checked on 20 November", "Backup made last night" ],
                 status.about_lines(update(checked_at: "2026-11-20T04:12:00Z"))
  end

  test "a failed run keeps its sentence, and the backup follows" do
    archive("diaberry-a.tar.age", "2026-11-26T03:30:00Z")

    lines = status.about_lines(update(checked_at: "2026-11-27T04:12:00Z", result: "update_failed"))

    assert_equal 2, lines.size
    assert lines.first.start_with?("This morning's update didn't go through."), lines.first
    assert_equal "Backup made last night", lines.last
  end

  test "a copy no updater reports to has the backup on its own line, when there is one" do
    archive("diaberry-a.tar.age", "2026-11-26T03:30:00Z")

    assert_equal [ "Backup made last night" ], status(updater: false).about_lines(no_updater)
  end

  test "an old backup follows a fresh check on its own line" do
    archive("diaberry-a.tar.age", "2026-11-22T03:30:00Z")

    assert_equal [ "Checked last night", "Last backup made on 22 November" ],
                 status.about_lines(update(checked_at: "2026-11-26T04:12:00Z"))
  end

  test "no archive follows the check with how to start, or nothing at all" do
    assert_equal [ "Checked last night",
                   "No backup yet. Run diaberry-backup on the server to start nightly backups." ],
                 status.about_lines(update(checked_at: "2026-11-26T04:12:00Z"))
    assert_empty status(updater: false).about_lines(no_updater)
  end

  # Decided, like the updater's: no line About prints carries a dash. Asserted
  # over every line this can say, in every state it can be in.
  test "no line has a dash in it" do
    lines = []
    [ nil, "2026-11-27T04:12:00Z", "2026-11-26T03:30:00Z", "2026-11-25T03:30:00Z", "2026-11-22T03:30:00Z" ].each do |at|
      @dir.each_child(&:delete)
      archive("diaberry-a.tar.age", at) if at
      [ "2026-11-26T04:12:00Z", "2026-11-20T04:12:00Z", nil ].each do |checked|
        [ "up_to_date", "update_failed" ].each do |result|
          lines.concat(status.about_lines(update(checked_at: checked, result: result)))
        end
      end
    end

    assert_operator lines.uniq.size, :>=, 8
    lines.each do |line|
      assert_no_match(/[—–]/, line)
    end
  end
end
