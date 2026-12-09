require "open3"
require "securerandom"

module Backup
  # The public half of the key that locks the nightly backups, kept as a
  # one-line file on the volume, for a host with no terminal (SPEC §13.3).
  #
  # An install the installer made keeps its public key in the host's env file.
  # A host that is only an image and a volume has no such file, and the app
  # cannot write that host's settings, so the padlock lives beside the diary:
  # `storage/backup_recipient`, mode 0600, one line, `age1pq1…`. It is the
  # **public** half. Nothing that can open an archive is ever written down by
  # the app: the private half is handed to the person once, on the screen that
  # makes it, and is in no file, no session, no cache and no log.
  #
  # `generate` runs `age-keygen -pq`, which the image ships, the way the
  # installer's wrapper does inside the container. A key that is not
  # post-quantum is refused, as the wrapper refuses it: a new key is always the
  # new kind.
  #
  # `keep!` never replaces a key. A padlock swapped for another one would make
  # every later backup readable by whoever swapped it, so a replacement is a
  # separate act that has to be confirmed with a passkey, and is not built.
  class Recipient
    PUBLIC_KEY = /\Aage1pq1[0-9a-z]+\z/
    PRIVATE_KEY = /^AGE-SECRET-KEY-PQ-1[0-9A-Z]+$/
    PUBLIC_LINE = /^# public key: (age1pq1[0-9a-z]+)$/
    COMMAND = %w[age-keygen -pq].freeze

    # age-keygen is missing, would not run, or did not make a post-quantum
    # pair. Says nothing of what it printed, which holds a private key.
    Unavailable = Class.new(StandardError)
    # What was offered to keep is not a post-quantum public key.
    Malformed = Class.new(StandardError)
    # A key is already kept, and is not replaced.
    Kept = Class.new(StandardError)

    # A pair, as age-keygen made it. It prints as its public half only, so a
    # key that ends up in an exception message or a log line is not the private
    # one.
    Keypair = Struct.new(:private_key, :public_key) do
      def inspect = "#<Backup::Recipient::Keypair public_key=#{public_key.first(14)}…>"
      alias_method :to_s, :inspect
    end

    class << self
      def path = Account::Copies.recipient_path

      # The kept public key, or nil when there is none or the file is not one.
      # A symlink is never followed and a file that is not a post-quantum
      # public key is as good as none: the nightly job must not be handed
      # anything else to lock a diary with.
      def read(path = self.path)
        path = Pathname(path)
        return if path.symlink? || !path.file?

        key = path.read.strip
        key if key.match?(PUBLIC_KEY)
      rescue SystemCallError
        nil
      end

      def kept?(path = self.path) = !read(path).nil?

      # When the padlock was kept, or nil when there is none. Profile compares
      # it with the clock, to tell a first backup that is still on its way from
      # one that never came (`Backup::Status`).
      def kept_at(path = self.path)
        File.mtime(path) if kept?(path)
      rescue SystemCallError
        nil
      end

      # Writes the line whole or not at all, and never over a key that is
      # there: the file is made under a name nothing reads, then linked into
      # place, which fails if the name is taken. A half-written line would
      # otherwise stand for a padlock that is not one.
      def keep!(public_key, path: self.path)
        key = public_key.to_s.strip
        raise Malformed unless key.match?(PUBLIC_KEY)

        path = Pathname(path)
        path.dirname.mkpath
        temp = path.dirname.join(".#{path.basename}.#{SecureRandom.hex(4)}")
        File.open(temp, File::WRONLY | File::CREAT | File::EXCL, 0o600) { it.write("#{key}\n") }
        begin
          File.link(temp, path)
        rescue Errno::EEXIST
          raise Kept
        ensure
          FileUtils.rm_f(temp)
        end
        key
      end

      # A new pair. The command is a seam for tests; the environment is a PATH
      # and nothing else, so the secret key base and every other variable of
      # ours stay out of it. What age-keygen says on stderr is dropped: a
      # failure is told by its exit status, never by its words.
      def generate(command: COMMAND)
        out, _err, status = Open3.capture3({ "PATH" => ENV.fetch("PATH", "") }, *command, unsetenv_others: true)
        raise Unavailable unless status.success?

        private_key = out[PRIVATE_KEY]
        public_key = out[PUBLIC_LINE, 1]
        raise Unavailable unless private_key && public_key

        Keypair.new(private_key, public_key)
      rescue SystemCallError
        raise Unavailable
      end
    end
  end
end
