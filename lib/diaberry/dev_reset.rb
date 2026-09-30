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
      ActiveRecord::Base.transaction { MODELS.each(&:delete_all) }
      ActiveStorage::Attachment.delete_all
      ActiveStorage::Blob.delete_all
      Rails.cache.delete(Nightscout::Backfill::PROGRESS_KEY)
    end
  end
end
