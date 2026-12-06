module Berry
  # Locking a .berry with a password, and opening one (SPEC §8.12.7).
  #
  # **A locked backup is a .berry inside an age file.** `age` is the standard,
  # audited tool the server's own nightly backups already use (§13.3), and its
  # passphrase mode is scrypt plus ChaCha20-Poly1305: nothing here is a format
  # or a cipher of ours. The plain .berry (§8.12.1) is encrypted whole, so a
  # person with the password and no Diaberry can run
  #
  #     age -d diaberry-2026-12-06.berry > diaberry.berry.gz
  #
  # and read what they have, which is the "you can always leave" of §8.12.
  #
  # **How the password reaches age.** The age command line asks for a
  # passphrase only from a terminal, which a server does not have. Its own
  # authors ship the way round it, `age-plugin-batchpass` (age 1.3 and later),
  # which reads the passphrase from a file descriptor. The password is written
  # to a pipe that the child sees as its fd 3, and the only thing in the
  # child's environment is the number "3". It is **never in an argument, never
  # in an environment variable, never in a file, and never in a log**: `ps`,
  # `/proc/<pid>/cmdline` and `/proc/<pid>/environ` have nothing to show. The
  # child gets nothing else of ours either, no secret key base and no
  # credentials, only a PATH to find the plugin by.
  #
  # **Memory stays flat.** Locking is a pipe: `Berry::Writer` writes the gzip
  # into the age process as it makes it, and what age writes goes straight to
  # the response, so a decade is no heavier than a fortnight (§11.3). Opening
  # hands age the uploaded file and the file the plain text goes into, and
  # reads neither; the plain copy is a temporary file that is deleted when the
  # block that asked for it is over, whether it ended well or not.
  #
  # **A wrong password is told from a damaged file by what age says**, the
  # sentence "incorrect passphrase", and that is why age is pinned to an exact
  # version in the image (§13.3) and a test runs the real one. No text age
  # prints is ever shown to a person or logged: it can quote the file.
  module Lock
    # How an age file begins, whatever it was locked with. Reading these bytes
    # says that a file is locked and nothing else.
    MARKER = "age-encryption.org/v1\n".b.freeze

    # age's own default, and what `age -p` writes: 2^18 rounds of scrypt, 256 MiB
    # of memory and about a second. The file says which it used, and the most
    # that is read back is `MAX_WORK_FACTOR`: a factor is a promise to spend
    # 2^n memory, and a file that asks for 2^22 asks for 4 GiB.
    WORK_FACTOR = 18
    MAX_WORK_FACTOR = 20

    MINIMUM_AGE = Gem::Version.new("1.3.0")
    PLUGIN = "age-plugin-batchpass".freeze
    PASSPHRASE_FD = 3

    CHUNK = 64.kilobytes
    # What of age's complaint is kept, for telling the kinds apart.
    COMPLAINT_BYTES = 4.kilobytes
    # age spends a second on the key and then moves at disk speed, so a quarter
    # of an hour with nothing to read or write means it is stuck.
    PATIENCE = 15.minutes.to_i

    DECRYPT = { flag: "-d", environment: { "AGE_PASSPHRASE_MAX_WORK_FACTOR" => MAX_WORK_FACTOR.to_s } }.freeze

    # age ended in a way that is not the file's fault: told by its class and
    # exit status and nothing more.
    Failed = Class.new(StandardError)

    class << self
      # Whether the file begins the way an age file does. Looks at 22 bytes.
      def locked?(source)
        File.open(path_of(source), "rb") { it.read(MARKER.bytesize) } == MARKER
      rescue SystemCallError
        false
      end

      # Whether this machine can lock and open: age 1.3 or newer, with the
      # plugin beside it. Remembered once it is true; asked again while it is
      # not, so installing age needs no restart.
      def available?
        @available ||= begin
          version = IO.popen([ "age", "--version" ], err: File::NULL, &:read).to_s[/\d+\.\d+\.\d+/]
          !version.nil? && Gem::Version.new(version) >= MINIMUM_AGE && plugin_on_path?
        rescue SystemCallError
          false
        end
      end

      # Writes a locked backup to `to`, which answers `write`, through whatever
      # the block does with the sink it is handed (the `Berry::Writer`). The
      # age process is always reaped: a client that went away mid-download
      # raises through here and takes the process with it.
      def seal(password, to:)
        raise Refused.new(:unavailable) unless available?

        sealer = Sealer.new(password, to: to)
        yield sealer
        sealer.finish
      ensure
        sealer&.close
      end

      # Opens a locked file and yields the plain .berry as a file, rewound. The
      # file is deleted when the block returns or raises. Raises `Refused` with
      # `:wrong_password` for the password, and the other reasons for a file
      # that is not what it should be.
      def unlock(source, password:, max_bytes: Reader::MAX_UPLOAD_BYTES)
        raise Refused.new(:unavailable) unless available?

        path = path_of(source)
        raise Refused.new(:too_large) if File.size(path) > max_bytes
        raise Refused.new(:wrong_password) unless sane?(password)

        Tempfile.create([ "diaberry-unlocked", ".berry" ], binmode: true) do |plain|
          decrypt(path, plain, password)
          plain.rewind
          yield plain
        end
      end

      def path_of(source) = source.respond_to?(:path) ? source.path : source.to_s

      # What age is started with, for both directions: the password as an open
      # pipe on fd 3, and an environment of three names.
      def start(mode, password, **redirects)
        reader, writer = IO.pipe
        writer.write(Password.normalise(password))
        writer.close
        environment = { "PATH" => ENV["PATH"].to_s, "AGE_PASSPHRASE_FD" => PASSPHRASE_FD.to_s }.merge(mode.fetch(:environment))
        Process.spawn(environment, "age", mode.fetch(:flag), "-j", "batchpass",
                      PASSPHRASE_FD => reader, unsetenv_others: true, **redirects)
      ensure
        reader&.close
        writer&.close unless writer.nil? || writer.closed?
      end

      # Reads what age said to the end, keeping only the first part, so that
      # it can neither fill a pipe nor fill memory.
      def complaint_from(pipe)
        kept = +""
        while (chunk = pipe.read(CHUNK))
          kept << chunk.byteslice(0, COMPLAINT_BYTES - kept.bytesize) if kept.bytesize < COMPLAINT_BYTES
        end
        kept
      rescue IOError
        kept
      end

      # The refusal an age that stopped means, from what it said and how it
      # ended. A matter of the file or the password, for a person.
      def refusal_for(complaint)
        case complaint
        when /incorrect passphrase/ then Refused.new(:wrong_password)
        when /not passphrase-encrypted|work factor/ then Refused.new(:cannot_unlock)
        else Refused.new(:damaged)
        end
      end

      private

      # Nothing this app ever locked with is empty, longer than it lets a person
      # type, or not text, and a pipe is only written to without waiting while
      # what goes in is small.
      def sane?(password)
        text = password.to_s
        text.valid_encoding? && text.present? && text.length <= Password::MAXIMUM
      end

      def plugin_on_path?
        ENV["PATH"].to_s.split(File::PATH_SEPARATOR).any? { File.executable?(File.join(it, PLUGIN)) }
      end

      # age reads the locked file itself and writes the plain one itself, so
      # there is no copying through Ruby. What it writes cannot outgrow the
      # check on the size of what it reads: age does not compress, so the plain
      # text is always smaller than the file that holds it.
      def decrypt(path, plain, password)
        complaint_pipe, complaint_end = IO.pipe
        pid = File.open(path, "rb") do |locked|
          start(DECRYPT, password, in: locked, out: plain, err: complaint_end)
        end
        complaint_end.close
        complaint = complaint_from(complaint_pipe)
        _, status = Process.wait2(pid)
        return if status.success?

        raise refusal_for(complaint)
      ensure
        complaint_pipe&.close
        complaint_end&.close unless complaint_end.nil? || complaint_end.closed?
      end
    end

    # The sink a `Berry::Writer` writes into: what is written goes into age's
    # standard input, and what age writes comes out to `to` as it comes. No
    # thread touches the response, which belongs to the server's: one `select`
    # waits for age to be ready for more or to have something to say, so
    # neither pipe can fill while the other waits. (The one thread here only
    # reads what age says about itself.)
    class Sealer
      ENCRYPT = { flag: "-e", environment: { "AGE_PASSPHRASE_WORK_FACTOR" => WORK_FACTOR.to_s } }.freeze

      attr_reader :pid

      def initialize(password, to:)
        @to = to
        input, @stdin = IO.pipe
        @stdout, output = IO.pipe
        complaint_pipe, complaint_end = IO.pipe
        @pid = Lock.start(ENCRYPT, password, in: input, out: output, err: complaint_end)
        [ input, output, complaint_end ].each(&:close)
        @complaint = Thread.new do
          Thread.current.report_on_exception = false
          Lock.complaint_from(complaint_pipe).tap { complaint_pipe.close }
        end
        @open = [ @stdout ]
      end

      def write(data)
        bytes = data.b
        sent = 0
        while sent < bytes.bytesize
          readable, writable = IO.select(@open, [ @stdin ], nil, PATIENCE)
          raise Failed, "age stopped answering" if readable.nil?

          readable.each { relay(it) }
          next if writable.empty?

          written = @stdin.write_nonblock(bytes.byteslice(sent, CHUNK), exception: false)
          sent += written if written.is_a?(Integer)
        end
        bytes.bytesize
      rescue Errno::EPIPE
        # age is gone: what it was told is not what matters, why it went is.
        raise failed
      end

      # Says there is no more, takes everything age still has, and checks how
      # it ended. A download that did not end well must not look like one that
      # did.
      def finish
        @stdin.close
        until @open.empty?
          readable, = IO.select(@open, nil, nil, PATIENCE)
          raise Failed, "age stopped answering" if readable.nil?

          readable.each { relay(it) }
        end
        raise failed unless reap.success?
      end

      def close
        [ @stdin, @stdout ].each { it.close unless it.closed? }
        reap(kill: true)
        @complaint.join(1)
      end

      private

      def relay(pipe)
        chunk = pipe.read_nonblock(CHUNK, exception: false)
        case chunk
        when String then @to.write(chunk)
        when nil then @open.delete(pipe)
        end
      end

      def reap(kill: false)
        return @status if @status

        Process.kill("KILL", @pid) if kill
        @status = Process.wait2(@pid).last
      rescue Errno::ESRCH, Errno::ECHILD
        @status
      end

      # By its class and its exit status: what age said can quote the file.
      def failed
        status = reap(kill: true)
        Rails.logger.error("Berry lock: age stopped (#{status ? "exit #{status.exitstatus.inspect}" : "gone"})")
        Failed.new("age stopped")
      end
    end
  end
end
