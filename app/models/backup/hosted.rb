module Backup
  # Whether this copy has to make its own nightly backups, because the place it
  # runs has no terminal to make a key in and no timer of its own to start them
  # (SPEC §13.3). Today that is Railway, which runs an image with one volume
  # attached and nothing else; a host that is only a container and a disk would
  # join by changing this one line.
  #
  # An install the installer made is not one: it has a terminal, a key kept in
  # its env file and a timer that runs `bin/backup` on the host, and it must
  # never be given a second, silent backup of its own.
  module Hosted
    def self.on? = Diaberry.railway?
  end
end
