module Diaberry
  # What `dev:reset` empties, in the order it has to empty it (SPEC §10.5).
  #
  # The list is `Account::ERASED_IN_ORDER`, the one `Account.erase!` reads in
  # production. There used to be two, and the drift was not cosmetic: a table a
  # list forgets is a table the wizard trips over, or a diary that says it is
  # empty and is not. A claimed `UploadCredential` outlives the account it
  # belonged to, and `mint!` then refuses on the connect step ("Diaberry holds
  # one upload password"), so a reset meant to make onboarding reachable left a
  # database onboarding could not run in. The coverage test holds the list
  # against every model there is through this name — which found two more the
  # day it was written: `Share`, and `DeviceStatusDocument`.
  #
  # Only the list is shared. `dev:reset` does not purge files, vacuum or
  # delete the copies on the volume; that is what leaving does (SPEC §6.5).
  module DevReset
    MODELS = Account::ERASED_IN_ORDER

    def self.call
      ActiveRecord::Base.transaction do
        MODELS.each(&:delete_all)
        restart_ids
      end
      ActiveStorage::Attachment.delete_all
      ActiveStorage::Blob.delete_all
      Rails.cache.clear
    end

    # SQLite remembers the highest id each table ever handed out, so a reset
    # that only deleted rows left the next diary's first tag at number 4,000
    # (`Account.erase!` restarts them for the same reason). It also left the
    # tests that commit and clean up behind them with counters that later
    # tests, which print an id into a digest, could see.
    def self.restart_ids
      ActiveRecord::Base.connection.execute(
        ActiveRecord::Base.sanitize_sql_array(
          [ "DELETE FROM sqlite_sequence WHERE name IN (?)", MODELS.map(&:table_name) ]
        )
      )
    end
    private_class_method :restart_ids
  end
end
