module Backup
  # Which kind of age key an archive was locked with (SPEC §8.8 item 7, §13.3),
  # for the card on Profile that offers a post-quantum one.
  #
  # **Why the archive and not the key.** The app never holds the key it could
  # ask about: the public half sits in the host's env file, and a container only
  # reads that file when it is made, so `ENV["BACKUP_PUBKEY"]` is empty on an
  # install that made its key at install time and stale on one that has just
  # swapped it. The newest archive is what the key actually did last, and it says
  # so in the clear: an age file opens with a line naming its format and then one
  # `-> <type> ...` line per recipient, written before any encrypted byte.
  #
  #   age-encryption.org/v1
  #   -> X25519 <share>              a classical key (age1..., 62 characters)
  #   -> mlkem768x25519 <share>      a post-quantum one (age1pq1...)
  #
  # Only those first two lines are read, and only up to the type. Nothing of the
  # diary is in them, and the key is not either, so this is the one place the
  # app looks into an archive, and it learns what any listing of the file with a
  # hex dump would. It never decrypts, and never could.
  module Key
    MARKER = "age-encryption.org/v1".freeze
    TYPES = { "X25519" => :classical, "mlkem768x25519" => :post_quantum }.freeze

    # The type is within the first 40 bytes of the second line; a hybrid key's
    # share is 1,500 characters long, which is why this does not read a line.
    PEEK = 256

    # :classical, :post_quantum, or nil: a plaintext archive, a passphrase or
    # a plugin's recipient (kinds this app has no opinion on), a file too short
    # or too strange to say, one that cannot be opened, or one the nightly prune
    # took between the listing and here.
    def self.of(path)
      head = File.open(path, "rb") { it.read(PEEK) }
      marker, recipient = head.to_s.split("\n", 3)
      return unless marker == MARKER

      TYPES[recipient.to_s[/\A-> (\S+)/, 1]]
    rescue SystemCallError, IOError
      nil
    end
  end
end
