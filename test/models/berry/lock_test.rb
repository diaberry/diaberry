require "test_helper"
require "open3"
require "pty"
require "digest"
require_relative "../../support/age_archives"

# A backup locked with a password, by the real age (SPEC §8.12.7). Nothing here
# is stubbed, because the claim is about what age does with what we hand it: the
# password goes in by a pipe and nowhere else, what comes out opens with the
# age anyone has, and a wrong password is told from a damaged file.
#
# It needs age 1.3 or newer and its `age-plugin-batchpass` on PATH, and skips,
# saying so, where there is none. CI installs both from the Dockerfile's pin.
class Berry::LockTest < ActiveSupport::TestCase
  PASSWORD = "ripe-berry-jam-for-the-winter".freeze

  setup do
    skip AgeArchives::LOCK_SKIP unless Berry::Lock.available?
    @scratch = Dir.mktmpdir("berry-lock")
  end

  teardown { FileUtils.remove_entry(@scratch) if @scratch }

  def seal(data, password: PASSWORD, into: @scratch)
    path = File.join(into, "locked-#{SecureRandom.hex(3)}.berry")
    File.open(path, "wb") do |file|
      Berry::Lock.seal(password, to: file) { |sink| Array(data).each { sink.write(it) } }
    end
    path
  end

  def unlock(path, password: PASSWORD, **) = Berry::Lock.unlock(path, password: password, **) { it.read }

  def refusal_of(&) = assert_raises(Berry::Refused, &).reason

  # ---- the round trip ------------------------------------------------------

  test "what is locked opens with the password and is exactly what went in" do
    path = seal([ "the first part, ", "and the second" ])

    assert_equal "the first part, and the second", unlock(path)
  end

  test "a locked file is an age file with an scrypt recipient, and says so" do
    path = seal("x")

    assert Berry::Lock.locked?(path)
    head = File.binread(path, 80).lines
    assert_equal "age-encryption.org/v1\n", head.first
    assert_match(/\A-> scrypt \S+ 18\n\z/, head.second, "age's own default work factor")
    assert_not Berry::Lock.locked?(__FILE__)
  end

  test "a whole .berry round trips through the writer" do
    with_user(name: "Locked Larsen")
    io = StringIO.new
    Berry::Lock.seal(PASSWORD, to: io) { Berry::Writer.new(user: User.sole_user, io: it).write }

    Tempfile.create("locked", binmode: true) do |file|
      file.write(io.string)
      file.flush
      lines = Berry::Lock.unlock(file.path, password: PASSWORD) do |plain|
        assert_equal Berry::Reader::GZIP, plain.read(2), "inside is the .berry as it always was"
        plain.rewind
        Berry::Check.call(plain)
        plain.rewind
        Zlib::GzipReader.wrap(plain, external_encoding: Encoding::UTF_8, &:read).each_line.map { ::JSON.parse(it) }
      end
      assert_equal "berry", lines.first["t"]
      assert_equal "Locked Larsen", lines.find { it["t"] == "profile" }["name"]
    end
  end

  test "more than a pipe holds goes through, both ways, without either stalling" do
    # Larger than the kernel's pipe buffer in each direction, and made of
    # chunks of every size: a pump that waited on one pipe while the other
    # filled would hang here.
    chunks = Array.new(400) { Random.bytes(rand(1..120_000)) }
    path = seal(chunks)

    assert_equal Digest::SHA256.hexdigest(chunks.join), Digest::SHA256.hexdigest(unlock(path))
  end

  # ---- the password ---------------------------------------------------------

  test "a wrong password is refused as one, and leaves nothing on the disk" do
    path = seal("a diary")
    # A directory of its own, so that what other tests are doing with the shared
    # one (they run in parallel) cannot be mistaken for what this one left.
    own = File.join(@scratch, "tmp").tap { FileUtils.mkdir_p(it) }

    with_env("TMPDIR" => own) do
      assert_equal :wrong_password, refusal_of { unlock(path, password: "not the one at all, sorry") }
      assert_empty Dir.children(own), "no copy of the plain text was left behind"

      Berry::Lock.unlock(path, password: PASSWORD) { assert_equal 1, Dir.children(own).size, "the plain copy is made here, so the test looks in the right place" }
      assert_empty Dir.children(own), "and it is gone when the block is"
    end
  end

  test "a blank, a huge or an unreadable password is a wrong one, without asking age" do
    path = seal("a diary")

    [ "", "x" * 300, "caf\xC3".b.force_encoding("UTF-8") ].each do |password|
      assert_equal :wrong_password, refusal_of { unlock(path, password: password) }
    end
  end

  test "an accent typed two ways is one password" do
    composed = "café au lait, s'il vous plaît"
    decomposed = composed.unicode_normalize(:nfd)
    assert_not_equal composed.bytes, decomposed.bytes

    path = seal("x", password: decomposed)
    assert_equal "x", unlock(path, password: composed)
  end

  test "the password is in nobody's arguments or environment while age runs" do
    secret = "a-very-particular-password-0123456789"
    out = File.open(File::NULL, "wb")
    sealer = Berry::Lock::Sealer.new(secret, to: out)
    sealer.write("some of a diary")

    arguments = IO.popen([ "ps", "-ww", "-o", "command=", "-p", sealer.pid.to_s ], &:read)
    environment = IO.popen([ "ps", "eww", "-p", sealer.pid.to_s ], err: File::NULL, &:read)
    assert_includes arguments, "age", "this is the process that was meant"
    assert_not_includes arguments, secret
    assert_not_includes environment, secret
    assert_includes environment, "AGE_PASSPHRASE_FD=3", "only the number of the pipe is in the environment"
    assert_no_match(/SECRET_KEY_BASE|RAILS_|DATABASE/, environment, "nothing else of ours goes with it")
    sealer.finish
  ensure
    sealer&.close
    out&.close
  end

  # ---- a file that is not what it should be ---------------------------------

  test "a locked file cut short, or changed, is damaged and not a wrong password" do
    path = seal(Random.bytes(300_000))
    whole = File.binread(path)

    cut = File.join(@scratch, "cut.berry")
    File.binwrite(cut, whole.byteslice(0, whole.bytesize - 50))
    assert_equal :damaged, refusal_of { unlock(cut) }

    changed = File.join(@scratch, "changed.berry")
    File.binwrite(changed, whole.dup.tap { it.setbyte(it.bytesize - 5, it.getbyte(it.bytesize - 5) ^ 1) })
    assert_equal :damaged, refusal_of { unlock(changed) }
  end

  test "a file that is not age's at all is damaged, and says nothing of what is in it" do
    path = File.join(@scratch, "plain.berry")
    File.binwrite(path, Zlib.gzip("{\"t\":\"berry\"}\n"))

    error = assert_raises(Berry::Refused) { unlock(path) }
    assert_equal :damaged, error.reason
    assert_no_match(/1f8b|\\x1f|berry\W*"/, error.message + error.where)
  end

  test "a file locked to a key and not a password cannot be opened here, and is said so" do
    skip "needs age-keygen" unless system("age-keygen", "-o", File.join(@scratch, "key.txt"), out: File::NULL, err: File::NULL)
    recipient = File.read(File.join(@scratch, "key.txt"))[/^# public key: (\S+)/, 1]
    path = File.join(@scratch, "to-a-key.berry")
    assert system("age", "-r", recipient, "-o", path, __FILE__)

    assert Berry::Lock.locked?(path)
    assert_equal :cannot_unlock, refusal_of { unlock(path) }
  end

  test "a file past what an upload may be is refused before age is asked" do
    path = seal(Random.bytes(2_000))

    assert_equal :too_large, refusal_of { unlock(path, max_bytes: 1_000) }
  end

  # A header that asks for 2^22 rounds (4 GiB) is turned away by what it says,
  # before anything is spent on it. The number in the stanza is edited by hand:
  # the file is no longer whole, and age reads the number before it checks.
  test "a work factor past the most that is read back is refused before it costs anything" do
    path = seal("a diary")
    heavy = File.join(@scratch, "heavy.berry")
    File.binwrite(heavy, File.binread(path).sub(/^(-> scrypt \S+ )18$/, "\\122"))

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    assert_equal :cannot_unlock, refusal_of { unlock(heavy) }
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 0.4, "it was not tried"
  end

  # ---- the other tool ----------------------------------------------------------

  # The reason it is age: someone with the file, the password and no Diaberry
  # runs the one command they would run for any age file, and types the
  # password at the prompt.
  test "plain age opens it, at the prompt, with the password" do
    path = seal([ "gz bytes, ", "as a person would have them" ])
    out = File.join(@scratch, "out.gz")

    PTY.spawn({ "PATH" => ENV["PATH"] }, "age", "-d", "-o", out, path) do |reader, writer, pid|
      said = +""
      Timeout.timeout(30) { said << reader.readpartial(1024) until said.match?(/passphrase/i) }
      writer.puts(PASSWORD)
      begin
        Timeout.timeout(30) { loop { reader.readpartial(1024) } }
      rescue EOFError, Errno::EIO
        nil # age has finished and closed its end
      end
      Process.wait(pid)
    end

    assert_equal "gz bytes, as a person would have them", File.binread(out)
  end

  # ---- the process ---------------------------------------------------------------

  test "a sink that gives up takes age with it" do
    sink = Class.new { def write(_) = raise(IOError, "the client went away") }.new
    sealer = Berry::Lock::Sealer.new(PASSWORD, to: sink)
    pid = sealer.pid

    assert_raises(IOError) do
      loop { sealer.write(Random.bytes(100_000)) }
    end
    sealer.close

    assert_raises(Errno::ESRCH) { Process.kill(0, pid) }
  end

  test "age failing to start is not a download" do
    old = ENV["PATH"]
    ENV["PATH"] = @scratch
    Berry::Lock.instance_variable_set(:@available, nil)

    assert_equal :unavailable, refusal_of { Berry::Lock.seal(PASSWORD, to: StringIO.new) { } }
  ensure
    ENV["PATH"] = old
    Berry::Lock.instance_variable_set(:@available, nil)
  end
end
